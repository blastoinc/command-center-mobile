import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command_center_mobile/l10n/app_localizations.dart';
import 'package:command_center_mobile/models/trust.dart';
import 'package:command_center_mobile/screens/trust_screen.dart';
import 'package:command_center_mobile/services/car_play_voice_controller.dart';
import 'package:command_center_mobile/services/control_plane_client.dart';
import 'package:command_center_mobile/services/trust_client.dart';
import 'package:command_center_mobile/services/session_manager.dart';
import 'package:command_center_mobile/theme/blasto_theme.dart';
import 'package:flutter/material.dart';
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
  ContentType? contentType;
}

final class _Response extends StreamView<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  @override
  final headers = _Headers();
  _Response(this.statusCode, String body, bool csv) : super(Stream.value(utf8.encode(body))) {
    headers.contentType = csv ? ContentType('text', 'csv') : ContentType.json;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Request extends Fake implements HttpClientRequest {
  final Uri url;
  @override
  final String method;
  final _Transport transport;
  final bytes = <int>[];
  String get path => url.path;
  Wire get body => jsonDecode(utf8.decode(bytes));
  _Request(this.url, this.method, this.transport);

  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  void add(List<int> data) => bytes.addAll(data);
  @override
  Future<HttpClientResponse> close() async {
    if (path.startsWith('/api/trust/')) {
      final status = transport.statusByPath[path] ?? transport.status;
      final csv = url.queryParameters['format'] == 'csv' && status == 200;
      return _Response(status, csv ? 'id,at' : jsonEncode({
        'ok': status == 200, 'api_version': 'v1', ...transport.response,
      }), csv);
    }
    return _Response(transport.status, path == '/api/sync/stream'
        ? 'data: {"refresh":true}\n\n'
        : jsonEncode({'model_id': 'astra-6.3-ultra', 'capabilities': transport.capabilities}), false);
  }
}

class _Transport extends Fake implements HttpClient {
  final requests = <_Request>[];
  int status = 200;
  Wire response = {};
  Wire capabilities = {};
  final statusByPath = <String, int>{};

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = _Request(url, method, this);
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
    transport.statusByPath.clear();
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
  const flags = {
    'api_version': 'v1', 'base': '/api/trust', 'approvals': true, 'risk_tiers': true,
    'kill_switch': true, 'hard_caps': true, 'audit': true, 'undo': true,
    'scoped_leases': true, 'secret_redaction': true, 'dry_run': true, 'circuit_breakers': true,
  };
  const message = {
    'id': 'id/a?', 'user': 'operator', 'action': 'message.send', 'risk_tier': 'high_risk',
    'status': 'pending', 'created_at': '2026-12-22T00:00:00Z', 'surface': 'web',
    'preview': {'recipient': '[redacted]'}, 'reason': 'Review',
  };
  const stop = {'id': 'stop', 'scope': 'user', 'scope_id': 'self'};

  Future<TrustClient?> discoverOrNull({bool driving = false, Wire features = flags}) async {
    sessions.setCarPlayConnected(driving);
    transport.capabilities = {'trust_guardrails': features};
    return TrustClient.discover(client);
  }

  Future<TrustClient> discover({bool driving = false, Wire features = flags}) async =>
      (await discoverOrNull(driving: driving, features: features))!;

  test('legacy, partial and future discovery never imply support', () => withTransport(() async {
    expect(await TrustClient.discover(client), isNull);
    for (final block in [
      {...flags, 'api_version': 'v2'},
      {...flags, 'base': '/other'},
      {'api_version': 'v1', 'base': '/api/trust', 'audit': 'true', 'future': true},
    ]) {
      transport.capabilities = {'trust_guardrails': block};
      expect(await TrustClient.discover(client), isNull);
    }
    expect(await discoverOrNull(features: {'api_version': 'v1', 'base': '/api/trust', 'audit': true}), isNull);
    final api = await discover(features: {
      'api_version': 'v1', 'base': '/api/trust', 'kill_switch': true,
    });
    await expectLater(api.approvals(), throwsA(isA<TrustFailure>()));
    expect(transport.requests.every((r) => r.path == '/api/capabilities'), isTrue);
  }));

  test('mobile decisions send only surface, and never retry a rejection', () => withTransport(() async {
    final api = await discover();
    transport.response = {'approvals': [message, {...message, 'status': 'consumed'}]};
    final item = (await api.approvals()).single;
    expect(item.created_at.isUtc, isTrue);
    for (final approve in [true, false]) {
      await api.decide(item, approve: approve);
      final r = transport.requests.last;
      expect(r.url.pathSegments, ['api', 'trust', 'approvals', item.id, approve ? 'approve' : 'deny']);
      expect(r.body, {'surface': 'mobile'});
      expect(r.headers.value('X-Blasto-Surface'), 'mobile');
      expect(r.headers.value('X-Blasto-User-Id'), isNull);
      expect(r.followRedirects, isFalse);
    }
    transport.status = 409;
    transport.response = {'code': 'approval_invalid'};
    await expectLater(api.decide(item, approve: true),
        throwsA(isA<TrustFailure>().having((e) => e.code, 'code', 'approval_invalid')));
    expect(transport.requests, hasLength(5));
    api.invalidate();
    await expectLater(api.approvals(), throwsA(isA<SessionUnavailable>()));
  }));

  test('trust responses require v1 success and a driving 403 never falls back', () => withTransport(() async {
    final api = await discover(driving: true);
    transport.response = {'api_version': 'v2', 'approvals': []};
    await expectLater(api.approvals(), throwsA(isA<TrustFailure>()));
    transport.status = 403;
    transport.response = {'code': 'carplay_forbidden'};
    await expectLater(api.pause('user', ''),
        throwsA(isA<TrustFailure>().having((e) => e.code, 'code', 'carplay_forbidden')));
    expect(transport.requests, hasLength(3));
    for (final request in transport.requests) {
      expectSessionHeaders(request.headers, driving: true);
    }
  }));

  test('CarPlay filters the live queue and waits for a spoken answer', () => withTransport(() async {
    final api = await discover(driving: true);
    final t = await AppLocalizations.delegate.load(const Locale('en'));
    var answer = 'no';
    final spoken = <String>[];
    final voice = CarPlayVoiceController(client, t, (s) async => spoken.add(s), () async => answer);
    transport.response = {'approvals': [
      for (final action in ['payments.charge', 'email.send', 'unknown']) {...message, 'action': action},
      {...message, 'risk_tier': 'future'}, {...message, 'status': 'cancelled'},
    ]};
    await voice.reviewMessage(api);
    expect(spoken.single, t.noMessages);
    transport.response = {'approvals': [message]};
    await voice.reviewMessage(api);
    expect(transport.requests.every((r) => r.method == 'GET'), isTrue);
    answer = t.confirm;
    await voice.reviewMessage(api);
    final write = transport.requests.where((r) => r.method == 'POST').single;
    expect(write.url.pathSegments.last, 'approve');
    expect(write.body, {'surface': 'carplay', 'spoken_confirmation': true});
    expectSessionHeaders(write.headers, driving: true);
    expect(write.headers.value('X-Blasto-Surface'), 'carplay');
    await expectLater(api.decide(readApproval(message), approve: true), throwsA(isA<TrustFailure>()));
    await expectLater(api.resume(readStop(stop), 'reason'), throwsA(isA<TrustFailure>()));
    await expectLater(api.reviewMessage((_) async {
      sessions.setCarPlayConnected(false);
      return true;
    }), throwsA(isA<SessionUnavailable>()));
    expect(transport.requests.where((r) => r.method == 'POST'), hasLength(1));
  }));

  test('CarPlay emergency pauses require a bound session even after discovery', () => withTransport(() async {
    final api = await discover(driving: true, features: {...flags, 'spoken_carplay': ['email.send']});
    await expectLater(api.reviewMessage((_) async => true), throwsA(isA<TrustFailure>()));
    for (final scope in ['bot', 'user', 'store', 'org']) {
      await api.pause(scope, 'target');
      expect(transport.requests.last.path, '/api/trust/kill-switch/pause');
      expect(transport.requests.last.body, {
        'scope': scope, if (scope != 'user') 'scope_id': 'target', 'surface': 'carplay',
      });
    }
    record = null;
    await expectLater(api.pause('user', ''), throwsA(isA<SessionUnavailable>()));
    expect(transport.requests, hasLength(5));
  }));

  test('resume requires a reason and stays on the phone', () => withTransport(() async {
    final api = await discover();
    await expectLater(api.resume(readStop(stop), ''), throwsA(isA<TrustFailure>()));
    await api.resume(readStop(stop), 'fixed');
    expect(transport.requests.last.body, {'scope': 'user', 'reason': 'fixed', 'surface': 'mobile'});
    expect(transport.requests.map((r) => r.path), [
      '/api/capabilities', '/api/trust/kill-switch/resume',
    ]);
  }));

  testWidgets('Spanish queue uses the Core preview and one tap decision', (tester) => withTransport(() async {
    final api = await discover(features: {
      'api_version': 'v1', 'base': '/api/trust', 'risk_tiers': true, 'approvals': true,
    });
    transport.response = {'approvals': [message]};
    await tester.pumpWidget(MaterialApp(
      theme: blastoTheme(Brightness.light),
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: TrustScreen(api),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Riesgo alto'), findsOneWidget);
    expect(find.textContaining('[redacted]'), findsOneWidget);
    expect(find.text('Emitir permiso temporal'), findsNothing);
    expect(find.text('Simular corrección'), findsNothing);
    expect(find.text('Disyuntores'), findsNothing);
    await tester.tap(find.text('Denegar'));
    await tester.pumpAndSettle();
    expect(transport.requests.where((r) => r.method == 'POST').single.path, endsWith('/deny'));
    await tester.pumpWidget(const SizedBox());
  }));

  testWidgets('Trust keeps approvals and emergency stop, and can open Core', (tester) => withTransport(() async {
    final api = await discover();
    transport.response = {'approvals': [message], 'stops': [stop]};
    Uri? opened;
    await tester.pumpWidget(MaterialApp(
      theme: blastoTheme(Brightness.light),
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: TrustScreen(api, coreUrl: Uri.parse('https://core.example'), openCore: (url) async {
        opened = url;
        return true;
      }),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Pending approvals'), findsOneWidget);
    expect(find.text('Emergency stop'), findsOneWidget);
    expect(find.text('Issue lease'), findsNothing);
    expect(find.text('Simulate remediation'), findsNothing);
    expect(find.text('Circuit breakers'), findsNothing);
    expect(find.text('Audit trail'), findsNothing);
    expect(find.text('Hard limits and usage'), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-core')));
    await tester.pumpAndSettle();
    expect(opened, Uri.parse('https://core.example'));
    await tester.pumpWidget(const SizedBox());
  }));

  testWidgets('failed emergency stop read still loads pending approvals', (tester) => withTransport(() async {
    final api = await discover();
    transport.statusByPath['/api/trust/kill-switch'] = 500;
    transport.response = {'approvals': [message], 'stops': [stop], 'code': 'invalid_response'};
    await tester.pumpWidget(MaterialApp(
      theme: blastoTheme(Brightness.light),
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: TrustScreen(api),
    ));
    await tester.pumpAndSettle();
    expect(find.text('message.send'), findsOneWidget);
    expect(find.textContaining('Unable to complete this request'), findsOneWidget);
    expect(transport.requests.map((r) => r.path), containsAll([
      '/api/trust/kill-switch',
      '/api/trust/approvals',
    ]));
    await tester.pumpWidget(const SizedBox());
  }));
}
