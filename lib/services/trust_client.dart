import 'dart:convert';

import 'package:flutter/foundation.dart' show setEquals;

import '../models/control.dart';
import '../models/trust.dart';
import 'control_plane_client.dart';
import 'session_manager.dart';

class LeaseGrant {
  final Lease lease;
  final String _token;
  final Context _task;
  LeaseGrant._(this.lease, this._token, this._task);
}

class TrustClient {
  final ControlPlaneClient _client;
  final WorkspaceSession _session;
  final TrustFeatures features;
  bool _active = true;
  final _grants = <String, LeaseGrant>{};
  Iterable<LeaseGrant> get grants => _grants.values;
  void clearGrants() => _grants.clear();

  TrustClient._(this._client, this._session, this.features);

  static Future<TrustClient?> discover(ControlPlaneClient client) async {
    final session = await client.sessions.requireSession();
    final features = TrustFeatures.discover(await client.capabilities(session));
    client.sessions.checkCurrent(session.generation);
    return features.available ? TrustClient._(client, session, features) : null;
  }

  bool matches(TrustClient? other) =>
      other != null &&
      _session.generation == other._session.generation &&
      _session.token == other._session.token &&
      features.spoken == other.features.spoken &&
      setEquals(features.flags, other.features.flags);

  void invalidate() {
    _active = false;
    clearGrants();
  }

  bool get active => _active && _session.generation == _client.sessions.generation;
  String get surface => _session.surface;

  void _check(String flag, {bool car = false}) {
    if (!active) throw SessionUnavailable();
    if (surface != 'mobile' && !car) throw const TrustFailure('carplay_forbidden');
    if (!features.has(flag)) throw const TrustFailure('forbidden');
  }

  Future<Wire> _send(String path, {Wire? body, String? method}) async {
    final request = _client.trustRequest(_session, method ?? (body == null ? 'GET' : 'POST'), path, body: body);
    final result = await (body == null ? request.timeout(const Duration(seconds: 15)) : request);
    if (!active) throw SessionUnavailable();
    return result as Wire;
  }

  String _id(String id) {
    if (id.isEmpty || id == '.' || id == '..') throw const TrustFailure('invalid_request');
    return Uri.encodeComponent(id);
  }

  Future<List<Approval>> approvals() async {
    _check('approvals', car: true);
    _check('risk_tiers', car: true);
    final result = await _send('/approvals?status=pending');
    return rows(result['approvals']).map(readApproval).where((a) => a.status == 'pending').toList();
  }

  Future<void> decide(Approval approval, {required bool approve}) async {
    _check('approvals');
    _check('risk_tiers');
    if (approval.status != 'pending') throw const TrustFailure('approval_invalid');
    await _send('/approvals/${_id(approval.id)}/${approve ? 'approve' : 'deny'}', body: {'surface': surface});
  }

  // Only a fresh Core queue entry can prompt a spoken decision. Worker turns
  // and model output cannot supply the action, approval ID or confirmation.
  Future<bool?> reviewMessage(Future<bool> Function(Approval) confirm) async {
    _check('approvals', car: true);
    if (surface != 'carplay' || !features.spoken) throw const TrustFailure('carplay_forbidden');
    final approval =
        (await approvals()).where((a) => a.action == 'message.send' && a.risk_tier == 'high_risk').firstOrNull;
    if (approval == null) return null;
    if (!await confirm(approval)) return false;
    _check('approvals', car: true);
    await _send('/approvals/${_id(approval.id)}/approve', body: {'surface': surface, 'spoken_confirmation': true});
    return true;
  }

  Future<List<Policy>> policies() async {
    _check('hard_caps');
    return rows((await _send('/caps'))['policies']).map(readPolicy).toList();
  }

  Future<void> setCaps(String scope, String bot, Metrics daily, Metrics monthly) async {
    _check('hard_caps');
    if (!['user', 'bot', 'tenant'].contains(scope) || (scope == 'bot' && bot.isEmpty)) {
      throw const TrustFailure('invalid_request');
    }
    await _send('/caps', method: 'PUT', body: {
      'scope': scope,
      if (scope == 'bot') 'bot_id': bot,
      'daily': metricValues(daily),
      'monthly': metricValues(monthly),
    });
  }

  Future<Usage> usage(String bot) async {
    _check('hard_caps');
    final query = bot.isEmpty ? '' : '?bot_id=${Uri.encodeQueryComponent(bot)}';
    return readUsage(await _send('/usage$query'));
  }

  String _auditPath(Map<String, String> filters, [String? format]) {
    _check('audit');
    final query = Uri(queryParameters: {
      for (final key in ['q', 'actor', 'bot', 'tenant', 'action', 'risk_tier', 'surface', 'from', 'to', 'limit'])
        if (filters[key]?.isNotEmpty == true) key: filters[key]!,
      if (format != null) 'format': format,
    }).query;
    final path = format == null ? '/audit' : '/audit/export';
    return query.isEmpty ? path : '$path?$query';
  }

