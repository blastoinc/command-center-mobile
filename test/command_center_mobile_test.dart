import 'dart:convert';

import 'package:command_center_mobile/l10n/app_localizations.dart';
import 'package:command_center_mobile/models/control.dart';
import 'package:command_center_mobile/screens/calm_home_screen.dart';
import 'package:command_center_mobile/screens/standards_screen.dart';
import 'package:command_center_mobile/services/car_play_template_controller.dart';
import 'package:command_center_mobile/services/car_play_voice_controller.dart';
import 'package:command_center_mobile/services/control_plane_client.dart';
import 'package:command_center_mobile/services/guards.dart';
import 'package:command_center_mobile/services/session_manager.dart';
import 'package:command_center_mobile/theme/blasto_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeClient extends ControlPlaneClient {
  FakeClient() : super(Uri.https('example.invalid'), SessionManager());
  final paths = <String>[];
  final bodies = <Json?>[];
  String tenant = 'a';
  @override
  Stream<void> changes() => const Stream<void>.empty();

  @override
  Future<Json> call(String path, {Json? body, String? surface, String? method}) async {
    if (path == '/entitlements') {
      return {'api_version': '1', 'switcher': {'current_app': 'command-center',
        'revision': 0, 'entitled_apps': <Json>[]}};
    }
    paths.add(path);
    bodies.add(body);
    if (surface == 'carplay') return {'parked': true};
    return {
      'modules': {'standards': ['pulse'], 'bots': false, 'chief': true},
      'me': {'tenant_id': tenant, 'role': 'owner', 'account': true,
        'permissions': ['attention:read', 'chief_of_staff:tier0', 'standards:read']},
      'history': [
        {'prompt': 'Status', 'text': 'Workspace $tenant'},
      ],
      'summary': {'pulse': {'hard_drift': 0}},
      'warnings': <int>[],
    };
  }
}

class TrustHomeClient extends FakeClient {
  bool enabled = true;

  @override
  Future<Json> capabilities(WorkspaceSession session) async => {
    'capabilities': {
      if (enabled) 'trust_guardrails': {
        'api_version': 'v1', 'base': '/api/trust', 'kill_switch': true, 'audit': true,
      },
    },
  };

  @override
  Future<Object> trustRequest(WorkspaceSession bound, String method, String path,
      {Json? body, bool csv = false}) async {
    paths.add(path);
    bodies.add(body);
    return {
      'stops': [{'id': 'stop', 'scope': 'store', 'scope_id': 'store-$tenant'}],
      'entries': [{
        'id': 'event', 'at': '2026-12-22T00:00:00Z', 'actor': 'operator', 'tenant': tenant,
        'surface': 'web', 'action': 'audit-$tenant', 'risk_tier': 'read', 'decision': 'allow',
      }],
    };
  }
}

class _HelpAssetBundle extends PlatformAssetBundle {
  _HelpAssetBundle(this.path, this.document);

  final String path;
  final String document;

  @override
  Future<String> loadString(String key, {bool cache = true}) {
    // Create the future in the widget test zone, where pump can complete it.
    if (key == path) return Future.value(document);
    return super.loadString(key, cache: cache);
  }
}

Widget app(Widget screen, {Locale? locale}) => MaterialApp(
  theme: blastoTheme(Brightness.light),
  darkTheme: blastoTheme(Brightness.dark),
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: screen,
);

