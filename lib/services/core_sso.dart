import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../models/control.dart';

const coreClientId = 'command-center-mobile';
const coreRedirectUri = 'blasto-command-center://auth/callback';
const coreScope = 'openid profile email';
const coreLoginPath = '/api/auth/sso/login';

/// Servers report the same fields at any one of these paths.
const coreStatusPaths = ['/api/auth/sso/status', '/api/auth/status', '/api/auth/session'];

enum CoreFailure { failed, denied, ended }

/// The detail never contains a code, a token or a message from Core.
class CoreSsoException implements Exception {
  final CoreFailure reason;
  final String detail;
  const CoreSsoException(this.reason, this.detail);
  @override
  String toString() => 'Core sign-in ${reason.name}: $detail';
}

Never _fail(String detail) => throw CoreSsoException(CoreFailure.failed, detail);

class _Response {
  final int status;
  final String? location;
  final Json json;
  _Response(this.status, this.location, this.json);
}

/// Sends one request without following redirects. A form is sent as a POST.
Future<_Response> _send(Uri url, [Map<String, String>? form, Map<String, String>? extra]) async {
  if (url.scheme != 'https') _fail('HTTPS required');
  final http = HttpClient();
  Future<_Response> exchange() async {
    final request = await http.openUrl(form == null ? 'GET' : 'POST', url);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    extra?.forEach(request.headers.set);
    if (form != null) {
      request.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
      request.add(utf8.encode(Uri(queryParameters: form).query));
    }
    final response = await request.close();
    final body = await const Utf8Decoder(allowMalformed: true).bind(response).join();
    return _Response(response.statusCode, response.headers.value(HttpHeaders.locationHeader), _object(body));
  }

  try {
    return await exchange().timeout(const Duration(seconds: 20));
  } finally {
    http.close(force: true);
  }
}

Json _object(String body) {
  try {
    final Object? value = jsonDecode(body);
    return value is Json ? value : {};
  } on FormatException {
    // FormatException can include a token in its source.
    return {};
  }
}

/// SHA-256 for PKCE. The package has no direct crypto dependency.
Uint8List sha256(List<int> input) {
  int rotate(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;
  final padded = Uint8List((input.length + 72) & ~63)
    ..setAll(0, input)
    ..[input.length] = 0x80;
  final data = ByteData.sublistView(padded)
    ..setUint64(padded.length - 8, input.length * 8);
  final hash = Uint32List.fromList(_initial);
  final w = Uint32List(64);
  for (var offset = 0; offset < padded.length; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = data.getUint32(offset + i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final a = w[i - 15], b = w[i - 2];
      final s0 = rotate(a, 7) ^ rotate(a, 18) ^ (a >> 3);
      final s1 = rotate(b, 17) ^ rotate(b, 19) ^ (b >> 10);
      w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    var [a, b, c, d, e, f, g, h] = hash;
    for (var i = 0; i < 64; i++) {
      final s1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25);
      final choice = (e & f) ^ (~e & 0xffffffff & g);
      final t1 = h + s1 + choice + _round[i] + w[i];
      final s0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22);
      final majority = (a & b) ^ (a & c) ^ (b & c);
      h = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + s0 + majority) & 0xffffffff;
    }
    for (final (i, value) in [a, b, c, d, e, f, g, h].indexed) {
      hash[i] += value;
    }
  }
  final result = ByteData(32);
  for (final (i, value) in hash.indexed) {
    result.setUint32(i * 4, value);
  }
  return result.buffer.asUint8List();
}

const _initial = [
  0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
];
const _round = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _random() {
  final random = Random.secure();
  return _encode([for (var i = 0; i < 32; i++) random.nextInt(256)]);
}

String codeChallenge(String verifier) => _encode(sha256(ascii.encode(verifier)));

/// Whether the server offers Core sign-in. Older servers do not.
Future<bool> coreEnabled(Uri server) async {
  try {
    for (final path in coreStatusPaths) {
      final response = await _send(server.resolve(path));
      final enabled = response.json['sso_enabled'];
      if (response.status == 200 && enabled is bool) {
        return enabled && response.json['sso_login_url'] == coreLoginPath;
      }
    }
  } on Exception {
    // Provisioned sessions work without Core.
  }
  return false;
}

