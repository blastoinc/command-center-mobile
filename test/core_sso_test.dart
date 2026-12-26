import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command_center_mobile/l10n/app_localizations.dart';
import 'package:command_center_mobile/models/control.dart';
import 'package:command_center_mobile/screens/calm_home_screen.dart';
import 'package:command_center_mobile/services/blasto_accounts.dart';
import 'package:command_center_mobile/services/control_plane_client.dart';
import 'package:command_center_mobile/services/core_callbacks.dart';
import 'package:command_center_mobile/services/core_sso.dart';
import 'package:command_center_mobile/services/session_manager.dart';
import 'package:command_center_mobile/services/trust_client.dart';
import 'package:command_center_mobile/theme/blasto_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const issuer = 'https://core.example';
final worker = Uri.parse('https://worker.example');
const configuration = <String, dynamic>{
  'issuer': issuer,
  'authorization_endpoint': '$issuer/authorize',
  'token_endpoint': '$issuer/token',
  'userinfo_endpoint': '$issuer/userinfo',
  'jwks_uri': '$issuer/.well-known/jwks.json',
  'end_session_endpoint': '$issuer/logout',
  'code_challenge_methods_supported': ['S256'],
};

class _Headers extends Fake implements HttpHeaders {
  final _values = <String, String>{};
  @override
  ContentType? contentType;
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
  final _Stack stack;
  final Uri url;
  final bytes = <int>[];
  @override
  final String method;
  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  _Request(this.stack, this.method, this.url);

  String get address => '${url.origin}${url.path}';
  Map<String, String> get form => Uri.splitQueryString(utf8.decode(bytes));
  String? get bearer => headers.value('authorization');
  @override
  void add(List<int> data) => bytes.addAll(data);
  @override
  Future<HttpClientResponse> close() async => stack.answer(this);
}

class _Client extends Fake implements HttpClient {
  final _Stack stack;
  _Client(this.stack);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (stack.offline) throw const SocketException('offline');
    final request = _Request(stack, method, url);
    stack.requests.add(request);
    return request;
  }

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  void close({bool force = false}) {}
}

String _part(Object value) => base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