void main() {
  test('Astra pin rejects substitution at runtime', () {
    final guard = AstraEnforcementGuard();
    guard.verify({'model_id': 'astra-6.3-ultra'});
    expect(() => guard.verify({'model_id': 'other'}), throwsStateError);
  });
  test('tenant, product, store and team constraints intersect', () {
    final guard = RbacGuard(Principal({
      'tenant_id': 'a', 'role': 'viewer', 'permissions': ['bots:read'],
      'store_ids': ['4'], 'team_ids': ['red'], 'product_scopes': ['pulse'],
    }));
    final row = <String, dynamic>{'tenant_id': 'a', 'store_ids': ['4'],
      'team_ids': ['red'], 'product_scope': ['pulse']};
    expect(guard.allows(Permission.botsRead, row), isTrue);
    expect(guard.allows(Permission.approve, row), isFalse);
    for (final change in [
      {'tenant_id': 'b'}, {'store_ids': ['7']}, {'team_ids': ['blue']}, {'product_scope': ['vibe']},
    ]) {
      expect(guard.allows(Permission.botsRead, {...row, ...change}), isFalse);
    }
  });
  test('compound standard with range and negation', () {
    const rule = StandardRule({
      'enforcement_mode': 'enforce',
      'rules_payload': {'all': [
        {'field': 'x', 'op': 'range', 'value': [0, 4]},
        {'not': {'field': 'name', 'op': 'regex', 'value': '^no'}},
      ]},
    });
    expect(rule.evaluate({'x': 2, 'name': 'yes'}), Drift.compliant);
    expect(rule.evaluate({'x': 6, 'name': 'yes'}), Drift.hardDrift);
    expect(rule.evaluate(null), Drift.stale);
  });
  testWidgets('standards show rules as sentences', (tester) async {
    await tester.pumpWidget(app(StandardsScreen([
      {
        'standard_id': 's1',
        'scope': {'type': 'store', 'ids': ['4']},
        'live': {
          'name': 'Hours',
          'description': 'Keep stores open',
          'version': 'v2',
          'rules_payload': {'all': [
            {'field': 'x', 'op': 'range', 'value': [0, 4]},
            {'not': {'field': 'name', 'op': 'regex', 'value': '^no'}},
          ]},
        },
        'history': [
          {'version': 'v2', 'state': 'published', 'change_summary': 'Widen hours'},
        ],
        'drift': [
          {'target_id': '4', 'status': 'compliant'},
        ],
      },
    ], (_) async {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hours'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Applies to'), findsOneWidget);
    expect(find.textContaining('Store: 4'), findsOneWidget);
    expect(find.textContaining('x is between 0 and 4'), findsOneWidget);
    expect(find.textContaining('Not: (name matches ^no)'), findsOneWidget);
    expect(find.textContaining('{'), findsNothing);
    expect(find.textContaining('Widen hours'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('nested standard groups keep their boundaries', (tester) async {
    await tester.pumpWidget(app(StandardsScreen([
      {
        'standard_id': 's1',
        'live': {
          'name': 'Required extra',
          'rules_payload': {'all': [
            {'any': [
              {'field': 'a', 'op': 'eq', 'value': 'A'},
              {'field': 'b', 'op': 'eq', 'value': 'B'},
            ]},
            {'field': 'c', 'op': 'eq', 'value': 'C'},
          ]},
        },
      },
      {
        'standard_id': 's2',
        'live': {
          'name': 'Any of three',
          'rules_payload': {'all': [
            {'any': [
              {'field': 'a', 'op': 'eq', 'value': 'A'},
              {'field': 'b', 'op': 'eq', 'value': 'B'},
              {'field': 'c', 'op': 'eq', 'value': 'C'},
            ]},
          ]},
        },
      },
    ], (_) async {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Required extra'));
    await tester.pumpAndSettle();
    expect(find.text('All of these: (Any of these: (a is A; b is B); c is C)'), findsOneWidget);
    await tester.tap(find.text('Any of three'));
    await tester.pumpAndSettle();
    expect(find.text('All of these: (Any of these: (a is A; b is B; c is C))'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('nothing forced on a single product home', (tester) async {
    await tester.pumpWidget(app(CalmHomeScreen(FakeClient())));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pulse'), findsOneWidget);
    expect(find.textContaining(RegExp('vibe', caseSensitive: false)), findsNothing);
    expect(find.text('Bot Roster'), findsNothing);
    expect(find.text('All clear'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('switching tenants closes the previous conversation', (tester) async {
    final client = FakeClient();
    await tester.pumpWidget(app(CalmHomeScreen(client)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Conversation'));
    await tester.pumpAndSettle();
    expect(find.text('Workspace a'), findsOneWidget);

    client.tenant = 'b';
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('Workspace a'), findsNothing);
    await tester.tap(find.byTooltip('Conversation'));
    await tester.pumpAndSettle();
    expect(find.text('Workspace b'), findsOneWidget);
    expect(find.text('Workspace a'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('workspace changes close Core Trust and invalidate native pause targets', (tester) async {
    final client = TrustHomeClient();
    final messenger = tester.binding.defaultBinaryMessenger;
    final car = jsonEncode({'surface': 'carplay', 'token': UniqueKey().toString()});
    final phone = UniqueKey().toString();
    messenger.setMockMethodCallHandler(platform, (call) async => switch (call.method) {
      'isCarplayConnected' => false,
      'session' => phone,
      'carplaySession' => car,
      _ => null,
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));

    Future<Object?> send(String method, [Object? arguments]) async {
      Object? result;
      await messenger.handlePlatformMessage(
        platform.name, platform.codec.encodeMethodCall(MethodCall(method, arguments)),
        (data) => result = platform.codec.decodeEnvelope(data!),
      );
      return result;
    }

    await tester.pumpWidget(app(CalmHomeScreen(client), locale: const Locale('en')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trust & Guardrails'));
    await tester.pumpAndSettle();
    expect(find.text('Emergency stop'), findsOneWidget);
    expect(find.textContaining('store-a'), findsOneWidget);
    expect(find.text('Audit trail'), findsNothing);

    client.tenant = 'b';
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.textContaining('store-a'), findsNothing);
    await send('carplayConnected');
    await tester.pumpAndSettle();
    expect(find.text('Trust & Guardrails'), findsNothing);
    final menu = await send('templates') as Map;
    expect((menu['pauses'] as List).single['id'], 'user');
    final target = {'id': 'user', 'revision': menu['revision']};
    await send('trustPause', target);
    expect(client.bodies.last, {'surface': 'carplay', 'scope': 'user'});
    client.tenant = 'c';
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    await send('trustPause', target);
    expect(client.paths.where((p) => p == '/kill-switch/pause'), hasLength(1));
    client.enabled = false;
    await send('carplayDisconnected');
    await tester.pumpAndSettle();
    expect(find.text('Trust & Guardrails'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('native CarPlay callbacks refuse reads and triggers without a binding', (tester) async {
    final client = FakeClient();
    final spoken = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(platform, (call) async {
      if (call.method == 'speak') spoken.add(call.arguments as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
    Future<Object?> send(String method, [Object? arguments]) async {
      Object? result;
      await messenger.handlePlatformMessage(
        platform.name,
        platform.codec.encodeMethodCall(MethodCall(method, arguments)),
        (data) => result = platform.codec.decodeEnvelope(data!),
      );
      return result;
    }

    await tester.pumpWidget(app(CalmHomeScreen(client), locale: const Locale('en')));
    await tester.pumpAndSettle();
    await send('carplayConnected');
    await tester.pumpAndSettle();
    expect(client.sessions.carPlayConnected, isTrue);
    final templates = await send('templates') as Map;
    expect(templates['queue'], isEmpty);
    await send('trigger', 0);
    await send('read', 'item');
    final t = AppLocalizations.of(tester.element(find.byType(CalmHomeScreen)))!;
    expect(spoken, [t.carplayUnavailable, t.carplayUnavailable]);
    await send('carplayDisconnected');
    await tester.pumpAndSettle();
    expect(client.sessions.carPlayConnected, isFalse);
    await send('trigger', 0);
    expect(client.paths, ['/home', '/home', '/home']);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (language, title, heading) in [
    ('en', 'Help Assistant', 'Find work that needs attention'),
    ('es', 'Asistente de ayuda', 'Consulte los asuntos pendientes'),
  ]) {
    testWidgets('home opens the bundled $language help panel', (tester) async {
      final client = FakeClient();
      final path = 'docs/$language.md';
      final document = await tester.runAsync(() => rootBundle.loadString(path, cache: false));
      await tester.pumpWidget(DefaultAssetBundle(
        bundle: _HelpAssetBundle(path, document!),
        child: app(CalmHomeScreen(client), locale: Locale(language)),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(title));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.text(heading), findsOneWidget);
      expect(client.paths, ['/home']);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byTooltip(title), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('native CarPlay triggers follow menu order and park high-impact work', () async {
    final client = FakeClient();
    addTearDown(client.close);
    final spoken = <String>[];
    final t = await AppLocalizations.delegate.load(const Locale('en'));
    final voice = CarPlayVoiceController(client, t, (s) async { spoken.add(s); }, () async => 'Publish');
    final controller = CarPlayTemplateController(voice, []);
    expect(controller.labels, [t.brief, t.voice, t.urgent]);
    await controller.activate(0);
    await controller.activate(1);
    await controller.activate(2);
    expect(spoken, [t.listening, t.parked, t.listening, t.parked, t.listening, t.clear]);
    expect(client.paths, ['/chief-of-staff/turn', '/chief-of-staff/turn']);
    expect(client.bodies, [
      {'prompt': t.brief, 'voice': true},
      {'prompt': 'Publish', 'voice': true},
    ]);
    await voice.respond({'confirmation': {'tier': 2}});
    expect(spoken.last, t.invalid);
    expect(client.paths, hasLength(2));
  });

  test('urgent queue limits items and hands off only the selected item', () async {
    final client = FakeClient();
    addTearDown(client.close);
    final t = await AppLocalizations.delegate.load(const Locale('en'));
    final voice = CarPlayVoiceController(client, t, (s) async {}, () async => 'yes');
    final controller = CarPlayTemplateController(voice, [
      for (var i = 0; i < 4; i++)
        AttentionItem({'id': '$i', 'title': 'Item $i', 'severity': 'warn', 'reason': 'blocked'}),
    ]);
    expect(controller.queue.map((item) => item.id), ['0', '1', '2']);
    await controller.voice.read(controller.queue[1]);
    expect(client.paths, ['/handoff/desk']);
    expect(client.bodies.single, {'id': '1'});
  });

  test('CarPlay waits for spoken approval before confirming operational writes', () async {
    final client = FakeClient();
    addTearDown(client.close);
    final t = await AppLocalizations.delegate.load(const Locale('en'));
    final spoken = <String>[];
    var answer = 'no';
    final voice = CarPlayVoiceController(client, t, (s) async { spoken.add(s); }, () async => answer);
    const change = {
      'confirmation': {
        'id': 'change',
        'tier': 1,
        'spoken': true,
        'impact': {'action': 'pause', 'name': 'Bot'},
      },
    };
    await voice.respond(change);
    expect(spoken.single, '${t.pause} Bot. ${t.confirmVoice}');
    expect(client.paths, isEmpty);
    answer = t.confirm;
    await voice.respond(change);
    expect(client.paths, ['/confirm']);
    expect(client.bodies.single, {'id': 'change', 'spoken': true});

    client.sessions.setCarPlayConnected(true);
    final interrupted = CarPlayVoiceController(client, t, (s) async {}, () async {
      client.sessions.setCarPlayConnected(false);
      client.sessions.setCarPlayConnected(true);
      return t.confirm;
    });
    await expectLater(interrupted.respond(change), throwsA(isA<SessionUnavailable>()));
    expect(client.paths, ['/confirm']);
  });
}
