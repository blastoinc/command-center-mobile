import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const platform = MethodChannel('dev.blasto.command.center/native');

class SessionUnavailable implements Exception {}

class WorkspaceSession {
  final String surface;
  final String token;
  final int generation;
  WorkspaceSession._(this.surface, this.token, this.generation);
}

class SessionManager extends ChangeNotifier {
  bool? _connected;
  int _generation = 0;

  bool get carPlayConnected => _connected == true;
  int get generation => _generation;

  void setCarPlayConnected(bool connected) {
    // Invalidate pending reads and voice prompts before any asynchronous work.
    _connected = connected;
    _generation++;
    notifyListeners();
  }

  void checkCurrent(int generation) {
    if (generation != _generation) throw SessionUnavailable();
  }

  Future<WorkspaceSession> requireSession({String? surface}) async {
    final current = _generation;
    // The scene may have connected before the Flutter engine was listening.
    if (_connected == null) {
      final connected = await platform.invokeMethod<bool>('isCarplayConnected');
      checkCurrent(current);
      if (connected == null) throw SessionUnavailable();
      _connected = connected;
    }
    final active = carPlayConnected ? 'carplay' : 'mobile';
    // A caller can require a surface, but cannot override the active one.
    if (surface != null && surface != active) throw SessionUnavailable();
    final token = carPlayConnected
        ? await _carPlayToken()
        : await platform.invokeMethod<String>('session');
    checkCurrent(current);
    if (token == null || token.isEmpty || token.contains(RegExp(r'[^\x21-\x7e]'))) {
      throw SessionUnavailable();
    }
    return WorkspaceSession._(active, token, current);
  }

  Future<String> _carPlayToken() async {
    final record = await platform.invokeMethod<String>('carplaySession');
    if (record == null) throw SessionUnavailable();
    // Only the trusted host can supply the binding of an opaque credential.
    // Never infer it from the storage key, a request header or a model reply.
    final Object? binding;
    try {
      binding = jsonDecode(record);
    } on FormatException {
      // FormatException can include the credential in its source.
      throw SessionUnavailable();
    }
    if (binding is! Map || binding['surface'] != 'carplay') {
      throw SessionUnavailable();
    }
    final token = binding['token'];
    if (token is! String) throw SessionUnavailable();
    // Read the phone credential only to reject an accidental duplicate.
    final mobile = await platform.invokeMethod<String>('session');
    if (token == mobile?.trim()) throw SessionUnavailable();
    return token;
  }
}
