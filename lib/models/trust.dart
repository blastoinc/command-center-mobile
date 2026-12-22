// Core v1 records retain the wire field names.
// ignore_for_file: non_constant_identifier_names

import 'control.dart';

typedef Wire = Map<String, dynamic>;
typedef Metrics = ({num? spend_usd, int? tokens, int? tool_calls, int? outbound_actions});
typedef Context = ({String? bot_id, String? task_id, String? store_id, String? org_id, String? surface});
typedef Approval = ({Context context, String id, String user, String action, String risk_tier, String status,
  DateTime created_at, Wire preview, String? actor, String? decision_surface, DateTime? decided_at,
  String? reason, bool? spoken_confirmation, bool? direct_consent});
typedef Headroom = ({String scope, String? bot_id, String period, String date, String metric,
  num used, num? limit, num? remaining, int? threshold});
typedef Decision = ({String action, String risk_tier, String decision, String? code, Approval? approval,
  List<Headroom> headroom, Wire preview, List<String> side_effects, String? audit_id});
typedef Policy = ({String id, String revision, String scope, String? bot_id, Metrics daily, Metrics monthly});
typedef Usage = ({List<Headroom> headroom, List<Headroom> alerts, bool frozen});
typedef Audit = ({Context context, String id, DateTime at, String actor, String tenant, String action,
  String risk_tier, String decision, Object? inputs, Object? outputs, Wire? undo});
typedef Lease = ({Context context, String id, String user, List<String> scopes, DateTime expires_at, bool revoked});
typedef Stop = ({String id, String scope, String scope_id, String? actor, DateTime? at, String? reason});
typedef Rule = ({String id, String bot_id, String service, String signal, int threshold, int window_seconds, bool open});
typedef BreakerAlert = ({String id, DateTime at, String rule_id, String bot_id, String service, String signal, String source});

class TrustFeatures {
  final Set<String> flags;
  final bool spokenMessages;
  const TrustFeatures._(this.flags, this.spokenMessages);

  factory TrustFeatures.discover(Wire response) {
    final caps = response['capabilities'];
    final block = caps is Map ? caps['trust_guardrails'] : response['trust_guardrails'];
    if (block is! Map || block['api_version'] != 'v1' || block['base'] != '/api/trust') {
      return const TrustFeatures._({}, false);
    }
    const supported = {
      'risk_tiers', 'approvals', 'hard_caps', 'audit', 'undo', 'scoped_leases',
      'secret_redaction', 'kill_switch', 'dry_run', 'circuit_breakers',
    };
    final spoken = block['spoken_carplay'];
    return TrustFeatures._({
      for (final key in supported) if (block[key] == true) key,
    }, !block.containsKey('spoken_carplay') || (spoken is List && spoken.contains('message.send')));
  }

  bool has(String flag) => flags.contains(flag);
  bool get approvals => has('approvals') && has('risk_tiers');
  bool get spoken => approvals && spokenMessages;
  bool get available => approvals || flags.difference({'risk_tiers', 'undo', 'approvals'}).isNotEmpty;
}

class TrustFailure implements Exception {
  final String code;
  const TrustFailure(this.code);
}

Context readContext(Wire j) => (
  bot_id: j['bot_id'], task_id: j['task_id'], store_id: j['store_id'],
  org_id: j['org_id'], surface: j['surface'],
);

// A redacted JSON value can also be a scalar, array or null.
Wire _preview(Object? value) => value is Wire ? value : {'value': value};

Approval readApproval(Wire j) => (
  context: readContext(j), id: j['id'], user: j['user'], action: j['action'],
  risk_tier: j['risk_tier'], status: j['status'], created_at: DateTime.parse(j['created_at']),
  preview: _preview(j['preview']), actor: j['actor'], decision_surface: j['decision_surface'],
  decided_at: DateTime.tryParse(j['decided_at'] ?? ''), reason: j['reason'],
  spoken_confirmation: j['spoken_confirmation'], direct_consent: j['direct_consent'],
);

