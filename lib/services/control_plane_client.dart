import 'dart:convert';
import 'dart:io';
import '../models/control.dart';
import '../models/trust.dart';
import 'core_sso.dart';
import 'guards.dart';
import 'session_manager.dart';

/// HTTPS client for the blastoinc/command-center Worker, shared by the phone
/// and CarPlay. See contracts/api-v1.json for routes, headers and SSE frames.
class ControlPlaneClient {
  /// Contract version only. Worker routes keep their existing /api prefix.
  static const apiVersion = 'v1';

  final Uri origin;
  final SessionManager sessions;
  HttpClient? _http;
  String language = 'en';
  bool _closed = false;
  ControlPlaneClient(this.origin, this.sessions) {
    sessions.addListener(_resetTransport);
  }

  void _resetTransport() {
    // Drop the previous surface's SSE stream and any pending requests.
    _http?.close(force: true);
    _http = null;
  }

  Future<HttpClientResponse> _open(String path, WorkspaceSession session,
      [Json? body, String? method, bool core = false]) async {
    if (origin.scheme != 'https') throw StateError('HTTPS required');
    sessions.checkCurrent(session.generation);
    if (_closed) throw SessionUnavailable();
    final signedIn = session.core;
    // A Core sign-in belongs to the Worker that offered it.
    if (signedIn != null && signedIn.server != origin.origin) throw SessionUnavailable();
    final http = _http ??= HttpClient();
    final request = await http.openUrl(method ?? (body == null ? 'GET' : 'POST'), origin.resolve('/api$path'));
    if (_closed || session.generation != sessions.generation) {
      request.abort();
      throw SessionUnavailable();
    }
    request.followRedirects = false;
    request.headers.set('Authorization', 'Bearer ${session.token}');
    request.headers.set('X-Surface', session.surface);
    if (core) request.headers.set('X-Blasto-Surface', session.surface);
    request.headers.set('Accept-Language', language);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close();
    if (!core && response.statusCode != 200) {
      await response.drain<void>();
      if (response.statusCode == 401) await sessions.recheck(session);
      throw HttpException('HTTP ${response.statusCode}');
    }
    return response;
  }

  Future<Json> _json(String path, WorkspaceSession session, [Json? body]) async {
    final response = await _open(path, session, body);
    final data = await utf8.decoder.bind(response).join();
    sessions.checkCurrent(session.generation);
    return jsonDecode(data) as Json;
  }

  Future<Json> call(String path, {Json? body, String? surface}) async {
    final session = await sessions.requireSession(surface: surface);
    if (path == '/chief-of-staff/turn') {
      AstraEnforcementGuard().verify(await _json('/capabilities', session));
    }
    return _json(path, session, body);
  }

  /// Keeps a Core sign-in only after the Worker accepts its token.
  Future<void> signIn(CoreSession core) async {
    await _json('/home', sessions.candidate(core));
    await sessions.adopt(core);
  }

  Future<Json> capabilities(WorkspaceSession session) => _json('/capabilities', session);

  Future<Object> trustRequest(WorkspaceSession bound, String method, String path,
      {Json? body, bool csv = false}) async {
    final session = await sessions.requireSession(surface: bound.surface);
    sessions.checkCurrent(bound.generation);
    if (!session.sameAs(bound)) throw SessionUnavailable();
    final response = await _open('/trust$path', session, body, method, true);
    final data = await utf8.decoder.bind(response).join();
    sessions.checkCurrent(bound.generation);
    if (csv && response.statusCode == 200 &&
        response.headers.contentType?.mimeType == 'text/csv') {
      return data;
    }
    final Object? result;
    try {
      result = jsonDecode(data);
    } on FormatException {
      throw const TrustFailure('invalid_response');
    }
    if (result is! Json || result['api_version'] != 'v1') {
      throw const TrustFailure('invalid_response');
    }
    if (response.statusCode != 200 || result['ok'] != true || csv) {
      throw TrustFailure(result['code'] ?? 'invalid_response');
    }
    return result;
  }

  Stream<void> changes() async* {
    while (!_closed) {
      try {
        final session = await sessions.requireSession();
        final response = await _open('/sync/stream', session);
        await for (final line in response.transform(utf8.decoder).transform(const LineSplitter())) {
          sessions.checkCurrent(session.generation);
          if (line.startsWith('data:')) yield null;
        }
      } on Exception {
        if (!_closed) yield null;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  void close() {
    _closed = true;
    sessions.removeListener(_resetTransport);
    _resetTransport();
  }
}
