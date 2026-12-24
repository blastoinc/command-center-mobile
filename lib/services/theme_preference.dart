import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'control_plane_client.dart';
import 'session_manager.dart';

const themeSetting = 'theme_preference';
const themeValues = ['system', 'light', 'dark'];

String normalizeTheme(Object? value) =>
    value is String && themeValues.contains(value) ? value : 'system';

/// Device cache for theme_preference. Core is the source of truth after sign-in.
class ThemeController extends ChangeNotifier {
  String preference = 'system';
  bool loaded = false;
  bool _picked = false;
  int _sync = 0;

  ThemeMode get mode => switch (preference) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  Future<void> load() async {
    try {
      preference = normalizeTheme(await platform.invokeMethod<String>('themePreference'));
    } on MissingPluginException {
      preference = 'system';
    } on PlatformException {
      preference = 'system';
    }
    loaded = true;
    notifyListeners();
  }

  Future<bool> choose(String next, {ControlPlaneClient? client}) async {
    preference = normalizeTheme(next);
    _picked = true;
    notifyListeners();
    await _store(preference);
    if (client == null) return false;
    return push(client);
  }

  /// Applies the Core profile after sign-in unless the user just picked a theme.
  Future<bool> pull(ControlPlaneClient client) async {
    if (client.sessions.carPlayConnected || client.sessions.core == null) return false;
    final id = ++_sync;
    try {
      final result = await client.call('/profile/theme', surface: 'mobile');
      if (id != _sync || _picked) return result['synced'] == true;
      final saved = result['theme_preference'];
      if (result['synced'] == true && saved is String && themeValues.contains(saved)) {
        preference = saved;
        notifyListeners();
        await _store(preference);
        return true;
      }
    } on Exception {
      // Keep the device value when Core or the Worker cannot confirm.
    }
    return false;
  }

  Future<bool> push(ControlPlaneClient client) async {
    if (client.sessions.carPlayConnected || client.sessions.core == null) return false;
    final id = ++_sync;
    try {
      final result = await client.call('/profile/theme',
          body: {'theme_preference': preference}, method: 'PUT', surface: 'mobile');
      return id == _sync && result['synced'] == true;
    } on Exception {
      return false;
    }
  }

  Future<void> _store(String value) async {
    try {
      await platform.invokeMethod<void>('saveThemePreference', value);
    } on MissingPluginException {
      // Tests and hosts without native storage keep the in-memory value.
    } on PlatformException {
      // The next launch falls back to system if the write did not land.
    }
  }
}