Headroom readHeadroom(Wire j) => (
  scope: j['scope'], bot_id: j['bot_id'], period: j['period'], date: j['date'],
  metric: j['metric'], used: j['used'], limit: j['limit'], remaining: j['remaining'],
  threshold: j['threshold'],
);

Decision readDecision(Wire j) => (
  action: j['action'], risk_tier: j['risk_tier'], decision: j['decision'], code: j['code'],
  approval: j['approval'] == null ? null : readApproval(j['approval']),
  headroom: rows(j['headroom']).map(readHeadroom).toList(), preview: _preview(j['preview']),
  side_effects: strings(j['side_effects']), audit_id: j['audit_id'],
);

const metricKeys = ['spend_usd', 'tokens', 'tool_calls', 'outbound_actions'];

Metrics readMetrics(Wire j) => (
  spend_usd: j['spend_usd'], tokens: j['tokens'], tool_calls: j['tool_calls'],
  outbound_actions: j['outbound_actions'],
);

Wire metricValues(Metrics m) => {
  if (m.spend_usd != null) 'spend_usd': m.spend_usd,
  if (m.tokens != null) 'tokens': m.tokens,
  if (m.tool_calls != null) 'tool_calls': m.tool_calls,
  if (m.outbound_actions != null) 'outbound_actions': m.outbound_actions,
};

num parseLimit(String metric, String input) {
  if (metric == 'spend_usd' && RegExp(r'^\d+([.,]\d{1,6})?$').hasMatch(input)) {
    final value = num.parse(input.replaceAll(',', '.'));
    if (value.isFinite) return value;
  } else if (metricKeys.contains(metric) && RegExp(r'^\d+$').hasMatch(input)) {
    final value = int.tryParse(input);
    if (value != null && value <= 9007199254740991) return value;
  }
  throw const TrustFailure('invalid_request');
}

Policy readPolicy(Wire j) => (
  id: j['id'], revision: j['revision'], scope: j['scope'], bot_id: j['bot_id'],
  daily: readMetrics(j['daily']), monthly: readMetrics(j['monthly']),
);

Usage readUsage(Wire j) => (
  headroom: rows(j['headroom']).map(readHeadroom).toList(),
  alerts: rows(j['alerts']).map(readHeadroom).toList(), frozen: j['frozen'],
);

Audit readAudit(Wire j) => (
  context: readContext(j), id: j['id'], at: DateTime.parse(j['at']), actor: j['actor'],
  tenant: j['tenant'], action: j['action'], risk_tier: j['risk_tier'],
  decision: j['decision'], inputs: j['inputs'], outputs: j['outputs'], undo: j['undo'],
);

bool canUndo(Audit entry) => entry.risk_tier == 'write_reversible' && entry.undo?.isNotEmpty == true;

Lease readLease(Wire j) => (
  context: readContext(j), id: j['id'], user: j['user'], scopes: strings(j['scopes']),
  expires_at: DateTime.fromMillisecondsSinceEpoch(((j['expires_at'] as num) * 1000).round(), isUtc: true),
  revoked: j['revoked'],
);

Stop readStop(Wire j) => (
  id: j['id'], scope: j['scope'], scope_id: j['scope_id'], actor: j['actor'],
  at: DateTime.tryParse(j['at'] ?? ''), reason: j['reason'],
);

Rule readRule(Wire j) => (
  id: j['id'], bot_id: j['bot_id'], service: j['service'], signal: j['signal'],
  threshold: j['threshold'], window_seconds: j['window_seconds'], open: j['open'],
);

BreakerAlert readAlert(Wire j) => (
  id: j['id'], at: DateTime.parse(j['at']), rule_id: j['rule_id'], bot_id: j['bot_id'],
  service: j['service'], signal: j['signal'], source: j['source'],
);
