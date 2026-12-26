import 'package:flutter/foundation.dart' show setEquals;

import '../models/control.dart';
import '../models/trust.dart';
import 'control_plane_client.dart';
import 'session_manager.dart';

class TrustClient {
  final ControlPlaneClient _client;
  final WorkspaceSession _session;
  final TrustFeatures features;
  bool _active = true;

  TrustClient._(this._client, this._session, this.features);

  static Future<TrustClient?> discover(ControlPlaneClient client) async {
    final session = await client.sessions.requireSession();
    final features = TrustFeatures.discover(await client.capabilities(session));
    client.sessions.checkCurrent(session.generation);
    return features.available ? TrustClient._(client, session, features) : null;
  }

  bool matches(TrustClient? other) =>
      other != null &&
      _session.sameAs(other._session) &&
      features.spoken == other.features.spoken &&
      setEquals(features.flags, other.features.flags);

  void invalidate() {
    _active = false;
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
}