/// The Worker, Blasto Core and the native session store.
class _Stack extends HttpOverrides {
  final requests = <_Request>[];
  final vault = <String, String>{};
  final savedUrl = <String, String>{};
  final sharedAccounts = <String, String>{};
  final opened = <Uri>[];
  Json config = {...configuration};
  Json claims = {};
  Json tokens = {};
  String statusPath = '/api/auth/session';
  Json status = {'sso_enabled': true, 'sso_login_url': '/api/auth/sso/login'};
  String login = '$issuer/authorize?client_id=command-center';
  String? tokenError;
  String? nonce;
  int homeStatus = 200;
  int entitlementStatus = 404;
  int logoutStatus = 302;
  int issued = 0;
  bool offline = false;
  bool driving = false;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);

  Iterable<_Request> to(String address) => requests.where((r) => r.address == address);

  _Response json(Object body, [int status = 200]) => _Response(status, jsonEncode(body));

  _Response answer(_Request request) {
    if (request.address == '$worker$statusPath') return json(status);
    return switch (request.address) {
      'https://worker.example/api/auth/sso/login' => _Response(302, '', login),
      '$issuer/.well-known/openid-configuration' => json(config),
      '$issuer/authorize' => authorize(request),
      '$issuer/token' => token(),
      'https://worker.example/api/auth/qr/redeem' => qrRedeem(request),
      'https://worker.example/api/auth/qr/approve' => qrApprove(request),
      '$issuer/logout' => _Response(logoutStatus, ''),
      'https://worker.example/api/health' => json({'ok': true}),
      'https://worker.example/api/home' => homeStatus == 200 && request.bearer != null
          ? json({
              'modules': {'standards': <String>[], 'bots': false, 'chief': false},
              'me': {'tenant_id': 'a', 'role': 'owner', 'account': true, 'permissions': ['attention:read']},
              'warnings': <int>[],
            })
          : json({}, homeStatus == 200 ? 401 : homeStatus),
      'https://worker.example/api/entitlements' => json(
          entitlementStatus == 402 ? {'code': 'LICENSE_SUSPENDED'} : {
            'api_version': '1',
            'switcher': {
              'current_app': 'command-center',
              'revision': 1,
              'entitled_apps': [
                for (final (id, name) in [('command-center', 'Command Center'), ('vibe', 'Blasto Vibe')])
                  {'id': id, 'name': name, 'icon_key': id, 'web_url': 'https://$id.customer.example',
                    'uri_scheme': 'blasto-$id://', 'sso_handoff': true},
              ],
            },
          }, entitlementStatus),
      'https://worker.example/api/capabilities' => json({
          'capabilities': {
            'trust_guardrails': {'api_version': 'v1', 'base': '/api/trust', 'approvals': true, 'risk_tiers': true},
          },
        }),
      'https://worker.example/api/trust/approvals' => json({'ok': true, 'api_version': 'v1', 'approvals': <Json>[]}),
      _ => json({}, 404),
    };
  }

  _Response authorize(_Request request) {
    nonce = request.form['nonce'];
    if (request.form['username'] != 'alex@customer.example' || request.form['password'] != 'secret') {
      return json({}, 401);
    }
    final state = request.form['state'] ?? '';
    return _Response(302, '', '$coreRedirectUri?code=one-time&state=$state');
  }

  _Response qrRedeem(_Request request) {
    final Object? body = jsonDecode(utf8.decode(request.bytes));
    if (body is! Json || body['code'] != 'one-time') return json({}, 401);
    issued++;
    final claims = {
      'iss': issuer,
      'aud': coreClientId,
      'sub': 'user',
      'email': 'alex@customer.example',
      'name': 'Alex',
      'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
    };
    return json({
      'access_token': 'access-$issued',
      'id_token': '${_part({'alg': 'RS256'})}.${_part(claims)}.signature',
      'refresh_token': 'refresh-$issued',
      'token_type': 'Bearer',
      'expires_in': 300,
      'account': {'id': 'user', 'email': 'alex@customer.example', 'displayName': 'Alex'},
    });
  }

  _Response qrApprove(_Request request) {
    final Object? body = jsonDecode(utf8.decode(request.bytes));
    if (request.bearer == null || body is! Json || body['challenge'] != 'chal-1') return json({}, 401);
    return json({'ok': true});
  }

  _Response token() {
    if (tokenError != null) return json({'error': tokenError}, 400);
    issued++;
    final body = {
      'iss': issuer,
      'aud': coreClientId,
      'azp': coreClientId,
      'sub': 'user',
      'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
      if (opened.isNotEmpty)
        'nonce': opened.last.queryParameters['nonce']
      else if (nonce != null)
        'nonce': nonce,
      ...claims,
    };
    return json({
      'access_token': 'access-$issued',
      'id_token': '${_part({'alg': 'RS256'})}.${_part(body)}.signature',
      'refresh_token': 'refresh-$issued',
      'token_type': 'Bearer',
      'expires_in': 300,
      ...tokens,
    });
  }

  Future<Object?> native(MethodCall call) async {
    switch (call.method) {
      case 'isCarplayConnected':
        return driving;
      case 'session' || 'carplaySession' || 'coreSession':
        return vault[call.method];
      case 'adoptCoreSession':
        vault.clear();
        vault['coreSession'] = call.arguments as String;
      case 'saveCoreSession':
        vault['coreSession'] = call.arguments as String;
      case 'clearSessions':
        vault.clear();
      case 'openUrl' || 'openAuthSession':
        opened.add(Uri.parse(call.arguments as String));
        return true;
      case 'blastoUrl':
        return savedUrl['value'] ?? '';
      case 'saveBlastoUrl':
        savedUrl['value'] = call.arguments as String;
      case 'sharedAccounts' || 'syncSharedAccounts':
        return sharedAccounts['value'];
      case 'saveSharedAccounts':
        sharedAccounts['value'] = call.arguments as String;
    }
    return null;
  }

  Future<CoreSession> signIn() async {
    final attempt = CoreSignIn(worker, await CoreProvider.find(worker));
    opened.add(attempt.authorizationUrl);
    return attempt.exchange(attempt.codeFrom(callback(attempt)));
  }
}

