import 'package:flutter/material.dart';
import 'l10n/app_localizations.dart';
import 'screens/calm_home_screen.dart';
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
  final client = ControlPlaneClient(
    Uri.parse(const String.fromEnvironment('COMMAND_CENTER_URL')),
    SessionManager(),
  );
  runApp(CommandCenterApp(client: client, callbacks: callbacks, theme: theme));
}

class CommandCenterApp extends StatelessWidget {
  final ControlPlaneClient client;
  final CoreCallbacks? callbacks;
  final ThemeController theme;
  const CommandCenterApp({required this.client, required this.theme, this.callbacks, super.key});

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
        home: CalmHomeScreen(client, callbacks: callbacks, theme: theme),
      ),
    );
  }
}
