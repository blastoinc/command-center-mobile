import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import '../models/control.dart';
import 'guards.dart';

const platform = MethodChannel('dev.blasto.command.center/native');

/// HTTPS client for the blastoinc/command-center Worker, shared by the phone
/// and CarPlay. See contracts/api-v1.json for routes, headers and SSE frames.
class ControlPlaneClient {
  /// Contract version only. Worker routes keep their existing /api prefix.
  static const apiVersion = 'v1';

  final Uri origin;
  final Future<String> Function() session;
  final _http = HttpClient();
  String language = 'en';
  bool _closed = false;
  ControlPlaneClient(this.origin, this.session);

  Future<HttpClientResponse> _open(String path, String surface, [Json? body]) async {
    if (origin.scheme != 'https') throw StateError('HTTPS required');
    final request = await _http.openUrl(body == null ? 'GET' : 'POST', origin.resolve('/api$path'));
    request.followRedirects = false;
    request.headers.set('Authorization', 'Bearer ${await session()}');
    request.headers.set('X-Surface', surface);
    request.headers.set('Accept-Language', language);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close();
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode}');
    }
    return response;
  }

  Future<Json> call(String path, {Json? body, String surface = 'mobile'}) async {
    if (path == '/chief-of-staff/turn') {
      AstraEnforcementGuard().verify(await call('/capabilities', surface: surface));
    }
    final response = await _open(path, surface, body);
    return jsonDecode(await utf8.decoder.bind(response).join()) as Json;
  }

  Stream<void> changes() async* {
    while (!_closed) {
      try {
        final response = await _open('/sync/stream', 'mobile');
        await for (final line in response.transform(utf8.decoder).transform(const LineSplitter())) {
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
    _http.close(force: true);
  }
}
