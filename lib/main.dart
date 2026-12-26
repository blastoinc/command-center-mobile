import 'package:flutter/material.dart';
import 'l10n/app_localizations.dart';
import 'screens/calm_home_screen.dart';
import 'services/blasto_accounts.dart';
import 'services/blasto_url.dart';
import 'services/control_plane_client.dart';
import 'services/core_callbacks.dart';
import 'services/session_manager.dart';
import 'services/theme_preference.dart';
import 'theme/blasto_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final callbacks = CoreCallbacks();
  final theme = ThemeController();
  await theme.load();
  final urls = BlastoUrlStore();
  await urls.load();
  final accounts = BlastoAccountStore();
  await accounts.sync();
  var origin = Uri();
  final seed = accounts.active?.blastoUrl ?? urls.prefill();
  if (seed.isNotEmpty) {
    try {
      origin = (await resolveBlastoUrl(seed)).commandCenter;
    } on Exception {
      try {
        origin = normalizeBlastoUrl(seed);
      } on InvalidBlastoUrl {
        origin = Uri();
      }
    }
  }
  final sessions = SessionManager()..accounts = accounts;
  final client = ControlPlaneClient(origin, sessions);
  if (accounts.active != null) {
    final restored = await accounts.restoreActive(client);
    if (restored != null) {
      try {
        await sessions.adopt(restored);
      } on Exception {
        // A saved account that the Worker refuses falls back to sign-in.
      }
    }
  }
  runApp(CommandCenterApp(client: client, callbacks: callbacks, theme: theme, urls: urls, accounts: accounts));
}

class CommandCenterApp extends StatelessWidget {
  final ControlPlaneClient client;
  final CoreCallbacks? callbacks;
  final ThemeController theme;
  final BlastoUrlStore? urls;
  final BlastoAccountStore? accounts;
  const CommandCenterApp({required this.client, required this.theme, this.callbacks, this.urls, this.accounts, super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: theme,
      builder: (context, _) => MaterialApp(
        title: 'Command Center Mobile',
        theme: blastoTheme(Brightness.light),
        darkTheme: blastoTheme(Brightness.dark),
        themeMode: theme.mode,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CalmHomeScreen(client, callbacks: callbacks, theme: theme, urls: urls, accounts: accounts),
      ),
    );
  }
}
