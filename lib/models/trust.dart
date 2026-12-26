// Core v1 records retain the wire field names.
// ignore_for_file: non_constant_identifier_names

typedef Wire = Map<String, dynamic>;
typedef Context = ({String? bot_id, String? task_id, String? store_id, String? org_id, String? surface});
typedef Approval = ({Context context, String id, String user, String action, String risk_tier, String status,
  DateTime created_at, Wire preview, String? actor, String? decision_surface, DateTime? decided_at,
  String? reason, bool? spoken_confirmation, bool? direct_consent});
typedef Stop = ({String id, String scope, String scope_id, String? actor, DateTime? at, String? reason});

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
    const supported = {'risk_tiers', 'approvals', 'kill_switch'};
    final spoken = block['spoken_carplay'];
    return TrustFeatures._({
      for (final key in supported) if (block[key] == true) key,
    }, !block.containsKey('spoken_carplay') || (spoken is List && spoken.contains('message.send')));
  }

  bool has(String flag) => flags.contains(flag);
  bool get approvals => has('approvals') && has('risk_tiers');
  bool get spoken => approvals && spokenMessages;
  bool get available => approvals || has('kill_switch');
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

Stop readStop(Wire j) => (
  id: j['id'], scope: j['scope'], scope_id: j['scope_id'], actor: j['actor'],
  at: DateTime.tryParse(j['at'] ?? ''), reason: j['reason'],
);

String previewText(Object? value) {
  if (value == null) return '';
  if (value is Map) {
    return [
      for (final entry in value.entries)
        if (previewText(entry.value).isNotEmpty) '${entry.key}: ${previewText(entry.value)}',
    ].join('\n');
  }
  if (value is List) return value.map(previewText).where((part) => part.isNotEmpty).join(', ');
  return '$value';
}