/// Core's OpenID Connect endpoints. All of them stay on the issuer's origin.
class CoreProvider {
  final String issuer;
  final Uri authorizationEndpoint;
  final Uri tokenEndpoint;
  final Uri endSessionEndpoint;
  CoreProvider._(this.issuer, this.authorizationEndpoint, this.tokenEndpoint, this.endSessionEndpoint);

  factory CoreProvider.read(Json json, {required String issuer}) {
    final base = Uri.tryParse(issuer);
    if (base == null || base.scheme != 'https' || base.host.isEmpty || base.origin != issuer ||
        json['issuer'] != issuer) {
      _fail('issuer does not match');
    }
    Uri endpoint(String key) {
      final value = json[key];
      final uri = value is String ? Uri.tryParse(value) : null;
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.origin != issuer ||
          uri.userInfo.isNotEmpty || uri.hasFragment) {
        _fail('$key is invalid');
      }
      return uri;
    }

    final methods = json['code_challenge_methods_supported'];
    if (methods != null && (methods is! List || !methods.contains('S256'))) {
      _fail('PKCE S256 is not supported');
    }
    return CoreProvider._(issuer, endpoint('authorization_endpoint'), endpoint('token_endpoint'),
        endpoint('end_session_endpoint'));
  }

  static Future<CoreProvider> discover(String issuer) async {
    final base = Uri.tryParse(issuer);
    if (base == null || base.scheme != 'https' || base.host.isEmpty) _fail('HTTPS required');
    final response = await _send(base.resolve('/.well-known/openid-configuration'));
    if (response.status != 200) _fail('no configuration');
    return CoreProvider.read(response.json, issuer: issuer);
  }

  /// Finds the Core that the server's own sign-in redirects to.
  static Future<CoreProvider> find(Uri server) async {
    final response = await _send(server.resolve(coreLoginPath));
    final target = Uri.tryParse(response.location ?? '');
    if (target == null || target.scheme != 'https' || target.host.isEmpty) {
      _fail('the server did not redirect to Core');
    }
    final provider = await discover(target.origin);
    if (target.path != provider.authorizationEndpoint.path) _fail('the server redirected elsewhere');
    return provider;
  }

  Json get json => {
    'issuer': issuer,
    'authorization_endpoint': '$authorizationEndpoint',
    'token_endpoint': '$tokenEndpoint',
    'end_session_endpoint': '$endSessionEndpoint',
  };
}

bool isCoreCallback(Uri uri) =>
    uri.scheme == 'blasto-command-center' && uri.host == 'auth' && uri.path == '/callback' &&
    !uri.hasPort && uri.userInfo.isEmpty;

/// One sign-in attempt. It stays in memory, so the verifier is never stored.
class CoreSignIn {
  final Uri server;
  final CoreProvider provider;
  final String state = _random();
  final String nonce = _random();
  final String verifier = _random();
  final DateTime started;
  CoreSignIn(this.server, this.provider, {DateTime? started}) : started = started ?? DateTime.now();

  Uri get authorizationUrl => provider.authorizationEndpoint.replace(queryParameters: {
    'client_id': coreClientId,
    'redirect_uri': coreRedirectUri,
    'response_type': 'code',
    'scope': coreScope,
    'state': state,
    'nonce': nonce,
    'code_challenge': codeChallenge(verifier),
    'code_challenge_method': 'S256',
    // Core signs the surface into the token and the Worker binds the session
    // to it. This client never requests a CarPlay session from the phone.
    'surface': 'mobile',
  });

  /// The authorization code from a callback that belongs to this attempt.
  String codeFrom(Uri callback) {
    if (!isCoreCallback(callback)) _fail('unexpected callback');
    final Map<String, List<String>> query;
    try {
      query = callback.queryParametersAll;
    } catch (_) {
      _fail('malformed callback');
    }
    String? single(String key) {
      final values = query[key];
      return values != null && values.length == 1 && values.single.isNotEmpty ? values.single : null;
    }

    if (single('state') != state) _fail('state does not match');
    if (DateTime.now().difference(started) > const Duration(minutes: 15)) _fail('the attempt expired');
    if (query.containsKey('error')) {
      throw CoreSsoException(
          single('error') == 'access_denied' ? CoreFailure.denied : CoreFailure.failed, 'Core returned an error');
    }
    return single('code') ?? _fail('no code');
  }

