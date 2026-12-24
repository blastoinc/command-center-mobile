import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/control.dart';

const currentApp = 'command-center';
const _brands = {
  currentApp: ('Command Center', 'blasto-command-center://'),
  'core': ('Blasto Core', null),
  'vibe': ('Blasto Vibe', 'blasto-vibe://'),
  'pulse': ('Blasto Pulse', 'blasto-pulse://'),
  'bots': ('Blasto Bots', 'blasto-bots://'),
  'admin': ('Blasto Admin', null),
};

Uri? switcherOrigin(Object? value,
    {bool local = const bool.fromEnvironment('BLASTO_LOCAL_MODE')}) {
  if (value is! String ||
      !RegExp(r'^(https?://)([a-zA-Z0-9.-]+|\[[a-fA-F0-9:.]+\])(:[0-9]+)?/?$').hasMatch(value)) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null || uri.port < 1 || uri.port > 65535) {
    return null;
  }
  final host = uri.host;
  if (uri.scheme == 'http' && !(local && (host == 'localhost' || host == '127.0.0.1'))) {
    return null;
  }
  if (host == '0.0.0.0' || host == '::' || host == 'example') {
    return null;
  }
  if (!host.contains(':')) {
    final labels = host.split('.');
    if (host.length > 253 ||
        labels.any((s) => s.isEmpty || s.length > 63 || s.startsWith('-') || s.endsWith('-') ||
            const {'placeholder', 'changeme', 'undefined', 'null', 'invalid', 'your-domain'}.contains(s)) ||
        RegExp(r'(^|\.)example\.(com|org|net)$').hasMatch(host) ||
        (RegExp(r'^\d+$').hasMatch(labels.last) && InternetAddress.tryParse(host) == null)) {
      return null;
    }
  }
  return uri;
}

class SwitcherApp {
  final String id;
  final Uri web;
  final bool ssoHandoff;
  const SwitcherApp._(this.id, this.web, this.ssoHandoff);

  String get name => _brands[id]!.$1;

  Future<bool> open({
    required bool Function() allowed,
    Future<bool> Function(Uri) probe = canLaunchUrl,
    Future<bool> Function(Uri, {required LaunchMode mode}) launch = launchUrl,
  }) async {
    if (id == currentApp || !allowed()) {
      return false;
    }
    final scheme = _brands[id]!.$2;
    if (scheme != null) {
      final target = Uri.parse('${scheme}open');
      try {
        if (await probe(target) && allowed() &&
            await launch(target, mode: LaunchMode.externalApplication)) {
          return true;
        }
      } on Exception {
        // Missing handlers and platform errors use the same browser fallback.
      }
    }
    try {
      return allowed() && await launch(web, mode: LaunchMode.inAppBrowserView);
    } on Exception {
      return false;
    }
  }
}

class SwitcherPayload {
  final int revision;
  final List<SwitcherApp> apps;
  const SwitcherPayload._(this.revision, this.apps);

  static SwitcherPayload? parse(Json response) {
    final data = response['switcher'];
    if (response['api_version'] != '1' || data is! Json ||
        data.length != 3 || data['current_app'] != currentApp) {
      return null;
    }
    final revision = data['revision'];
    final rows = data['entitled_apps'];
    if (revision is! int || revision < 0 || rows is! List || rows.length > 6) {
      return null;
    }
    final seen = <String>{};
    final apps = <SwitcherApp>[];
    for (final row in rows) {
      if (row is! Json || row.length != 6) {
        continue;
      }
      final id = row['id'];
      final brand = _brands[id];
      final web = switcherOrigin(row['web_url']);
      final sso = row['sso_handoff'];
      if (id is! String || brand == null || row['icon_key'] != id ||
          row['name'] != brand.$1 || !row.containsKey('uri_scheme') ||
          row['uri_scheme'] != brand.$2 || web == null || sso is! bool || !seen.add(id)) {
        continue;
      }
      apps.add(SwitcherApp._(id, web, sso));
    }
    return SwitcherPayload._(revision, List.unmodifiable(apps));
  }
}

class WorkerFailure extends HttpException {
  final int status;
  WorkerFailure(this.status) : super('HTTP $status');
}

/// One instance per Worker client. Session changes invalidate pending reads.
class SwitcherController extends ChangeNotifier {
  final Future<Json> Function(String) read;
  SwitcherController(this.read);

  String? _scope;
  DateTime? _lastRead;
  int _sequence = 0;
  SwitcherPayload? _payload;
  bool _suspended = false;
  bool get suspended => _suspended;
  List<SwitcherApp> get apps => _payload?.apps ?? const [];

  void clear({bool suspended = false}) {
    _sequence++;
    _scope = null;
    _lastRead = null;
    _payload = null;
    _suspended = suspended;
    notifyListeners();
  }

  void bind(String scope, {int? revision}) {
    if (_scope != scope) {
      clear(suspended: suspended);
      _scope = scope;
      unawaited(refresh());
    } else if (revision != null && revision > (_payload?.revision ?? -1)) {
      unawaited(refresh());
    }
  }

  Future<void> refresh({bool resumed = false}) async {
    if (_scope == null) {
      return;
    }
    final now = DateTime.now();
    final last = _lastRead;
    if (resumed && last != null && now.difference(last) < const Duration(minutes: 1)) {
      return;
    }
    _lastRead = now;
    final request = ++_sequence;
    try {
      Json response;
      try {
        response = await read('/entitlements');
      } on WorkerFailure catch (e) {
        if (e.status != 404 && e.status != 405) {
          rethrow;
        }
        response = {};
      }
      if (request != _sequence) {
        return;
      }
      if (!response.containsKey('switcher')) {
        response = await read('/app-switcher');
      }
      if (request != _sequence) {
        return;
      }
      final next = SwitcherPayload.parse(response);
      if (next != null && next.revision < (_payload?.revision ?? -1)) {
        return;
      }
      _payload = next;
      if (next != null) {
        _suspended = false;
      }
    } on WorkerFailure catch (e) {
      if (request != _sequence || e.status >= 500) {
        return;
      }
      if (e.status == 402) {
        clear(suspended: true);
        return;
      }
      _payload = null;
    } on IOException {
      return;
    } on TimeoutException {
      return;
    } catch (_) {
      if (request != _sequence) {
        return;
      }
      _payload = null;
    }
    notifyListeners();
  }
}
