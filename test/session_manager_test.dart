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
      final csv = url.queryParameters['format'] == 'csv' && transport.status == 200;
      return _Response(transport.status, csv ? 'id,at' : jsonEncode({
        'ok': transport.status == 200, 'api_version': 'v1', ...transport.response,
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

  Future<TrustClient> discover({bool driving = false, Wire features = flags}) async {
    sessions.setCarPlayConnected(driving);
    transport.capabilities = {'trust_guardrails': features};
    return (await TrustClient.discover(client))!;
  }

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
    final api = await discover(features: {'api_version': 'v1', 'base': '/api/trust', 'audit': true});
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

  test('caps keep zeroes, exact bot IDs, alerts and unlimited omissions', () => withTransport(() async {
    final api = await discover();
    for (final input in ['-1', '0.1', '9007199254740992']) {
      expect(() => parseLimit('tokens', input), throwsA(isA<TrustFailure>()));
    }
    expect(() => parseLimit('spend_usd', '0.0000001'), throwsA(isA<TrustFailure>()));
    final daily = readMetrics({'tokens': 0, 'spend_usd': parseLimit('spend_usd', '0,000001')});
    await api.setCaps('bot', 'a&b', daily, readMetrics({}));
    expect(transport.requests.last.method, 'PUT');
    expect(transport.requests.last.body, {
      'scope': 'bot', 'bot_id': 'a&b', 'daily': {'tokens': 0, 'spend_usd': 0.000001}, 'monthly': {},
    });
    transport.response = {'alerts': [
      for (final threshold in [75, 90]) {
        'threshold': threshold, 'used': 100, 'limit': 100, 'remaining': 0, 'metric': 'tool_calls',
        'scope': 'user', 'period': 'monthly', 'date': '2026-12',
      },
    ], 'frozen': true};
    final usage = await api.usage('a&b');
    expect(transport.requests.last.url.queryParameters, {'bot_id': 'a&b'});
    expect(usage.alerts.map((h) => h.threshold), [75, 90]);
    expect(usage.frozen, isTrue);
  }));

  test('filtered audit exports match the search and only reversible hooks can undo', () => withTransport(() async {
    final api = await discover();
    const entry = {
      'id': 'job/1', 'at': '2026-12-22T00:00:00Z', 'actor': 'operator', 'tenant': 'a',
      'action': 'jobs.submit', 'risk_tier': 'write_reversible', 'decision': 'allow',
      'undo': {'type': 'stop'},
    };
    transport.response = {'entries': [entry]};
    const filters = {'q': 'a&b', 'actor': 'operator', 'from': '2026-12-01T00:00:00Z'};
    final item = (await api.audit(filters)).single;
    expect(transport.requests.last.url.queryParameters, filters);
    expect(jsonDecode(await api.export(filters, csv: false)), [entry]);
    expect(transport.requests.last.url.queryParameters, {...filters, 'format': 'json'});
    expect(await api.export(filters, csv: true), 'id,at');
    expect(transport.requests.last.url.queryParameters, {...filters, 'format': 'csv'});
    expect(canUndo(readAudit({...entry, 'risk_tier': 'high_risk'})), isFalse);
    expect(canUndo(readAudit({...entry, 'undo': null})), isFalse);
    await api.undo(item);
    expect(transport.requests.last.url.pathSegments, ['api', 'trust', 'audit', 'job/1', 'undo']);
    expect(transport.requests.last.body, {'surface': 'mobile'});
  }));

  test('leases verify exact context, reject wildcard or expanded grants, and revoke by ID', () => withTransport(() async {
    final api = await discover();
    const task = {'bot_id': 'a', 'task_id': 'b', 'org_id': 'c', 'surface': 'mobile'};
    final context = readContext(task);
    await expectLater(api.issue(context, ['email:*'], 10), throwsA(isA<TrustFailure>()));
    await expectLater(api.issue(context, ['email:read'], 901), throwsA(isA<TrustFailure>()));
    final issued = UniqueKey().toString();
    transport.response = {
      'lease': {...task, 'id': 'lease', 'user': 'owner', 'scopes': ['email:read'],
        'expires_at': 123.5, 'revoked': false},
      'lease_token': issued,
    };
    final grant = await api.issue(context, ['email:read'], 300);
    expect(grant.lease.expires_at.millisecondsSinceEpoch, 123500);
    expect(transport.requests.last.body, {...task, 'scopes': ['email:read'], 'ttl_seconds': 300});
    await expectLater(api.verify(grant, ['email:send']), throwsA(isA<TrustFailure>()));
    transport.response = {'valid': true};
    await api.verify(grant, ['email:read']);
    expect(transport.requests.last.body, {...task, 'scopes': ['email:read'], 'lease_token': issued});
    await api.revoke('lease');
    expect(transport.requests.last.path, '/api/trust/leases/lease/revoke');
    expect(transport.requests.any((r) => r.url.toString().contains(issued)), isFalse);
    transport.response = {'value': '[redacted]'};
    expect(await api.redact({}), '[redacted]');
  }));

  test('simulation never commits, alerts deduplicate, reset and resume are separate', () => withTransport(() async {
    final api = await discover();
    transport.response = {
      'action': 'standards.remediate', 'decision': 'deny', 'risk_tier': 'future', 'code': 'paused',
    };
    final d = await api.simulate('standards.remediate', {}, bot: 'b');
    expect(d.risk_tier, 'future');
    expect(d.code, 'paused');
    expect(transport.requests.last.body, {
      'action': 'standards.remediate', 'bot_id': 'b', 'payload': {}, 'surface': 'mobile',
    });
    const rule = {'bot_id': 'b', 'service': 'jobs', 'signal': 'error'};
    const alert = {...rule, 'id': 'a', 'rule_id': 'r', 'at': '2026-12-22T00:00:00Z', 'source': 'pulse'};
    transport.response = {
      'rules': [{...rule, 'id': 'r', 'threshold': 3, 'window_seconds': 60, 'open': true}],
      'alerts': [alert, alert],
    };
    final result = await api.breakers();
    expect(result.alerts.single.source, 'pulse');
    await expectLater(api.reset(result.rules.single, ' '), throwsA(isA<TrustFailure>()));
    await api.reset(result.rules.single, 'fixed');
    await expectLater(api.resume(readStop(stop), ''), throwsA(isA<TrustFailure>()));
    await api.resume(readStop(stop), 'fixed');
    expect(transport.requests.last.body, {'scope': 'user', 'reason': 'fixed', 'surface': 'mobile'});
    expect(transport.requests.map((r) => r.path), [
      '/api/capabilities', '/api/trust/dry-run', '/api/trust/breakers',
      '/api/trust/breakers/r/reset', '/api/trust/kill-switch/resume',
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
    await tester.tap(find.text('Denegar'));
    await tester.pumpAndSettle();
    expect(transport.requests.where((r) => r.method == 'POST').single.path, endsWith('/deny'));
    await tester.pumpWidget(const SizedBox());
  }));
}
