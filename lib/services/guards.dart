import '../models/control.dart';

class AstraEnforcementGuard {
  void verify(Json capabilities) {
    AstraGatewayConfig(capabilities['model_id'] ?? '');
  }
}

class RbacGuard {
  final Principal principal;
  const RbacGuard(this.principal);
  bool allows(Permission permission, [Json? resource]) {
    final p = principal;
    if (!p.permissions.contains(permission.key)) return false;
    if (resource == null) return true;
    if (p.tenant != resource['tenant_id']) return false;
    final products = resource['product'] == null
        ? strings(resource['product_scope']) : <String>[resource['product']];
    if (p.products != null && (products.isEmpty || !products.every(p.products!.contains))) {
      return false;
    }
    final scope = resource['scope'];
    final stores = strings(scope?['type'] == 'store' ? scope['ids'] : resource['store_ids']);
    final teams = strings(scope?['type'] == 'team' ? scope['ids'] : resource['team_ids']);
    bool matches(List<String> ids, List<String> targets) =>
        targets.isEmpty || (ids.isEmpty ? p.account : targets.every(ids.contains));
    return (p.account || stores.isNotEmpty || teams.isNotEmpty) &&
        matches(p.stores, stores) && matches(p.teams, teams);
  }
}