  /// Signs in with the Core username and password form, then exchanges the code.
  Future<CoreSession> password(String username, String password) async {
    if (username.trim().isEmpty || password.isEmpty) _fail('missing credentials');
    final response = await _send(provider.authorizationEndpoint, {
      ...authorizationUrl.queryParameters,
      'username': username.trim(),
      'password': password,
    }, {
      'Origin': provider.issuer,
    });
    final raw = response.location;
    final location = raw == null || raw.isEmpty ? null : Uri.tryParse(raw);
    if (location == null) {
      throw CoreSsoException(
          response.status == 401 || response.status == 403 ? CoreFailure.denied : CoreFailure.failed,
          'Core did not return a sign-in redirect');
    }
    return exchange(codeFrom(location));
  }

  Future<CoreSession> exchange(String code) async {
    final session = CoreSession._(server.origin, provider);
    try {
      await session._grant({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': coreRedirectUri,
        'code_verifier': verifier,
      }, nonce: nonce);
    } on CoreSsoException catch (e) {
      // There is no session to end yet.
      _fail(e.detail);
    }
    return session;
  }
}

/// A signed-in Core session. It renews its own access token.
class CoreSession {
  /// The Worker origin that may receive the access token.
  final String server;
  final CoreProvider provider;
  String accessToken = '';
  String idToken = '';
  String subject = '';
  String? refreshToken;
  DateTime expires = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _renewAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _issued = DateTime.fromMillisecondsSinceEpoch(0);

  /// Saves the rotated tokens.
  Future<void> Function()? onRenewed;
  Future<void>? _renewal;
  bool _closed = false;
  CoreSession._(this.server, this.provider);

  /// Restores tokens from the shared account store after Core is found again.
  factory CoreSession.restore({
    required String server,
    required CoreProvider provider,
    required String accessToken,
    required String idToken,
    required String subject,
    String? refreshToken,
    required DateTime expires,
  }) {
    return CoreSession._(server, provider)
      ..accessToken = accessToken
      ..idToken = idToken
      ..subject = subject
      ..refreshToken = refreshToken
      ..expires = expires
      .._renewAt = expires.subtract(const Duration(minutes: 1));
  }

  /// Restores a session written by [encode]. Returns null for anything else.
  static CoreSession? decode(String record) {
    final json = _object(record);
    final provider = json['provider'];
    if (json case {
      'server': final String server,
      'access_token': final String access,
      'id_token': final String id,
      'sub': final String subject,
      'expires': final int expires,
    } when provider is Json) {
      final issuer = provider['issuer'], refresh = json['refresh_token'];
      try {
        return CoreSession._(server, CoreProvider.read(provider, issuer: issuer is String ? issuer : ''))
          ..accessToken = access
          ..idToken = id
          ..subject = subject
          ..refreshToken = refresh is String ? refresh : null
          ..expires = DateTime.fromMillisecondsSinceEpoch(expires)
          .._renewAt = DateTime.fromMillisecondsSinceEpoch(expires - 60000);
      } on CoreSsoException {
        return null;
      }
    }
    return null;
  }

  String encode() => jsonEncode({
    'server': server,
    'provider': provider.json,
    'access_token': accessToken,
    'id_token': idToken,
    'refresh_token': refreshToken,
    'sub': subject,
    'expires': expires.millisecondsSinceEpoch,
  });

  Future<void> _grant(Map<String, String> fields, {String? nonce}) async {
    final response = await _send(provider.tokenEndpoint, {'client_id': coreClientId, ...fields});
    final body = response.json;
    if (response.status != 200) {
      throw CoreSsoException(body['error'] == 'invalid_grant' ? CoreFailure.ended : CoreFailure.failed,
          'Core refused the token request');
    }
    final access = body['access_token'], id = body['id_token'], type = body['token_type'];
    if (access is! String || access.isEmpty || type is! String || type.toLowerCase() != 'bearer') {
      _fail('invalid token response');
    }
    // A renewal may leave out the ID token. A sign-in may not.
    if (id is String) {
      subject = _verify(id, nonce);
      idToken = id;
    } else if (idToken.isEmpty) {
      _fail('no ID token');
    }
    final refresh = body['refresh_token'], lifetime = body['expires_in'];
    accessToken = access;
    if (refresh is String && refresh.isNotEmpty) refreshToken = refresh;
    final seconds = lifetime is int && lifetime > 0 ? lifetime : 300;
    _issued = DateTime.now();
    expires = _issued.add(Duration(seconds: seconds));
    _renewAt = expires.subtract(Duration(seconds: min(60, seconds ~/ 2)));
  }

