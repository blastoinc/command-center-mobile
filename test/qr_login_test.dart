import 'package:command_center_mobile/services/qr_login.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses the canonical v=1 link and approve URIs', () {
    final link = parseQrLogin(
        'blasto://qr-login?v=1&core=${Uri.encodeComponent('https://core.customer.example')}&mode=link&code=abc');
    expect(link.mode, 'link');
    expect(link.code, 'abc');
    expect(link.core.origin, 'https://core.customer.example');
    expect(link.host, 'core.customer.example');

    final approve = parseQrLogin(
        'blasto://qr-login?v=1&core=${Uri.encodeComponent('blasto.customer.example')}&mode=approve&challenge=chal-1');
    expect(approve.mode, 'approve');
    expect(approve.challenge, 'chal-1');
    expect(approve.core.origin, 'https://blasto.customer.example');
  });

  test('rejects other schemes, versions and missing fields', () {
    expect(() => parseQrLogin('https://core.customer.example'), throwsA(isA<InvalidQrLogin>()));
    expect(() => parseQrLogin('blasto://qr-login?v=2&core=https://core.customer.example&mode=link&code=abc'),
        throwsA(isA<InvalidQrLogin>()));
    expect(() => parseQrLogin('blasto://qr-login?v=1&core=https://core.customer.example&mode=link'),
        throwsA(isA<InvalidQrLogin>()));
    expect(() => parseQrLogin('blasto://qr-login?v=1&core=http://core.customer.example&mode=link&code=abc'),
        throwsA(isA<InvalidQrLogin>()));
  });
}
