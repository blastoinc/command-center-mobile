import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command_center_mobile/services/blasto_url.dart';
import 'package:flutter_test/flutter_test.dart';

class _Headers extends Fake implements HttpHeaders {
  final _values = <String, String>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => _values[name.toLowerCase()];
}

final class _Response extends StreamView<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  @override
  final headers = _Headers();
  _Response(this.statusCode, String body, [String? location]) : super(Stream.value(utf8.encode(body))) {
    if (location != null) headers.set('location', location);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Request extends Fake implements HttpClientRequest {
  final _Install install;
  final Uri url;
  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  _Request(this.install, this.url);

  @override
  Future<HttpClientResponse> close() async => install.answer(url);
}

class _Client extends Fake implements HttpClient {
  final _Install install;
  _Client(this.install);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _Request(install, url);
  @override
  void close({bool force = false}) {}
}

class _Install extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);

  _Response json(Object body, [int status = 200]) => _Response(status, jsonEncode(body));

  _Response answer(Uri url) {
    final address = '${url.origin}${url.path}';
    return switch (address) {
      'https://command.customer.example/api/health' => json({'ok': true}),
      'https://command.customer.example/api/auth/session' =>
        json({'sso_enabled': true, 'sso_login_url': '/api/auth/sso/login'}),
      'https://command.customer.example/api/auth/sso/login' =>
        _Response(302, '', 'https://core.customer.example/authorize?client_id=command-center'),
      'https://core.customer.example/.well-known/openid-configuration' => json({
          'issuer': 'https://core.customer.example',
          'authorization_endpoint': 'https://core.customer.example/authorize',
          'token_endpoint': 'https://core.customer.example/token',
          'userinfo_endpoint': 'https://core.customer.example/userinfo',
          'jwks_uri': 'https://core.customer.example/.well-known/jwks.json',
          'end_session_endpoint': 'https://core.customer.example/logout',
          'code_challenge_methods_supported': ['S256'],
        }),
      'https://blasto-command.other.example/api/health' => json({'ok': true}),
      'https://blasto-command.other.example/api/home' => json({}, 401),
      _ => json({}, 404),
    };
  }
}

void main() {
  test('adds HTTPS, strips trailing slashes and rejects unsafe values', () {
    expect(normalizeBlastoUrl('blasto.yourdomain.com'), Uri.parse('https://blasto.yourdomain.com'));
    expect(normalizeBlastoUrl('https://blasto.yourdomain.com/'), Uri.parse('https://blasto.yourdomain.com'));
    expect(displayBlastoUrl('https://Command.Customer.Example/'), 'command.customer.example');
    expect(() => normalizeBlastoUrl(''), throwsA(isA<InvalidBlastoUrl>()));
    expect(() => normalizeBlastoUrl('http://blasto.yourdomain.com'), throwsA(isA<InvalidBlastoUrl>()));
    expect(() => normalizeBlastoUrl('https://user@blasto.yourdomain.com'), throwsA(isA<InvalidBlastoUrl>()));
  });

  test('lists Command Center hosts for a self-hosted Blasto URL', () {
    expect(
      commandCenterCandidates(Uri.parse('https://customer.example')).map((uri) => uri.host),
      ['customer.example', 'command.customer.example', 'blasto-command.customer.example'],
    );
    expect(
      commandCenterCandidates(Uri.parse('https://core.customer.example')).map((uri) => uri.host),
      ['core.customer.example', 'command.customer.example', 'blasto-command.customer.example'],
    );
    expect(
      commandCenterCandidates(Uri.parse('https://admin.customer.example')).map((uri) => uri.host),
      ['admin.customer.example', 'command.customer.example', 'blasto-command.customer.example'],
    );
    expect(commandCenterCandidates(Uri.parse('https://command.localhost')).first.host, 'command.localhost');
    expect(coreCandidate(Uri.parse('https://command.customer.example'))!.host, 'core.customer.example');
  });

  test('prefills a saved URL before an explicit build-time origin', () {
    final store = BlastoUrlStore()..saved = 'saved.customer.example';
    expect(store.prefill(current: Uri.parse('https://worker.example')), 'saved.customer.example');
    store.saved = '';
    expect(store.prefill(current: Uri.parse('https://worker.example')), 'worker.example');
    expect(configuredCommandCenterUrl, isEmpty);
  });

  group('resolve', () {
    late HttpOverrides? previous;
    setUp(() {
      previous = HttpOverrides.current;
      HttpOverrides.global = _Install();
    });
    tearDown(() => HttpOverrides.global = previous);

    test('finds Command Center and Core from the entered Blasto URL', () async {
      final fromApex = await resolveBlastoUrl('customer.example');
      expect(fromApex.commandCenter.host, 'command.customer.example');
      expect(fromApex.core.host, 'core.customer.example');

      final fromCore = await resolveBlastoUrl('https://core.customer.example/');
      expect(fromCore.commandCenter.host, 'command.customer.example');
      expect(fromCore.core.host, 'core.customer.example');
    });

    test('keeps a prefixed Command Center host', () async {
      final resolved = await resolveBlastoUrl('blasto-command.other.example');
      expect(resolved.commandCenter.host, 'blasto-command.other.example');
    });
  });
}