  /// Checks the ID token's claims and returns its subject. The token comes
  /// straight from the token endpoint over TLS, which OpenID Connect Core
  /// 3.1.3.7 accepts in place of a signature check. The Worker verifies the
  /// access token itself.
  String _verify(String token, String? nonce) {
    final parts = token.split('.');
    if (parts.length != 3) _fail('malformed ID token');
    final Json claims;
    try {
      claims = _object(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    } on FormatException {
      _fail('malformed ID token');
    }
    final audience = claims['aud'], party = claims['azp'], sub = claims['sub'], exp = claims['exp'];
    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    if (claims['iss'] != provider.issuer ||
        !(audience == coreClientId || (audience is List && audience.contains(coreClientId))) ||
        (party != null && party != coreClientId) ||
        (nonce != null && claims['nonce'] != nonce) ||
        exp is! num || exp < now - 60 ||
        sub is! String || sub.isEmpty || (subject.isNotEmpty && sub != subject)) {
      _fail('invalid ID token');
    }
    return sub;
  }

  /// Takes tokens another Blasto app already rotated into the shared store.
  void adoptShared({
    required String accessToken,
    required String refreshToken,
    required String idToken,
    DateTime? expires,
  }) {
    if (accessToken.isEmpty) return;
    final newer = expires != null && expires.isAfter(this.expires);
    final rotated = refreshToken.isNotEmpty && refreshToken != (this.refreshToken ?? '');
    if (!newer && !rotated) return;
    this.accessToken = accessToken;
    if (refreshToken.isNotEmpty) this.refreshToken = refreshToken;
    if (idToken.isNotEmpty) this.idToken = idToken;
    if (expires != null) {
      this.expires = expires;
      _renewAt = expires.subtract(const Duration(minutes: 1));
    }
  }

  /// The access token, renewed shortly before it expires.
  Future<String> token() async {
    if (DateTime.now().isAfter(_renewAt)) {
      try {
        await refresh();
      } on Exception catch (e) {
        // Keep using a current token while Core is unavailable.
        final ended = e is CoreSsoException && e.reason == CoreFailure.ended;
        if (ended || !DateTime.now().isBefore(expires)) rethrow;
      }
    }
    return accessToken;
  }

  /// Renews the tokens. Core accepts each refresh token once, so concurrent
  /// requests share one renewal.
  Future<void> refresh() => _renewal ??= _refresh().whenComplete(() {
    _renewal = null;
  });

  Future<void> _refresh() async {
    final token = refreshToken;
    if (_closed || token == null) {
      final current = !_closed && DateTime.now().isBefore(expires);
      throw CoreSsoException(current ? CoreFailure.failed : CoreFailure.ended, 'no refresh token');
    }
    await _grant({'grant_type': 'refresh_token', 'refresh_token': token});
    if (!_closed) await onRenewed?.call();
  }

  /// Asks Core about the session after the Worker refused [refused].
  Future<void> recheck(String refused) async {
    // A new token that is refused as well would only be refused again.
    final recent = DateTime.now().difference(_issued) < const Duration(seconds: 30);
    if (refused == accessToken && !recent) await refresh();
  }

  /// Stops renewing on this device.
  void close() => _closed = true;

  /// Core's sign-out page, for when [signOut] could not reach Core.
  Uri get logoutUrl => provider.endSessionEndpoint.replace(queryParameters: {
    'client_id': coreClientId,
    if (idToken.isNotEmpty) 'id_token_hint': idToken,
  });

  /// Ends the Core session for every Blasto app. False if Core did not confirm.
  Future<bool> signOut() async {
    close();
    try {
      final response = await _send(provider.endSessionEndpoint, logoutUrl.queryParameters);
      return response.status >= 200 && response.status < 400;
    } on Exception {
      return false;
    }
  }
}
