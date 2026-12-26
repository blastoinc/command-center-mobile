import 'package:command_center_mobile/services/blasto_accounts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const first = BlastoAccount(
    id: 'user-1',
    blastoUrl: 'https://command.customer.example',
    email: 'alex@customer.example',
    displayName: 'Alex',
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    idToken: 'id-1',
    expiresAt: '2026-12-26T12:00:00.000Z',
    addedAt: '2026-12-26T11:00:00.000Z',
  );
  const second = BlastoAccount(
    id: 'user-2',
    blastoUrl: 'https://command.customer.example',
    email: 'sam@customer.example',
    displayName: 'Sam',
    accessToken: 'access-2',
    refreshToken: 'refresh-2',
    idToken: 'id-2',
    expiresAt: '2026-12-26T13:00:00.000Z',
    addedAt: '2026-12-26T11:30:00.000Z',
  );

  test('round-trips the shared blasto_accounts_v1 schema', () {
    final encoded = const BlastoAccounts(activeAccountId: 'user-1', accounts: [first, second]).encode();
    final decoded = BlastoAccounts.decode(encoded);
    expect(decoded.activeAccountId, 'user-1');
    expect(decoded.accounts.map((account) => account.id), ['user-1', 'user-2']);
    expect(decoded.active!.email, 'alex@customer.example');
    expect(decoded.json.keys, ['activeAccountId', 'accounts']);
    expect(decoded.accounts.first.json.keys, [
      'id', 'blastoUrl', 'email', 'displayName', 'accessToken', 'refreshToken', 'idToken', 'expiresAt', 'addedAt',
    ]);
  });

  test('merges peer accounts and keeps a remaining active id', () {
    final local = const BlastoAccounts(activeAccountId: 'user-1', accounts: [first]);
    final peer = BlastoAccounts(activeAccountId: 'user-2', accounts: [
      first,
      second,
    ]);
    final merged = local.merge(peer);
    expect(merged.accounts.map((account) => account.id), ['user-1', 'user-2']);
    expect(merged.activeAccountId, 'user-1');
    expect(merged.remove('user-1').activeAccountId, 'user-2');
    expect(merged.activate('user-2').active!.displayName, 'Sam');
  });
}
