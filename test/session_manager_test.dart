import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command_center_mobile/services/control_plane_client.dart';
import 'package:command_center_mobile/services/session_manager.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Headers extends Fake implements HttpHeaders {
  final _values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => _values[name.toLowerCase()];

  @override
  set contentType(ContentType? value) {}
}

final class _Response extends StreamView<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  _Response(this.statusCode, String body) : super(Stream.value(utf8.encode(body)));

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Request extends Fake implements HttpClientRequest {
  final String path;
  final int status;
  _Request(this.path, this.status);

  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  void add(List<int> data) {}
  @override
  Future<HttpClientResponse> close() async => _Response(status, path == '/api/sync/stream'
      ? 'data: {"refresh":true}\n\n'
      : '{"model_id":"astra-6.3-ultra"}');
}

class _Transport extends Fake implements HttpClient {
  final requests = <_Request>[];
  int status = 200;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = _Request(url.path, status);
    requests.add(request);
    return request;
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const mobile = 'phone-placeholder';
  const car = 'driving-placeholder';
  final bound = jsonEncode({'surface': 'carplay', 'token': car});
  late SessionManager sessions;
  late ControlPlaneClient client;
  late _Transport transport;
  String? record;
  bool? connected;

  setUp(() {
    record = bound;
    connected = false;
    sessions = SessionManager();
    client = ControlPlaneClient(Uri.https('example.invalid'), sessions);
    transport = _Transport();
    messenger.setMockMethodCallHandler(platform, (call) async => switch (call.method) {
      'isCarplayConnected' => connected,
      'session' => mobile,
      'carplaySession' => record,
      _ => throw MissingPluginException(),
    });
  });

  tearDown(() {
    client.close();
    sessions.dispose();
    messenger.setMockMethodCallHandler(platform, null);
  });

  Future<void> withTransport(Future<void> Function() run) =>
      HttpOverrides.runZoned(run, createHttpClient: (_) => transport);

  void expectSessionHeaders(HttpHeaders headers, {required bool driving}) {
    expect(headers.value(HttpHeaders.authorizationHeader), 'Bearer ${driving ? car : mobile}');
    expect(headers.value('x-surface'), driving ? 'carplay' : 'mobile');
  }

  test('connect switches default calls and voice preflight, disconnect restores mobile', () =>
      withTransport(() async {
    await client.call('/home');
    sessions.setCarPlayConnected(true);
    await client.call('/home');
    await client.call('/chief-of-staff/turn', surface: 'carplay', body: {});
    await client.call('/confirm', body: {'spoken': true});
    await client.call('/undo', body: {});
    await expectLater(client.call('/undo', surface: 'mobile', body: {}),
        throwsA(isA<SessionUnavailable>()));
    sessions.setCarPlayConnected(false);
    await expectLater(client.call('/confirm', surface: 'carplay', body: {}),
        throwsA(isA<SessionUnavailable>()));
    await client.call('/home');

    expect(transport.requests.map((r) => r.path), [
      '/api/home', '/api/home', '/api/capabilities', '/api/chief-of-staff/turn',
      '/api/confirm', '/api/undo', '/api/home',
    ]);
    for (final (index, request) in transport.requests.indexed) {
      final driving = index > 0 && index < transport.requests.length - 1;
      expectSessionHeaders(request.headers, driving: driving);
      expect(request.followRedirects, isFalse);
    }
  }));

  test('unknown startup state cannot send, already connected startup uses CarPlay', () =>
      withTransport(() async {
    connected = null;
    await expectLater(client.call('/home'), throwsA(isA<SessionUnavailable>()));
    expect(transport.requests, isEmpty);
    connected = true;
    await client.call('/home');
    expectSessionHeaders(transport.requests.single.headers, driving: true);
  }));

  test('missing, unbound, mobile and duplicate sessions never open HTTP while driving', () =>
      withTransport(() async {
    sessions.setCarPlayConnected(true);
    for (final invalid in [
      null, '', mobile, car, '{}',
      jsonEncode({'token': car}),
      jsonEncode({'surface': 'mobile', 'token': car}),
      jsonEncode({'surface': 'carplay', 'token': mobile}),
      jsonEncode({'surface': 'carplay', 'token': ' '}),
      jsonEncode({'surface': 'carplay', 'token': '$car\r\n'}),
    ]) {
      record = invalid;
      for (final path in ['/chief-of-staff/turn', '/confirm', '/handoff/desk', '/undo']) {
        await expectLater(client.call(path, surface: 'carplay', body: {}),
            throwsA(isA<SessionUnavailable>()));
      }
      await expectLater(client.call('/undo', body: {}), throwsA(isA<SessionUnavailable>()));
      await expectLater(client.call('/home'), throwsA(isA<SessionUnavailable>()));
    }
    expect(transport.requests, isEmpty);
  }));

  test('403 from Worker stops the turn without a mobile retry', () => withTransport(() async {
    sessions.setCarPlayConnected(true);
    transport.status = 403;
    await expectLater(client.call('/chief-of-staff/turn', surface: 'carplay', body: {}),
        throwsA(isA<HttpException>()));
    expect(transport.requests.single.path, '/api/capabilities');
    expectSessionHeaders(transport.requests.single.headers, driving: true);
  }));

  test('sync requires the active CarPlay session on every connection', () => withTransport(() async {
    sessions.setCarPlayConnected(true);
    await client.changes().first;
    expect(transport.requests.single.path, '/api/sync/stream');
    expectSessionHeaders(transport.requests.single.headers, driving: true);
    record = null;
    await client.changes().first;
    expect(transport.requests, hasLength(1));
  }));

  test('a late phone credential cannot escape after connection', () => withTransport(() async {
    sessions.setCarPlayConnected(false);
    final pending = client.call('/undo', body: {});
    sessions.setCarPlayConnected(true);
    await expectLater(pending, throwsA(isA<SessionUnavailable>()));
    expect(transport.requests, isEmpty);
  }));
}
