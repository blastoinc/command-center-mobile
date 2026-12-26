import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'blasto_accounts.dart';
import 'core_sso.dart';

const platform = MethodChannel('dev.blasto.command.center/native');

class SessionUnavailable implements Exception {}

class WorkspaceSession {
  final String surface;
  final String token;
  final int generation;

  /// The Core sign-in behind this session, or null for a provisioned one.
  final CoreSession? core;
  WorkspaceSession._(this.surface, this.token, this.generation, this.core);

  /// Core renews its access token during a session. A provisioned token is the
  /// session.
  bool sameAs(WorkspaceSession other) =>
      surface == other.surface && generation == other.generation && identical(core, other.core) &&
      (core != null || token == other.token);
}

class SessionManager extends ChangeNotifier {
  BlastoAccountStore? accounts;
  bool? _connected;
  int _generation = 0;
  CoreSession? _core;
  bool _coreLoaded = false;
  bool _coreEnded = false;

  /// The Core sign-in, once a session has been requested.
  CoreSession? get core => _core;

  /// Whether Core ended the last sign-in, for example from another Blasto app.
  bool get coreEnded => _coreEnded;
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
    final core = await _loadCore();
    checkCurrent(current);
    final token = carPlayConnected
        ? await _carPlayToken(core)
        : core != null
            ? await _coreToken(core)
            : await platform.invokeMethod<String>('session');
    checkCurrent(current);
    if (token == null || token.isEmpty || token.contains(RegExp(r'[^\x21-\x7e]'))) {
      throw SessionUnavailable();
    }
    return WorkspaceSession._(active, token, current, carPlayConnected ? null : core);
  }

  Future<CoreSession?> _loadCore() async {
    if (_coreLoaded) return _core;
    final String? record;
    try {
      record = await platform.invokeMethod<String>('coreSession');
    } on MissingPluginException {
      // Hosts without Core sign-in only have provisioned sessions.
      return null;
    }
    if (_coreLoaded) return _core;
    _use(record == null ? null : CoreSession.decode(record));
    return _core;
  }

  void _use(CoreSession? core) {
    _coreLoaded = true;
    _core = core;
    if (core == null) return;
    core.onRenewed = () async {
      if (!identical(_core, core)) return;
      try {
        await platform.invokeMethod<void>('saveCoreSession', core.encode());
        await accounts?.updateTokens(core);
      } on PlatformException {
        // The next renewal saves again.
      }
    };
  }

  Future<String> _coreToken(CoreSession core) async {
    try {
      await _adoptSharedTokens(core);
      return await core.token();
    } on CoreSsoException catch (e) {
      if (e.reason == CoreFailure.ended) await _end(core);
      throw SessionUnavailable();
    }
  }

  Future<void> _adoptSharedTokens(CoreSession core) async {
    final store = accounts;
    if (store == null) return;
    await store.sync();
    final account = store.data.accounts.where((item) => item.id == core.subject).firstOrNull;
    if (account == null) return;
    core.adoptShared(
      accessToken: account.accessToken,
      refreshToken: account.refreshToken,
      idToken: account.idToken,
      expires: DateTime.tryParse(account.expiresAt),
    );
  }

  /// A mobile session for checking a new sign-in with the Worker.
  WorkspaceSession candidate(CoreSession core) {
    if (carPlayConnected) throw SessionUnavailable();
    return WorkspaceSession._('mobile', core.accessToken, _generation, core);
  }

  /// Replaces every session on this device, including the CarPlay record. It
  /// may belong to another user or workspace.
  Future<void> adopt(CoreSession core) async {
    await platform.invokeMethod<void>('adoptCoreSession', core.encode());
    _core?.close();
    _use(core);
    _coreEnded = false;
    _generation++;
    notifyListeners();
  }

  /// Checks with Core after the Worker refused a session.
  Future<void> recheck(WorkspaceSession session) async {
    final core = session.core;
    if (core == null || !identical(core, _core)) return;
    try {
      await core.recheck(session.token);
    } on CoreSsoException catch (e) {
      if (e.reason == CoreFailure.ended) await _end(core);
    } on Exception {
      // Core is unavailable. The next refused request checks again.
    }
  }

  /// Drops the local Core session without ending Core in the other apps.
  Future<void> dropLocal() async {
    final core = _core;
    if (core == null) return;
    await _forget(core);
  }

  /// Signs out of every Blasto app. False if Core did not confirm.
  Future<bool> signOut() async {
    final core = _core;
    if (core == null) return true;
    await _forget(core);
    return core.signOut();
  }

  Future<void> _end(CoreSession core) async {
    if (!identical(_core, core)) return;
    _coreEnded = true;
    await _forget(core);
  }

  Future<void> _forget(CoreSession core) async {
    core.close();
    _core = null;
    // Queued before listeners run, so no later read can find an old session.
    final cleared = platform.invokeMethod<void>('clearSessions');
    _generation++;
    notifyListeners();
    try {
      await cleared;
    } on Exception {
      // Core refuses the saved tokens after sign-out.
    }
  }

  Future<String> _carPlayToken(CoreSession? core) async {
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
    if (token == core?.accessToken) throw SessionUnavailable();
    return token;
  }
}
