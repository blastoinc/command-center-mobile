import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/control.dart';
import 'core_sso.dart';
import 'session_manager.dart';

/// Optional build-time Command Center origin. Empty unless the define is set.
const configuredCommandCenterUrl = String.fromEnvironment('COMMAND_CENTER_URL');

class InvalidBlastoUrl implements Exception {
  const InvalidBlastoUrl();
}

/// Adds HTTPS when the scheme is omitted and drops trailing slashes.
Uri normalizeBlastoUrl(String raw) {
  var value = raw.trim();
  if (value.isEmpty) throw const InvalidBlastoUrl();
  value = value.replaceFirst(RegExp(r'/+$'), '');
  if (!value.contains('://')) value = 'https://$value';
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.port < 1 ||
      uri.port > 65535) {
    throw const InvalidBlastoUrl();
  }
  return Uri(scheme: 'https', host: uri.host, port: uri.hasPort ? uri.port : null);
}

/// Host text for the Blasto URL field.
String displayBlastoUrl(Object value) {
  final uri = value is Uri ? value : normalizeBlastoUrl('$value');
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}

String? _installDomain(String host) {
  final labels = host.split('.');
  if (labels.length >= 3 && labels.first == 'blasto') {
    return labels.sublist(1).join('.');
  }
  // Saved addresses may still name the former Blasto Admin.
  const apps = {
    'command', 'core', 'bots', 'vibe', 'pulse', 'admin',
    'blasto-command', 'blasto-core', 'blasto-bots', 'blasto-vibe', 'blasto-pulse', 'blasto-admin',
  };
  if (labels.length >= 2 && apps.contains(labels.first)) {
    return labels.sublist(1).join('.');
  }
  if (labels.length == 2) return host;
  return null;
}

String _sibling(String host, String app) {
  final labels = host.split('.');
  final prefix = labels.isNotEmpty && labels.first.startsWith('blasto-') ? 'blasto-' : '';
  final domain = _installDomain(host);
  if (domain == null) return host;
  return '$prefix$app.$domain';
}

/// Candidate Command Center origins for an entered Blasto URL.
List<Uri> commandCenterCandidates(Uri entered) {
  final seen = <String>{};
  final origins = <Uri>[];
  void add(Uri uri) {
    final key = uri.origin;
    if (seen.add(key)) origins.add(uri);
  }

  add(entered);
  final host = entered.host.toLowerCase();
  final domain = _installDomain(host);
  if (domain != null) {
    add(entered.replace(host: _sibling(host, 'command')));
    add(entered.replace(host: 'command.$domain'));
    add(entered.replace(host: 'blasto-command.$domain'));
  }
  return origins;
}

Uri? coreCandidate(Uri commandCenter) {
  final host = commandCenter.host.toLowerCase();
  final domain = _installDomain(host);
  if (domain == null) return null;
  return commandCenter.replace(host: _sibling(host, 'core'));
}

Future<_Probe> _probe(Uri url) async {
  if (url.scheme != 'https') throw const InvalidBlastoUrl();
  final http = HttpClient();
  try {
    return await (() async {
      final request = await http.openUrl('GET', url);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close();
      final body = await const Utf8Decoder(allowMalformed: true).bind(response).join();
      Json json = {};
      try {
        final Object? value = jsonDecode(body);
        if (value is Json) json = value;
      } on FormatException {
        json = {};
      }
      return _Probe(response.statusCode, json);
    })().timeout(const Duration(seconds: 12));
  } finally {
    http.close(force: true);
  }
}

class _Probe {
  final int status;
  final Json json;
  const _Probe(this.status, this.json);
}

Future<bool> looksLikeCommandCenter(Uri origin) async {
  try {
    final health = await _probe(origin.resolve('/api/health'));
    if (health.status == 200) return true;
    for (final path in coreStatusPaths) {
      final response = await _probe(origin.resolve(path));
      if (response.status == 200 && response.json['sso_enabled'] is bool) return true;
    }
    final home = await _probe(origin.resolve('/api/home'));
    if (home.status == 200 || home.status == 401 || home.status == 403) return true;
  } on Exception {
    return false;
  }
  return false;
}

Future<bool> looksLikeCore(Uri origin) async {
  try {
    await CoreProvider.discover(origin.origin);
    return true;
  } on Exception {
    return false;
  }
}

class ResolvedBlasto {
  final Uri commandCenter;
  final Uri core;
  const ResolvedBlasto(this.commandCenter, this.core);
}

/// Finds the Command Center origin and Blasto Core issuer for one Blasto URL.
Future<ResolvedBlasto> resolveBlastoUrl(String raw) async {
  final entered = normalizeBlastoUrl(raw);
  for (final candidate in commandCenterCandidates(entered)) {
    if (await looksLikeCommandCenter(candidate)) {
      try {
        final provider = await CoreProvider.find(candidate);
        return ResolvedBlasto(candidate, Uri.parse(provider.issuer));
      } on Exception {
        final derived = coreCandidate(candidate);
        if (derived != null && await looksLikeCore(derived)) {
          return ResolvedBlasto(candidate, derived);
        }
        return ResolvedBlasto(candidate, derived ?? candidate);
      }
    }
  }
  if (await looksLikeCore(entered)) {
    final command = entered.replace(host: _sibling(entered.host.toLowerCase(), 'command'));
    if (command.host != entered.host && await looksLikeCommandCenter(command)) {
      return ResolvedBlasto(command, entered);
    }
  }
  throw const SocketException('unreachable');
}

/// Remembers the Blasto URL on this device.
class BlastoUrlStore {
  String saved = '';

  Future<void> load() async {
    try {
      saved = await platform.invokeMethod<String>('blastoUrl') ?? '';
    } on MissingPluginException {
      saved = '';
    } on PlatformException {
      saved = '';
    }
  }

  Future<void> save(String value) async {
    saved = value;
    try {
      await platform.invokeMethod<void>('saveBlastoUrl', value);
    } on MissingPluginException {
      // Tests keep the in-memory value.
    } on PlatformException {
      // The next launch asks again if the write did not land.
    }
  }

  /// Saved URL, otherwise an explicit build-time origin, otherwise the current client.
  String prefill({Uri? current}) {
    for (final value in [saved, configuredCommandCenterUrl, if (current != null && current.host.isNotEmpty) current.origin]) {
      if (value.trim().isEmpty) continue;
      try {
        return displayBlastoUrl(value);
      } on InvalidBlastoUrl {
        continue;
      }
    }
    return '';
  }
}
