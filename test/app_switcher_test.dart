import 'dart:async';
import 'dart:io';

import 'package:command_center_mobile/l10n/app_localizations.dart';
import 'package:command_center_mobile/models/control.dart';
import 'package:command_center_mobile/screens/app_switcher_bar.dart';
import 'package:command_center_mobile/services/app_switcher.dart';
import 'package:command_center_mobile/theme/blasto_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher/url_launcher.dart';

Json appRow(String id, String name, {bool native = true}) => {
  'id': id,
  'name': name,
  'icon_key': id,
  'uri_scheme': native ? 'blasto-$id://' : null,
  'web_url': 'https://$id.customer.example',
  'sso_handoff': true,
};

final current = appRow('command-center', 'Command Center');
final vibe = appRow('vibe', 'Blasto Vibe');
final core = appRow('core', 'Blasto Core', native: false);

Json response(List<Json> apps, {int revision = 1}) => {
  'api_version': '1',
  'switcher': {'current_app': currentApp, 'revision': revision, 'entitled_apps': apps},
};

Widget host(SwitcherController controller, String language, {bool dark = false}) => MaterialApp(
  theme: blastoTheme(dark ? Brightness.dark : Brightness.light),
  locale: Locale(language),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: ListenableBuilder(listenable: controller, builder: (context, _) =>
      Scaffold(appBar: switcherBar(context, controller, []))),
);

