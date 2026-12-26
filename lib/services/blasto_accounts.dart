import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/control.dart';
import 'blasto_url.dart';
import 'core_sso.dart';
import 'session_manager.dart';

const blastoAccountsKey = 'blasto_accounts_v1';

/// One signed-in Blasto account shared by the four mobile apps.
class BlastoAccount {
  final String id;
  final String blastoUrl;
  final String email;
  final String displayName;
  final String accessToken;
  final String refreshToken;
  final String idToken;
  final String expiresAt;
  final String addedAt;

  const BlastoAccount({
    required this.id,
    required this.blastoUrl,
    required this.email,
    required this.displayName,
    required this.accessToken,
    required this.refreshToken,
    required this.idToken,
    required this.expiresAt,
    required this.addedAt,
  });

  Json get json => {
    'id': id,
    'blastoUrl': blastoUrl,
    'email': email,
    'displayName': displayName,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'idToken': idToken,
    'expiresAt': expiresAt,
    'addedAt': addedAt,
  };

  static BlastoAccount? read(Object? value) {
    if (value is! Json) return null;
    final id = value['id'], url = value['blastoUrl'], access = value['accessToken'];
    if (id is! String || id.isEmpty || url is! String || url.isEmpty || access is! String || access.isEmpty) {
      return null;
    }
    String text(String key) => value[key] is String ? value[key] as String : '';
    return BlastoAccount(
      id: id,
      blastoUrl: url,
      email: text('email'),
      displayName: text('displayName'),
      accessToken: access,
      refreshToken: text('refreshToken'),
      idToken: text('idToken'),
      expiresAt: text('expiresAt'),
      addedAt: text('addedAt'),
    );
  }

  factory BlastoAccount.fromSession(CoreSession core, String blastoUrl, {String? addedAt}) {
    final claims = idTokenClaims(core.idToken);
    final email = claims['email'] is String ? claims['email'] as String : '';
    final name = claims['name'] is String ? claims['name'] as String : '';
    return BlastoAccount(
      id: core.subject,
      blastoUrl: blastoUrl,
      email: email,
      displayName: name.isNotEmpty ? name : (email.isNotEmpty ? email : core.subject),
      accessToken: core.accessToken,
      refreshToken: core.refreshToken ?? '',
      idToken: core.idToken,
      expiresAt: core.expires.toUtc().toIso8601String(),
      addedAt: addedAt ?? DateTime.now().toUtc().toIso8601String(),
    );
  }

  String get label => displayName.isNotEmpty ? displayName : (email.isNotEmpty ? email : id);
}

/// Shared `blasto_accounts_v1` document.
class BlastoAccounts {
  final String activeAccountId;
  final List<BlastoAccount> accounts;
  const BlastoAccounts({this.activeAccountId = '', this.accounts = const []});

  BlastoAccount? get active {
    for (final account in accounts) {
      if (account.id == activeAccountId) return account;
    }
    return accounts.isEmpty ? null : accounts.first;
  }

  Json get json => {
    'activeAccountId': active?.id ?? activeAccountId,
    'accounts': [for (final account in accounts) account.json],
  };

  String encode() => jsonEncode(json);

  static BlastoAccounts decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const BlastoAccounts();
    try {
      final Object? value = jsonDecode(raw);
      if (value is! Json) return const BlastoAccounts();
      final accounts = <BlastoAccount>[];
      final seen = <String>{};
      for (final row in value['accounts'] is List ? value['accounts'] as List : const []) {
        final account = BlastoAccount.read(row);
        if (account != null && seen.add(account.id)) accounts.add(account);
      }
      final active = value['activeAccountId'] is String ? value['activeAccountId'] as String : '';
      return BlastoAccounts(activeAccountId: active, accounts: accounts);
    } on FormatException {
      return const BlastoAccounts();
    }
  }

  /// Keeps the newest copy of each account and a still-present active id.
  BlastoAccounts merge(BlastoAccounts other) {
    final byId = <String, BlastoAccount>{for (final account in accounts) account.id: account};
    for (final account in other.accounts) {
      final current = byId[account.id];
      if (current == null || _newer(account, current)) byId[account.id] = account;
    }
    final merged = byId.values.toList();
    var active = activeAccountId;
    if (!merged.any((account) => account.id == active)) {
      active = other.activeAccountId;
    }
    if (!merged.any((account) => account.id == active)) {
      active = merged.isEmpty ? '' : merged.first.id;
    }
    return BlastoAccounts(activeAccountId: active, accounts: merged);
  }

  BlastoAccounts upsert(BlastoAccount account, {bool activate = true}) {
    final next = [
      for (final current in accounts)
        if (current.id != account.id) current,
      account,
    ];
    return BlastoAccounts(activeAccountId: activate ? account.id : activeAccountId, accounts: next);
  }

  BlastoAccounts activate(String id) =>
      accounts.any((account) => account.id == id) ? BlastoAccounts(activeAccountId: id, accounts: accounts) : this;

  BlastoAccounts remove(String id) {
    final next = [for (final account in accounts) if (account.id != id) account];
    final active = activeAccountId == id ? (next.isEmpty ? '' : next.first.id) : activeAccountId;
    return BlastoAccounts(activeAccountId: active, accounts: next);
  }
}

