typedef Json = Map<String, dynamic>;

List<String> strings(dynamic data) => List<String>.from(data ?? const []);
List<Json> rows(dynamic data) => List<Json>.from(data ?? const []);

class AstraGatewayConfig {
  static const model = 'astra-6.3-ultra';
  AstraGatewayConfig(String id) {
    if (id != model) throw StateError('Astra 6.3 Ultra required');
  }
}

class Entitlements {
  final List<String> standards;
  final bool bots;
  final bool chief;
  Entitlements(Json data)
      : standards = strings(data['standards']),
        bots = data['bots'] == true,
        chief = data['chief'] == true;
}

enum Permission {
  botsRead('bots:read'),
  approve('bots:approve'),
  direct('bots:direct'),
  pause('bots:pause'),
  read('attention:read'),
  act('attention:act'),
  standards('standards:read'),
  author('standards:author'),
  publish('standards:publish'),
  rollback('standards:rollback'),
  remediate('standards:remediate'),
  exception('standards:exception'),
  tier0('chief_of_staff:tier0'),
  tier1('chief_of_staff:tier1'),
  tier2('chief_of_staff:tier2'),
  audit('audit:read'),
  manage('rbac:manage'),
  entitlements('entitlements:read');

  const Permission(this.key);
  final String key;
}

class Principal {
  final String tenant, role;
  final List<String> stores, teams, permissions;
  final List<String>? products;
  final bool account;
  Principal(Json j)
      : tenant = j['tenant_id'],
        role = j['role'],
        stores = strings(j['store_ids']),
        teams = strings(j['team_ids']),
        products = j['product_scopes'] == null ? null : strings(j['product_scopes']),
        permissions = strings(j['permissions']),
        account = j['account'] == true;
}

enum SafetyTier { read, operational, highImpact }
enum BotStatus { active, idle, blocked, needsApproval, error, paused }
enum Drift { compliant, softDrift, hardDrift, stale }

class AttentionItem {
  final String id, title, severity, reason;
  final Json data;
  AttentionItem(this.data)
      : id = data['id'],
        title = data['title'],
        severity = data['severity'],
        reason = data['reason'];
}

class Condition {
  final Json node;
  const Condition(this.node);

  bool matches(Json data) {
    if (node.containsKey('not')) return !Condition(node['not']).matches(data);
    bool test(Json item) => Condition(item).matches(data);
    if (node.containsKey('all')) return rows(node['all']).every(test);
    if (node.containsKey('any')) return rows(node['any']).any(test);
    dynamic x = data;
    final dynamic v = node['value'];
    final String op = node['op'];
    for (final part in (node['field'] as String).split('.')) {
      if (x is! Map || !x.containsKey(part)) return op == 'exists' && v == false;
      x = x[part];
    }
    return switch (op) {
      'eq' => x == v,
      'neq' => x != v,
      'gt' => x is num && x > v,
      'gte' => x is num && x >= v,
      'lt' => x is num && x < v,
      'lte' => x is num && x <= v,
      'in' => (v as List).contains(x),
      'not_in' => !(v as List).contains(x),
      'contains' => x is List ? x.contains(v) : x is String && v is String && x.contains(v),
      'range' => x is num && x >= v[0] && x <= v[1],
      'regex' => x is String && x.length <= 1024 && RegExp(v, unicode: true).hasMatch(x),
      'exists' => v != false,
      _ => false,
    };
  }
}

class StandardRule {
  final Json version;
  const StandardRule(this.version);
  Drift evaluate(Json? snapshot) {
    if (snapshot == null) return Drift.stale;
    if (Condition(version['rules_payload']).matches(snapshot)) return Drift.compliant;
    return version['enforcement_mode'] == 'enforce' ? Drift.hardDrift : Drift.softDrift;
  }
}
