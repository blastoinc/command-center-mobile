import 'package:command_center_mobile/models/control.dart';
import 'package:command_center_mobile/services/guards.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final manager = RbacGuard(Principal({
    'tenant_id': 'a',
    'role': 'store_manager',
    'permissions': ['bots:read', 'standards:read'],
    'store_ids': ['4'],
    'team_ids': ['red'],
    'product_scopes': ['pulse'],
  }));
  const resource = <String, dynamic>{'tenant_id': 'a', 'product': 'pulse'};

  test('dual assignments allow bots targeting only one assigned dimension', () {
    for (final targets in [
      {'store_ids': ['4']},
      {'team_ids': ['red']},
      {'store_ids': ['4'], 'team_ids': <String>[]},
      {'store_ids': <String>[], 'team_ids': ['red']},
    ]) {
      expect(manager.allows(Permission.botsRead, {...resource, ...targets}), isTrue);
    }
  });

  test('dual assignments respect nested standard scopes and every target', () {
    bool allows(String type, List<String> ids) =>
        manager.allows(Permission.standards, {
          ...resource,
          'scope': {'type': type, 'ids': ids},
        });

    expect(allows('store', ['4']), isTrue);
    expect(allows('team', ['red']), isTrue);
    expect(allows('store', ['4', '7']), isFalse);
    expect(allows('team', ['blue']), isFalse);
    expect(allows('team', []), isFalse);
  });

  test('a single matching target cannot bypass tenant or product checks', () {
    final row = {...resource, 'store_ids': ['4']};
    expect(manager.allows(Permission.standards, row), isTrue);
    expect(manager.allows(Permission.standards, {...row, 'tenant_id': 'b'}), isFalse);
    expect(manager.allows(Permission.standards, {...row, 'product': 'vibe'}), isFalse);
    expect(manager.allows(Permission.standards, {...row, 'product': null}), isFalse);
  });

  test('only account access permits resources with no targets', () {
    final owner = RbacGuard(Principal({
      'tenant_id': 'a',
      'role': 'owner',
      'permissions': ['bots:read'],
      'account': true,
    }));
    expect(manager.allows(Permission.botsRead, resource), isFalse);
    expect(owner.allows(Permission.botsRead, resource), isTrue);
    expect(owner.allows(Permission.botsRead, {...resource, 'tenant_id': 'b'}), isFalse);
  });
}