bool _newer(BlastoAccount incoming, BlastoAccount current) {
  final incomingExpiry = DateTime.tryParse(incoming.expiresAt);
  final currentExpiry = DateTime.tryParse(current.expiresAt);
  if (incomingExpiry != null && currentExpiry != null && incomingExpiry != currentExpiry) {
    return incomingExpiry.isAfter(currentExpiry);
  }
  final incomingAdded = DateTime.tryParse(incoming.addedAt);
  final currentAdded = DateTime.tryParse(current.addedAt);
  if (incomingAdded != null && currentAdded != null) return incomingAdded.isAfter(currentAdded);
  return incoming.expiresAt.compareTo(current.expiresAt) > 0;
}

Json idTokenClaims(String token) {
  final parts = token.split('.');
  if (parts.length != 3) return {};
  try {
    final Object? value = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    return value is Json ? value : {};
  } on Exception {
    return {};
  }
}

/// Reads and writes the shared account store on this device.
class BlastoAccountStore {
  BlastoAccounts data = const BlastoAccounts();

  BlastoAccount? get active => data.active;
  List<BlastoAccount> get accounts => data.accounts;

  Future<void> load() async {
    data = BlastoAccounts.decode(await _read('sharedAccounts'));
  }

  Future<void> sync() async {
    final raw = await _read('syncSharedAccounts') ?? await _read('sharedAccounts');
    data = BlastoAccounts.decode(raw);
  }

  Future<void> save(BlastoAccounts next) async {
    data = next;
    try {
      await platform.invokeMethod<void>('saveSharedAccounts', next.encode());
    } on MissingPluginException {
      // Tests keep the in-memory value.
    } on PlatformException {
      // The next sync reads whatever landed.
    }
  }

  Future<void> remember(CoreSession core, String blastoUrl) async {
    if (core.subject.isEmpty) return;
    await _loadLatest();
    final existing = data.accounts.where((account) => account.id == core.subject).firstOrNull;
    await save(data.upsert(BlastoAccount.fromSession(core, blastoUrl, addedAt: existing?.addedAt)));
  }

  Future<void> rememberAccount(BlastoAccount account) async {
    if (account.id.isEmpty || account.accessToken.isEmpty) return;
    await _loadLatest();
    await save(data.upsert(account));
  }

  Future<void> updateTokens(CoreSession core) async {
    await _loadLatest();
    final current = data.accounts.where((account) => account.id == core.subject).firstOrNull;
    if (current == null) return;
    await save(data.upsert(BlastoAccount.fromSession(core, current.blastoUrl, addedAt: current.addedAt),
        activate: data.activeAccountId == current.id));
  }

  Future<void> _loadLatest() async {
    final raw = await _read('syncSharedAccounts') ?? await _read('sharedAccounts');
    if (raw == null || raw.trim().isEmpty) return;
    data = BlastoAccounts.decode(raw);
  }

  Future<CoreSession?> restoreActive(ControlPlaneOrigin origin) async {
    final account = active;
    if (account == null) return null;
    try {
      final resolved = await resolveBlastoUrl(account.blastoUrl);
      origin.use(resolved.commandCenter);
      return CoreSession.restore(
        server: resolved.commandCenter.origin,
        provider: await CoreProvider.find(resolved.commandCenter),
        accessToken: account.accessToken,
        idToken: account.idToken,
        subject: account.id,
        refreshToken: account.refreshToken.isEmpty ? null : account.refreshToken,
        expires: DateTime.tryParse(account.expiresAt) ?? DateTime.now().toUtc(),
      );
    } on Exception {
      return null;
    }
  }

  Future<String?> _read(String method) async {
    try {
      return await platform.invokeMethod<String>(method);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// Lets restore point the Worker client at the account's Command Center.
abstract class ControlPlaneOrigin {
  void use(Uri origin);
}