/// The home screen without the endless sync stream.
class _QuietClient extends ControlPlaneClient {
  _QuietClient() : super(worker, SessionManager());
  @override
  Stream<void> changes() => const Stream<void>.empty();
}

Uri callback(CoreSignIn attempt, [Map<String, String>? query]) => Uri.parse(coreRedirectUri)
    .replace(queryParameters: query ?? {'code': 'one-time', 'state': attempt.state});

Matcher failure(CoreFailure reason) =>
    throwsA(isA<CoreSsoException>().having((e) => e.reason, 'reason', reason));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final failed = failure(CoreFailure.failed);
  final ended = failure(CoreFailure.ended);
  late _Stack stack;
  late HttpOverrides? previous;

  setUp(() {
    stack = _Stack();
    previous = HttpOverrides.current;
    HttpOverrides.global = stack;
    messenger.setMockMethodCallHandler(platform, stack.native);
  });
  tearDown(() {
    HttpOverrides.global = previous;
    messenger.setMockMethodCallHandler(platform, null);
  });

  CoreProvider provider() => CoreProvider.read({...configuration}, issuer: issuer);

  /// Expires the saved access token, as if the phone had been idle.
  void expireSaved() {
    final saved = jsonDecode(stack.vault['coreSession']!) as Json;
    stack.vault['coreSession'] = jsonEncode({...saved, 'expires': 0});
  }

  group('discovery', () {
    test('finds Core at each status path and through the Worker redirect', () async {
      for (final path in coreStatusPaths) {
        stack.statusPath = path;
        expect(await coreEnabled(worker), isTrue);
      }
      final found = await CoreProvider.find(worker);
      expect(found.issuer, issuer);
      expect('${found.tokenEndpoint}', '$issuer/token');
      expect('${found.endSessionEndpoint}', '$issuer/logout');
      expect(stack.requests.every((r) => !r.followRedirects), isTrue);
      expect(stack.requests.every((r) => r.bearer == null), isTrue);
    });

    test('is off for older, disabled, insecure and offline servers', () async {
      stack.status = {'sso_enabled': false, 'sso_login_url': '/api/auth/sso/login'};
      expect(await coreEnabled(worker), isFalse);
      stack.status = {'sso_enabled': true, 'sso_login_url': 'https://other.example/login'};
      expect(await coreEnabled(worker), isFalse);
      stack.statusPath = '/none';
      expect(await coreEnabled(worker), isFalse);
      stack.requests.clear();
      expect(await coreEnabled(Uri.parse('http://worker.example')), isFalse);
      expect(await coreEnabled(Uri.parse('')), isFalse);
      expect(stack.requests, isEmpty);
      stack.offline = true;
      expect(await coreEnabled(worker), isFalse);
    });

    test('rejects another issuer, insecure or foreign endpoints and missing PKCE', () async {
      for (final change in <Json>[
        {'issuer': 'https://other.example'},
        {'issuer': '$issuer/'},
        {'issuer': null},
        {'authorization_endpoint': 'http://core.example/authorize'},
        {'token_endpoint': 'https://other.example/token'},
        {'token_endpoint': 'https://user@core.example/token'},
        {'end_session_endpoint': null},
        {'code_challenge_methods_supported': ['plain']},
      ]) {
        stack.config = {...configuration, ...change};
        await expectLater(CoreProvider.discover(issuer), failed, reason: '$change');
      }
      stack.config = {...configuration};
      await expectLater(CoreProvider.discover('http://core.example'), failed);
      for (final login in ['http://core.example/authorize', '/authorize', '$issuer/other']) {
        stack.login = login;
        await expectLater(CoreProvider.find(worker), failed, reason: login);
      }
    });
  });

  group('PKCE and the authorization URL', () {
    test('SHA-256 matches known digests across padding boundaries', () {
      const digests = {
        0: 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        55: '9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318',
        56: 'b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a',
        64: 'ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb',
      };
      digests.forEach((length, digest) {
        final bytes = sha256(List.filled(length, 0x61));
        expect(bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(), digest);
      });
    });

    test('the challenge matches RFC 7636 appendix B', () {
      expect(codeChallenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
          'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
    });

    test('the URL carries every parameter and fresh secrets', () {
      final first = CoreSignIn(worker, provider()), second = CoreSignIn(worker, provider());
      final url = first.authorizationUrl;
      expect('${url.origin}${url.path}', '$issuer/authorize');
      expect(url.queryParameters, {
        'client_id': 'command-center-mobile',
        'redirect_uri': 'blasto-command-center://auth/callback',
        'response_type': 'code',
        'scope': 'openid profile email',
        'state': first.state,
        'nonce': first.nonce,
        'code_challenge': codeChallenge(first.verifier),
        'code_challenge_method': 'S256',
        'surface': 'mobile',
      });
      expect(first.verifier, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      expect({first.state, first.nonce, first.verifier, second.state, second.nonce, second.verifier}, hasLength(6));
      expect('$url', isNot(contains(first.verifier)));
    });
  });

  group('callback', () {
    test('accepts only a code for this attempt', () {
      final attempt = CoreSignIn(worker, provider());
      expect(attempt.codeFrom(callback(attempt)), 'one-time');
      for (final query in [
        {'code': 'one-time', 'state': 'other'},
        {'code': 'one-time'},
        {'state': attempt.state},
        {'code': '', 'state': attempt.state},
        {'error': 'server_error', 'state': attempt.state},
        {'error': 'access_denied', 'state': 'other'},
      ]) {
        expect(() => attempt.codeFrom(callback(attempt, query)), failed, reason: '$query');
      }
      expect(() => attempt.codeFrom(callback(attempt, {'error': 'access_denied', 'state': attempt.state})),
          failure(CoreFailure.denied));
      for (final link in [
        'https://auth/callback', 'blasto-command-center://other/callback',
        'blasto-command-center://auth/callback/more', 'blasto-bots://auth/callback',
      ]) {
        expect(() => attempt.codeFrom(Uri.parse('$link?code=a&state=${attempt.state}')), failed, reason: link);
      }
      expect(() => attempt.codeFrom(Uri.parse('$coreRedirectUri?code=a&code=b&state=${attempt.state}')), failed);
      expect(() => attempt.codeFrom(Uri.parse('$coreRedirectUri?code=%FF&state=${attempt.state}')), failed);
    });

    test('expires with the attempt', () {
      final attempt = CoreSignIn(worker, provider(),
          started: DateTime.now().subtract(const Duration(minutes: 16)));
      expect(() => attempt.codeFrom(callback(attempt)), failed);
    });
  });

  group('tokens', () {
    test('exchanges the code once with the verifier', () async {
      final attempt = CoreSignIn(worker, provider());
      stack.claims = {'nonce': attempt.nonce};
      final session = await attempt.exchange('one-time');
      final request = stack.to('$issuer/token').single;
      expect(request.method, 'POST');
      expect(request.headers.contentType?.mimeType, 'application/x-www-form-urlencoded');
      expect(request.form, {
        'client_id': coreClientId,
        'grant_type': 'authorization_code',
        'code': 'one-time',
        'redirect_uri': coreRedirectUri,
        'code_verifier': attempt.verifier,
      });
      expect(session.accessToken, 'access-1');
      expect(session.refreshToken, 'refresh-1');
      expect(session.idToken, isNotEmpty);
      expect(session.subject, 'user');
      expect(session.expires.difference(DateTime.now()).inSeconds, inInclusiveRange(290, 300));
    });

    test('rejects invalid ID tokens, responses and grants', () async {
      for (final claims in <Json>[
        {'nonce': 'other'}, {'iss': 'https://other.example'}, {'aud': 'other'}, {'azp': 'other'},
        {'sub': ''}, {'exp': 1}, {'exp': null},
      ]) {
        stack.claims = claims;
        await expectLater(stack.signIn(), failed, reason: '$claims');
      }
      stack.claims = {};
      for (final tokens in <Json>[
        {'access_token': ''}, {'token_type': 'mac'}, {'id_token': null}, {'id_token': 'a.b'}, {'id_token': 'a.!.c'},
      ]) {
        stack.tokens = tokens;
        await expectLater(stack.signIn(), failed, reason: '$tokens');
      }
      stack.tokens = {};
      stack.tokenError = 'invalid_grant';
      await expectLater(stack.signIn(), failed);
    });

    test('concurrent requests share one renewal and rotate the refresh token', () async {
      final signedIn = await stack.signIn();
      final session = CoreSession.decode(signedIn.encode())!..expires = DateTime.fromMillisecondsSinceEpoch(0);
      var saves = 0;
      session.onRenewed = () async => saves++;
      await Future.wait([session.refresh(), session.refresh()]);
      expect(await session.token(), 'access-2');
      final request = stack.to('$issuer/token').last;
      expect(request.form, {
        'client_id': coreClientId, 'grant_type': 'refresh_token', 'refresh_token': 'refresh-1',
      });
      expect(stack.to('$issuer/token'), hasLength(2));
      expect(session.refreshToken, 'refresh-2');
      expect(saves, 1);
    });

    test('a refused renewal ends the session, an outage or another user does not', () async {
      final session = await stack.signIn();
      stack.claims = {'sub': 'someone-else'};
      await expectLater(session.refresh(), failed);
      expect(session.accessToken, 'access-1');
      stack.claims = {};
      stack.offline = true;
      await expectLater(session.refresh(), throwsA(isA<SocketException>()));
      expect(await session.token(), 'access-1');
      stack.offline = false;
      stack.tokenError = 'invalid_grant';
      await expectLater(session.refresh(), ended);
    });

    test('stored sessions keep the issuer check', () async {
      final session = await stack.signIn();
      final json = jsonDecode(session.encode()) as Json;
      expect(CoreSession.decode(session.encode())!.accessToken, 'access-1');
      for (final record in [
        '', 'text', '{}', jsonEncode({...json, 'server': null}),
        jsonEncode({...json, 'provider': {...configuration, 'token_endpoint': 'https://other.example/token'}}),
      ]) {
        expect(CoreSession.decode(record), isNull);
      }
    });

    test('sign-out ends the Core session with the ID token hint', () async {
      final session = await stack.signIn();
      expect('${session.logoutUrl.origin}${session.logoutUrl.path}', '$issuer/logout');
      expect(session.logoutUrl.queryParameters, {'client_id': coreClientId, 'id_token_hint': session.idToken});
      expect(await session.signOut(), isTrue);
      expect(stack.to('$issuer/logout').single.form, session.logoutUrl.queryParameters);
      await expectLater(session.refresh(), ended);
      stack.logoutStatus = 500;
      expect(await (await stack.signIn()).signOut(), isFalse);
      final offline = await stack.signIn();
      stack.offline = true;
      expect(await offline.signOut(), isFalse);
    });
  });

  group('workspace sessions', () {
    late ControlPlaneClient client;
    late SessionManager sessions;
    setUp(() {
      client = _QuietClient();
      sessions = client.sessions;
    });
    tearDown(() => client.close());

    test('provisioned sessions work unchanged and never contact Core', () async {
      stack.vault.addAll({
        'session': 'phone', 'carplaySession': jsonEncode({'surface': 'carplay', 'token': 'car'}),
      });
      await client.call('/home');
      expect(stack.requests.single.bearer, 'Bearer phone');
      sessions.setCarPlayConnected(true);
      await client.call('/home');
      expect(stack.requests.last.bearer, 'Bearer car');
      sessions.setCarPlayConnected(false);
      stack.homeStatus = 401;
      await expectLater(client.call('/home'), throwsA(isA<HttpException>()));
      expect(stack.requests.every((r) => r.url.host == 'worker.example'), isTrue);
      expect(sessions.core, isNull);
      expect(await sessions.signOut(), isTrue);
      expect(stack.vault, hasLength(2));
    });

    test('a sign-in replaces provisioned sessions only after the Worker accepts it', () async {
      stack.vault.addAll({
        'session': 'phone', 'carplaySession': jsonEncode({'surface': 'carplay', 'token': 'car'}),
      });
      final core = await stack.signIn();
      stack.homeStatus = 401;
      await expectLater(client.signIn(core), throwsA(isA<HttpException>()));
      expect(stack.vault.keys, ['session', 'carplaySession']);
      stack.homeStatus = 200;
      await client.signIn(core);
      expect(stack.vault.keys, ['coreSession']);
      await client.call('/home');
      expect(stack.requests.last.bearer, 'Bearer access-1');
      expect(stack.requests.last.headers.value('x-surface'), 'mobile');
    });

    test('CarPlay never uses a Core token', () async {
      await client.signIn(await stack.signIn());
      sessions.setCarPlayConnected(true);
      stack.requests.clear();
      await expectLater(client.call('/home'), throwsA(isA<SessionUnavailable>()));
      stack.vault['carplaySession'] = jsonEncode({'surface': 'carplay', 'token': 'access-1'});
      await expectLater(client.call('/home'), throwsA(isA<SessionUnavailable>()));
      expect(() => sessions.candidate(sessions.core!), throwsA(isA<SessionUnavailable>()));
      expect(stack.requests, isEmpty);
      stack.vault['carplaySession'] = jsonEncode({'surface': 'carplay', 'token': 'car'});
      await client.call('/home');
      expect(stack.requests.single.bearer, 'Bearer car');
    });

    test('a restored session renews, saves and keeps the Trust session', () async {
      stack.vault['coreSession'] = (await stack.signIn()).encode();
      final trust = (await TrustClient.discover(client))!;
      await sessions.core!.refresh();
      expect(jsonDecode(stack.vault['coreSession']!)['refresh_token'], 'refresh-2');
      await trust.approvals();
      expect(stack.requests.last.bearer, 'Bearer access-2');
      expect(trust.matches(await TrustClient.discover(client)), isTrue);
    });

    test('a session that Core ended is cleared without a fallback', () async {
      stack.vault['coreSession'] = (await stack.signIn()).encode();
      expireSaved();
      stack.vault['session'] = 'phone';
      stack.tokenError = 'invalid_grant';
      stack.requests.clear();
      final generation = sessions.generation;
      await expectLater(client.call('/home'), throwsA(isA<SessionUnavailable>()));
      expect(sessions.coreEnded, isTrue);
      expect(sessions.generation, greaterThan(generation));
      expect(stack.vault, isEmpty);
      expect(stack.requests.single.address, '$issuer/token');
    });

    test('a refused request checks with Core, and an outage keeps the session', () async {
      stack.vault['coreSession'] = (await stack.signIn()).encode();
      stack.homeStatus = 401;
      await expectLater(client.call('/home'), throwsA(isA<HttpException>()));
      expect(stack.issued, 2);
      // The renewed token is refused too, so Core is not asked again yet.
      await expectLater(client.call('/home'), throwsA(isA<HttpException>()));
      expect(stack.issued, 2);
      expect(sessions.core, isNotNull);
    });

    test('tokens never go to another Worker', () async {
      final saved = jsonDecode((await stack.signIn()).encode()) as Json;
      stack.vault['coreSession'] = jsonEncode({...saved, 'server': 'https://other.example'});
      stack.requests.clear();
      await expectLater(client.call('/home'), throwsA(isA<SessionUnavailable>()));
      expect(stack.requests, isEmpty);
    });
  });

  Widget app(ControlPlaneClient client, CoreCallbacks callbacks, String language) => MaterialApp(
    theme: blastoTheme(Brightness.light),
    darkTheme: blastoTheme(Brightness.dark),
    locale: Locale(language),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: CalmHomeScreen(client, callbacks: callbacks),
  );

  /// Delivers a link the way the Flutter engine does.
  Future<void> open(WidgetTester tester, Uri link) async {
    await messenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      const JSONMethodCodec()
          .encodeMethodCall(MethodCall('pushRouteInformation', {'location': '$link', 'state': null})),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  testWidgets('mobile entitlements are authenticated and suspension revokes an open sheet', (tester) async {
    stack.vault['session'] = 'phone';
    stack.entitlementStatus = 200;
    final client = _QuietClient();
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    await tester.pumpWidget(app(client, callbacks, 'en'));
    await tester.pumpAndSettle();
    final request = stack.to('$worker/api/entitlements').single;
    expect(request.method, 'GET');
    expect(request.followRedirects, isFalse);
    expect(request.bearer, 'Bearer phone');
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.pumpAndSettle();
    expect(find.text('Blasto Vibe'), findsOneWidget);
    stack.entitlementStatus = 402;
    await client.switcher.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Blasto Vibe'), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
    expect(find.textContaining('License suspended'), findsOneWidget);
    expect(stack.to('$worker/api/app-switcher'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('CarPlay skips mobile entitlements and the visual trigger', (tester) async {
    stack.driving = true;
    stack.vault['carplaySession'] = jsonEncode({'surface': 'carplay', 'token': 'car'});
    stack.entitlementStatus = 200;
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    await tester.pumpWidget(app(_QuietClient(), callbacks, 'en'));
    await tester.pumpAndSettle();
    expect(find.text('All clear'), findsOneWidget);
    expect(stack.to('$worker/api/entitlements'), isEmpty);
    expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
    expect(find.text('Command Center'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('signs in through the browser and out of every app', (tester) async {
    final client = _QuietClient();
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    await tester.pumpWidget(app(client, callbacks, 'en'));
    await tester.pumpAndSettle();
    expect(find.text('Blasto Command Center'), findsOneWidget);
    expect(find.text('Blasto URL'), findsOneWidget);
    expect(find.text('One sign-in works across all Blasto apps.'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('Sign in with Blasto Core'));
    await tester.pumpAndSettle();
    expect(find.text('Continue in your browser to sign in.'), findsOneWidget);
    final state = stack.opened.single.queryParameters['state']!;

    await open(tester, Uri.parse('$coreRedirectUri?code=a&state=other'));
    expect(stack.to('$issuer/token'), isEmpty);
    expect(find.text('Unable to sign in with Blasto Core. Please try again.'), findsOneWidget);
    stack.entitlementStatus = 200;
    await open(tester, Uri.parse('$coreRedirectUri?code=a&state=$state'));
    expect(client.switcher.apps, hasLength(2));
    expect(find.text('All clear'), findsOneWidget);
    expect(stack.vault.keys, ['coreSession']);

    await tester.tap(find.byTooltip('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(stack.to('$issuer/logout'), hasLength(1));
    expect(client.switcher.apps, isEmpty);
    expect(stack.opened, hasLength(1));
    expect(stack.vault, isEmpty);
    expect(find.text('All clear'), findsNothing);
    expect(find.text('Sign in with Blasto Core'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opens the Core page when sign-out is not confirmed', (tester) async {
    final client = _QuietClient();
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    final core = await stack.signIn();
    stack.vault['coreSession'] = core.encode();
    stack.opened.clear();
    stack.logoutStatus = 500;
    await tester.pumpWidget(app(client, callbacks, 'es'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Cuenta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cerrar sesión'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirmar'));
    await tester.pumpAndSettle();
    expect(stack.opened.single, core.logoutUrl);
    expect(find.text('Iniciar sesión con Blasto Core'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a shared account opens without asking for the Blasto URL again', (tester) async {
    final core = await stack.signIn();
    stack.sharedAccounts['value'] = BlastoAccounts(
      activeAccountId: core.subject,
      accounts: [BlastoAccount.fromSession(core, 'https://worker.example')],
    ).encode();
    stack.opened.clear();
    stack.entitlementStatus = 200;
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    await tester.pumpWidget(app(_QuietClient(), callbacks, 'en'));
    await tester.pumpAndSettle();
    expect(find.text('All clear'), findsOneWidget);
    expect(find.text('Sign in with Blasto Core'), findsNothing);
    expect(find.byTooltip('Account'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('adding another account starts Core sign-in instead of reusing the current session', (tester) async {
    stack.entitlementStatus = 200;
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    await tester.pumpWidget(app(_QuietClient(), callbacks, 'en'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in with Blasto Core'));
    await tester.pumpAndSettle();
    final state = stack.opened.single.queryParameters['state']!;
    await open(tester, Uri.parse('$coreRedirectUri?code=a&state=$state'));
    expect(find.text('All clear'), findsOneWidget);
    stack.opened.clear();
    await tester.tap(find.byTooltip('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add another account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in with Blasto Core'));
    await tester.pumpAndSettle();
    expect(find.text('Continue in your browser to sign in.'), findsOneWidget);
    expect(stack.opened, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a refused shared account does not replace a provisioned session', (tester) async {
    final core = await stack.signIn();
    stack.sharedAccounts['value'] = BlastoAccounts(
      activeAccountId: core.subject,
      accounts: [BlastoAccount.fromSession(core, 'https://worker.example')],
    ).encode();
    stack.vault['session'] = 'phone';
    stack.homeStatus = 401;
    stack.opened.clear();
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    await tester.pumpWidget(app(_QuietClient(), callbacks, 'en'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in with Blasto Core'), findsOneWidget);
    expect(stack.vault['session'], 'phone');
    expect(stack.vault.containsKey('coreSession'), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('older servers and provisioned sessions show no Core controls', (tester) async {
    stack.statusPath = '/none';
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    await tester.pumpWidget(app(_QuietClient(), callbacks, 'en'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in with Blasto Core'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('Sign in with Blasto Core'));
    await tester.pumpAndSettle();
    expect(find.text('Unable to sign in with Blasto Core. Please try again.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    stack.vault['session'] = 'phone';
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('All clear'), findsOneWidget);
    expect(find.byTooltip('Account'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('password sign-in posts the Core authorize form', () async {
    final attempt = CoreSignIn(worker, await CoreProvider.find(worker));
    final session = await attempt.password('alex@customer.example', 'secret');
    expect(session.accessToken, 'access-1');
    final posted = stack.to('$issuer/authorize').single;
    expect(posted.form['username'], 'alex@customer.example');
    expect(posted.form['code_challenge_method'], 'S256');
    expect(posted.headers.value('origin'), issuer);
    await expectLater(attempt.password('alex@customer.example', 'wrong'), failure(CoreFailure.denied));
  });

  testWidgets('QR redeem saves the shared account and password autofill signs in', (tester) async {
    stack.entitlementStatus = 200;
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    await tester.pumpWidget(app(_QuietClient(), callbacks, 'en'));
    await tester.pumpAndSettle();
    expect(find.text('Scan QR code'), findsOneWidget);
    await tester.tap(find.text('More options'));
    await tester.pumpAndSettle();
    expect(find.byType(AutofillGroup), findsOneWidget);
    final fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[1].autofillHints, [AutofillHints.username, AutofillHints.email]);
    expect(fields[1].keyboardType, TextInputType.emailAddress);
    expect(fields[2].autofillHints, [AutofillHints.password]);

    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Paste the QR link'),
        'blasto://qr-login?v=1&core=${Uri.encodeComponent('https://worker.example')}&mode=link&code=one-time');
    await tester.tap(find.text('Use this link'));
    await tester.pumpAndSettle();
    expect(find.text('All clear'), findsOneWidget);
    final saved = BlastoAccounts.decode(stack.sharedAccounts['value']);
    expect(saved.activeAccountId, 'user');
    expect(saved.active!.email, 'alex@customer.example');
    expect(stack.to('https://worker.example/api/auth/qr/redeem'), hasLength(1));

    await tester.tap(find.byTooltip('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan QR to sign in another device'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Paste the QR link'),
        'blasto://qr-login?v=1&core=${Uri.encodeComponent('https://worker.example')}&mode=approve&challenge=chal-1');
    await tester.tap(find.text('Use this link'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in this device?'), findsOneWidget);
    expect(find.textContaining('worker.example'), findsOneWidget);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(stack.to('https://worker.example/api/auth/qr/approve').single.bearer, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('More options password sign-in uses the Core form', (tester) async {
    stack.entitlementStatus = 200;
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    await tester.pumpWidget(app(_QuietClient(), callbacks, 'en'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More options'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'alex@customer.example');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'secret');
    await tester.ensureVisible(find.text('Sign in with password'));
    await tester.tap(find.text('Sign in with password'));
    await tester.pumpAndSettle();
    expect(find.text('All clear'), findsOneWidget);
    expect(stack.to('$issuer/authorize'), isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
