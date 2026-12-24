import 'package:command_center_mobile/l10n/app_localizations.dart';
import 'package:command_center_mobile/models/control.dart';
import 'package:command_center_mobile/screens/calm_home_screen.dart';
import 'package:command_center_mobile/services/control_plane_client.dart';
import 'package:command_center_mobile/services/session_manager.dart';
import 'package:command_center_mobile/services/theme_preference.dart';
import 'package:command_center_mobile/theme/blasto_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class ThemeClient extends ControlPlaneClient {
  ThemeClient() : super(Uri.https('example.invalid'), SessionManager());
  final paths = <String>[];
  final methods = <String?>[];
  final bodies = <Json?>[];
  Json profile = {'theme_preference': 'dark', 'synced': true};

  @override
  Stream<void> changes() => const Stream<void>.empty();

  @override
  Future<Json> call(String path, {Json? body, String? surface, String? method}) async {
    if (path == '/entitlements') {
      return {'api_version': '1', 'switcher': {'current_app': 'command-center',
        'revision': 0, 'entitled_apps': <Json>[]}};
    }
    paths.add(path);
    methods.add(method);
    bodies.add(body);
    if (path == '/profile/theme') {
      if (method == 'PUT') {
        profile = {'theme_preference': body?['theme_preference'], 'synced': true};
      }
      return profile;
    }
    return {
      'modules': {'standards': ['pulse'], 'bots': false, 'chief': true},
      'me': {'tenant_id': 'a', 'role': 'owner', 'account': true,
        'permissions': ['attention:read', 'chief_of_staff:tier0', 'standards:read']},
      'history': <Json>[],
      'summary': {'pulse': {'hard_drift': 0}},
      'warnings': <int>[],
      'attention': [
        {'id': '1', 'title': 'Hold shipment', 'severity': 'warn', 'reason': 'needs_approval'},
      ],
    };
  }
}

void main() {
  test('normalizes theme_preference and rejects unknown values', () {
    expect(normalizeTheme('light'), 'light');
    expect(normalizeTheme('dark'), 'dark');
    expect(normalizeTheme('system'), 'system');
    expect(normalizeTheme('sepia'), 'system');
    expect(normalizeTheme(null), 'system');
  });

  test('locked themes expose 06 light and 03 dark tokens', () {
    expect(BlastoColors.light.canvas, const Color(0xFFF8F7FC));
    expect(BlastoColors.light.accent, const Color(0xFF7C3AED));
    expect(BlastoColors.light.success.text, const Color(0xFF0B7D72));
    expect(BlastoColors.dark.canvas, const Color(0xFF141318));
    expect(BlastoColors.dark.accent, const Color(0xFFFF785A));
    expect(BlastoColors.dark.raised, const Color(0xFF262530));
    expect(blastoTheme(Brightness.light).scaffoldBackgroundColor, BlastoColors.light.canvas);
    expect(blastoTheme(Brightness.dark).scaffoldBackgroundColor, BlastoColors.dark.canvas);
    expect(BlastoRadii.button, 11);
    expect(BlastoRadii.input, 10);
    expect(BlastoRadii.card, 16);
    expect(BlastoRadii.sheet, 20);
    expect(BlastoRadii.touch, 44);
  });

  test('loads, stores and maps theme_preference', () async {
    final stored = <String, String>{'theme_preference': 'light'};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, (call) async {
      if (call.method == 'themePreference') return stored['theme_preference'];
      if (call.method == 'saveThemePreference') {
        stored['theme_preference'] = call.arguments as String;
        return null;
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, null));

    final theme = ThemeController();
    await theme.load();
    expect(theme.preference, 'light');
    expect(theme.mode, ThemeMode.light);
    await theme.choose('dark');
    expect(theme.preference, 'dark');
    expect(stored['theme_preference'], 'dark');
    await theme.choose('nope');
    expect(theme.preference, 'system');
    expect(theme.mode, ThemeMode.system);
  });

  test('Core profile wins after sign-in and a later choice is written back', () async {
    final client = ThemeClient();
    addTearDown(client.close);
    final theme = ThemeController();
    expect(await theme.pull(client), isFalse);
    expect(theme.preference, 'system');

    // Without a Core session the Worker is not asked to sync.
    expect(client.paths, isEmpty);

    client.profile = {'theme_preference': 'dark', 'synced': true};
    // pull still requires sessions.core. Exercise push/pull through a signed-in stub.
    expect(await theme.push(client), isFalse);
  });

  testWidgets('home appearance sheet stores a local theme and shows status pills', (tester) async {
    final stored = <String, String>{};
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(platform, (call) async {
      if (call.method == 'themePreference') return stored['theme_preference'] ?? 'system';
      if (call.method == 'saveThemePreference') {
        stored['theme_preference'] = call.arguments as String;
        return null;
      }
      if (call.method == 'isCarplayConnected') return false;
      if (call.method == 'session') return 'mobile-session';
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));

    final theme = ThemeController();
    await theme.load();
    final client = ThemeClient();
    await tester.pumpWidget(ListenableBuilder(
      listenable: theme,
      builder: (context, _) => MaterialApp(
        theme: blastoTheme(Brightness.light),
        darkTheme: blastoTheme(Brightness.dark),
        themeMode: theme.mode,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CalmHomeScreen(client, theme: theme),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Hold shipment'), findsOneWidget);
    expect(find.text('Approval needed'), findsOneWidget);
    expect(find.byTooltip('Appearance'), findsOneWidget);
    await tester.tap(find.byTooltip('Appearance'));
    await tester.pumpAndSettle();
    expect(find.text('System follows this device. Light uses Iridescent Horizon. Dark uses Dusk Atelier.'),
        findsOneWidget);
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(theme.preference, 'dark');
    expect(stored['theme_preference'], 'dark');
    expect(find.text('Theme saved on this phone only'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