  Future<List<Audit>> audit(Map<String, String> filters) async =>
      rows((await _send(_auditPath(filters)))['entries']).map(readAudit).toList();

  Future<String> export(Map<String, String> filters, {required bool csv}) async {
    final path = _auditPath(filters, csv ? 'csv' : 'json');
    if (!csv) return jsonEncode((await _send(path))['entries']);
    final data = await _client.trustRequest(_session, 'GET', path, csv: true);
    if (!active) throw SessionUnavailable();
    return data as String;
  }

  Future<void> undo(Audit entry) async {
    _check('audit');
    _check('undo');
    if (!canUndo(entry)) throw const TrustFailure('undo_unavailable');
    await _send('/audit/${_id(entry.id)}/undo', body: {'surface': surface});
  }

  Future<Object?> redact(Object? value) async {
    _check('secret_redaction');
    return (await _send('/redact', body: {'value': value}))['value'];
  }

  Wire _task(Context context, List<String> scopes) {
    _check('scoped_leases');
    if (context.bot_id?.isNotEmpty != true ||
        context.task_id?.isNotEmpty != true ||
        scopes.isEmpty ||
        scopes.any((s) => !RegExp(r'^[a-z_]+:[a-z_]+$').hasMatch(s))) {
      throw const TrustFailure('invalid_request');
    }
    return {
      'bot_id': context.bot_id,
      'task_id': context.task_id,
      'surface': surface,
      if (context.store_id != null) 'store_id': context.store_id,
      if (context.org_id != null) 'org_id': context.org_id,
      'scopes': scopes,
    };
  }

  Future<LeaseGrant> issue(Context context, List<String> scopes, int ttl) async {
    if (ttl < 1 || ttl > 900) throw const TrustFailure('invalid_request');
    final result = await _send('/leases', body: {..._task(context, scopes), 'ttl_seconds': ttl});
    final grant = LeaseGrant._(readLease(result['lease']), result['lease_token'], context);
    _grants[grant.lease.id] = grant;
    return grant;
  }

  Future<void> verify(LeaseGrant grant, List<String> scopes) async {
    if (_grants[grant.lease.id] != grant || !scopes.every(grant.lease.scopes.contains)) {
      throw const TrustFailure('invalid_lease');
    }
    final result = await _send('/leases/verify', body: {
      ..._task(grant._task, scopes),
      'lease_token': grant._token,
    });
    if (result['valid'] != true) throw const TrustFailure('invalid_lease');
  }

  Future<void> revoke(String id) async {
    _check('scoped_leases');
    await _send('/leases/${_id(id)}/revoke', body: {'surface': surface});
    _grants.remove(id);
  }

  Future<List<Stop>> stops() async {
    _check('kill_switch');
    return rows((await _send('/kill-switch'))['stops']).map(readStop).toList();
  }

  Future<void> pause(String scope, String id) async {
    _check('kill_switch', car: true);
    if (!['bot', 'store', 'org', 'user'].contains(scope)) throw const TrustFailure('invalid_request');
    await _send('/kill-switch/pause', body: _stop(scope, id));
  }

  Wire _stop(String scope, String id) {
    final targeted = ['bot', 'store', 'org'].contains(scope);
    if (targeted && id.trim().isEmpty) throw const TrustFailure('invalid_request');
    return {'scope': scope, if (targeted) 'scope_id': id, 'surface': surface};
  }

  String _reason(String reason) {
    if (reason.trim().isEmpty || reason.length > 1000) throw const TrustFailure('invalid_request');
    return reason.trim();
  }

  Future<void> resume(Stop stop, String reason) async {
    _check('kill_switch');
    await _send('/kill-switch/resume', body: {
      ..._stop(stop.scope, stop.scope_id),
      'reason': _reason(reason),
    });
  }

  Future<Decision> simulate(String action, Wire payload, {String? bot}) async {
    _check('dry_run');
    return readDecision(await _send('/dry-run', body: {
      'action': action,
      'payload': payload,
      'surface': surface,
      if (bot != null && bot.isNotEmpty) 'bot_id': bot,
    }));
  }

  Future<({List<Rule> rules, List<BreakerAlert> alerts})> breakers() async {
    _check('circuit_breakers');
    final result = await _send('/breakers');
    final alerts = rows(result['alerts']).map(readAlert);
    return (
      rules: rows(result['rules']).map(readRule).toList(),
      alerts: {for (final alert in alerts) alert.id: alert}.values.toList(),
    );
  }

  Future<void> reset(Rule rule, String reason) async {
    _check('circuit_breakers');
    await _send('/breakers/${_id(rule.id)}/reset', body: {'reason': _reason(reason), 'surface': surface});
  }
}