void main() {
  test('requires v1 and filters malformed, duplicate and unknown rows in place', () {
    final payload = response([
      current, vibe, vibe, core,
      {...appRow('pulse', 'Blasto Pulse'), 'uri_scheme': 'other://'},
      appRow('unknown', 'Unknown'),
    ]);
    expect(SwitcherPayload.parse(payload)!.apps.map((a) => a.id), [currentApp, 'vibe', 'core']);
    expect(SwitcherPayload.parse({...payload, 'api_version': 'v1'}), isNull);
    expect(SwitcherPayload.parse(response([], revision: -1)), isNull);
    payload['switcher']['current_app'] = 'core';
    expect(SwitcherPayload.parse(payload), isNull);
    expect(SwitcherPayload.parse(response([
      {...vibe, 'web_url': null}, {...core, 'icon_key': 'bots'}, {...current, 'locked': true},
      appRow('admin', 'Blasto Admin', native: false),
    ]))!.apps, isEmpty);
  });

  test('origins exclude credentials, placeholder domains, paths and secret parameters', () {
    for (final url in [
      null, '', 'https://', 'http://remote.test', 'https://a@b.test', 'https://placeholder.test',
      'https://example.com', 'https://bad.invalid', 'https://a.test/path', 'https://a.test?x=1',
      'https://a.test/#fragment', 'https://a.test:65536', 'https://a..test', 'https://a.test\\evil',
    ]) {
      expect(switcherOrigin(url, local: true), isNull, reason: '$url');
    }
    for (final url in ['http://localhost:8080', 'http://127.0.0.1/']) {
      expect(switcherOrigin(url, local: false), isNull);
      expect(switcherOrigin(url, local: true), Uri.parse(url));
    }
    expect(switcherOrigin('https://[::1]:444/'), isNotNull);
  });

  test('legacy fallback, resume throttle, revision and transient cache with a refused read', () async {
    final paths = <String>[];
    var status = 200;
    var revision = 1;
    final controller = SwitcherController((path) async {
      paths.add(path);
      if (status == 0) {
        throw const SocketException('offline');
      }
      if (status != 200) {
        throw WorkerFailure(status);
      }
      if (path == '/entitlements') {
        return {};
      }
      return response(revision == 1 ? [current, vibe] : [current, core], revision: revision);
    });
    controller.bind('a');
    await pumpEventQueue();
    await controller.refresh(resumed: true);
    expect(paths, ['/entitlements', '/app-switcher']);
    revision++;
    controller.bind('a', revision: revision);
    await pumpEventQueue();
    expect(controller.apps.last.id, 'core');
    for (status in [500, 0]) {
      await controller.refresh();
      expect(controller.apps, hasLength(2));
    }
    status = 402;
    await controller.refresh();
    expect(controller.apps, isEmpty);
    expect(paths.last, '/entitlements');
    status = 200;
    await controller.refresh();
    expect(controller.apps, hasLength(2));
  });

  test('account changes and logout invalidate pending results', () async {
    final pending = Completer<Json>();
    var delayed = false;
    final controller = SwitcherController((_) async {
      if (delayed) {
        return pending.future;
      }
      return response([current, vibe]);
    });
    controller.bind('tenant/user');
    await pumpEventQueue();
    expect(controller.apps, hasLength(2));
    delayed = true;
    controller.bind('tenant/other');
    expect(controller.apps, isEmpty);
    controller.clear();
    pending.complete(response([current, core]));
    await pumpEventQueue();
    expect(controller.apps, isEmpty);
  });

  test('native probe and launch never include credentials and failures use the browser', () async {
    final apps = SwitcherPayload.parse(response([vibe, core]))!.apps;
    for (final scenario in ['success', 'missing', 'probe error', 'launch error', 'false', 'web', 'logout']) {
      final calls = <String>[];
      var valid = true;
      final opened = await (scenario == 'web' ? apps.last : apps.first).open(
        allowed: () => valid,
        probe: (uri) async {
          calls.add('probe $uri');
          if (scenario == 'probe error') {
            throw Exception();
          }
          if (scenario == 'logout') {
            valid = false;
          }
          return scenario != 'missing';
        },
        launch: (uri, {required mode}) async {
          calls.add('$mode $uri');
          if (mode == LaunchMode.inAppBrowserView) {
            return true;
          }
          if (scenario == 'launch error') {
            throw Exception();
          }
          return scenario == 'success';
        },
      );
      expect(opened, scenario != 'logout');
      expect(calls, [
        if (scenario != 'web') 'probe blasto-vibe://open',
        if (['success', 'launch error', 'false'].contains(scenario))
          'LaunchMode.externalApplication blasto-vibe://open',
        if (scenario != 'success' && scenario != 'logout')
          'LaunchMode.inAppBrowserView https://${scenario == 'web' ? 'core' : 'vibe'}.customer.example',
      ]);
    }
  });

  testWidgets('single app is static and dark icons carry the branding ring', (tester) async {
    final controller = SwitcherController((_) async => response([current]))..bind('a');
    await tester.pumpWidget(host(controller, 'en', dark: true));
    await tester.pumpAndSettle();
    expect(find.byType(TextButton), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
    final tile = tester.widgetList<Container>(find.byType(Container)).singleWhere(
        (item) => item.child is Image);
    final ring = (tile.foregroundDecoration! as BoxDecoration).border! as Border;
    expect(ring.top.color, BlastoColors.dark.muted.withValues(alpha: 0.70));
    expect(ring.top.width, 1);
    await tester.tap(find.text('Command Center'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });

  for (final (language, label, title) in [
    ('en', 'Switch Blasto app', 'Switch app'),
    ('es', 'Cambiar de aplicación de Blasto', 'Cambiar de aplicación'),
  ]) {
    testWidgets('$language selected row dismisses without reload and revocation closes sheet', (tester) async {
      var reads = 0;
      final controller = SwitcherController((_) async {
        reads++;
        return response([current, core, vibe]);
      })..bind('a');
      await tester.pumpWidget(host(controller, language));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp(label)), findsOneWidget);
      expect(tester.getSize(find.byType(TextButton)).height, greaterThanOrEqualTo(48));
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.text('Blasto Admin'), findsNothing);
      expect(tester.getTopLeft(find.text('Blasto Core')).dy,
          lessThan(tester.getTopLeft(find.text('Blasto Vibe')).dy));
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.selected == true),
          findsWidgets);
      await tester.tap(find.byIcon(Icons.check));
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);
      expect(reads, 1);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pumpAndSettle();
      controller.clear();
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
    });
  }
}
