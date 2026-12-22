import 'package:flutter/material.dart';
import 'l10n/app_localizations.dart';
import 'screens/calm_home_screen.dart';
import 'services/control_plane_client.dart';
import 'services/session_manager.dart';

void main() {
  final client = ControlPlaneClient(
    Uri.parse(const String.fromEnvironment('COMMAND_CENTER_URL')),
    SessionManager(),
  );
  runApp(MaterialApp(
    title: 'Command Center Mobile',
    theme: ThemeData(colorSchemeSeed: const Color(0xff086459)),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: CalmHomeScreen(client),
  ));
}
