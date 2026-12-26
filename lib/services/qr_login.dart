import 'dart:convert';
import 'dart:io';

import '../models/control.dart';
import 'blasto_url.dart';
import 'core_sso.dart';

const qrLoginScheme = 'blasto';
const qrLoginHost = 'qr-login';
const qrRedeemPath = '/api/auth/qr/redeem';
const qrApprovePath = '/api/auth/qr/approve';

class InvalidQrLogin implements Exception {
  const InvalidQrLogin();
}

/// Canonical Blasto Core QR login URI, version 1.
class QrLoginLink {
  final Uri core;
  final String mode;
  final String? code;
  final String? challenge;
  const QrLoginLink({required this.core, required this.mode, this.code, this.challenge});

  String get host => displayBlastoUrl(core);
}

class QrRedeemed {
  final String accessToken;
  final String refreshToken;
  final String idToken;
  final String subject;
  final String email;
  final String displayName;
  final DateTime expires;
  const QrRedeemed({
    required this.accessToken,
    required this.refreshToken,
    required this.idToken,
    required this.subject,
    required this.email,
    required this.displayName,
    required this.expires,
  });
}

QrLoginLink parseQrLogin(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme != qrLoginScheme ||
      uri.host != qrLoginHost ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.queryParameters['v'] != '1') {
    throw const InvalidQrLogin();
  }
  final coreRaw = uri.queryParameters['core'] ?? '';
  late final Uri core;
  try {
    core = normalizeBlastoUrl(coreRaw);
  } on InvalidBlastoUrl {
    throw const InvalidQrLogin();
  }
  final mode = uri.queryParameters['mode'] ?? '';
  if (mode == 'link') {
    final code = uri.queryParameters['code'] ?? '';
    if (code.isEmpty) throw const InvalidQrLogin();
    return QrLoginLink(core: core, mode: mode, code: code);
  }
  if (mode == 'approve') {
    final challenge = uri.queryParameters['challenge'] ?? '';
    if (challenge.isEmpty) throw const InvalidQrLogin();
    return QrLoginLink(core: core, mode: mode, challenge: challenge);
  }
  throw const InvalidQrLogin();
}

String _text(Json json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is String && value.isNotEmpty) return value;
  }
  return '';
}

Json _account(Json json) {
  final nested = json['account'] ?? json['user'];
  return nested is Json ? {...json, ...nested} : json;
}

/// Redeems a signed-out QR code at the customer's self-hosted Core.
Future<QrRedeemed> redeemQrLogin(QrLoginLink link) async {
  final code = link.code;
  if (link.mode != 'link' || code == null || code.isEmpty) throw const InvalidQrLogin();
  final json = await _jsonPost(link.core.resolve(qrRedeemPath), {'code': code});
  final body = _account(json);
  final access = _text(body, ['access_token', 'accessToken']);
  if (access.isEmpty) throw const CoreSsoException(CoreFailure.failed, 'QR redeem returned no token');
  final idToken = _text(body, ['id_token', 'idToken']);
  final claims = idTokenClaimsSafe(idToken);
  var subject = _text(body, ['sub', 'id', 'subject']);
  if (subject.isEmpty && claims['sub'] is String) subject = claims['sub'] as String;
  if (subject.isEmpty) throw const CoreSsoException(CoreFailure.failed, 'QR redeem returned no account');
  final email = _text(body, ['email']).isNotEmpty
      ? _text(body, ['email'])
      : (claims['email'] is String ? claims['email'] as String : '');
  final name = _text(body, ['displayName', 'display_name', 'name']).isNotEmpty
      ? _text(body, ['displayName', 'display_name', 'name'])
      : (claims['name'] is String ? claims['name'] as String : '');
  final lifetime = body['expires_in'] ?? body['expiresIn'];
  final seconds = lifetime is int && lifetime > 0 ? lifetime : 300;
  final expiresAt = DateTime.tryParse(_text(body, ['expiresAt', 'expires_at']));
  return QrRedeemed(
    accessToken: access,
    refreshToken: _text(body, ['refresh_token', 'refreshToken']),
    idToken: idToken,
    subject: subject,
    email: email,
    displayName: name.isNotEmpty ? name : (email.isNotEmpty ? email : subject),
    expires: expiresAt ?? DateTime.now().toUtc().add(Duration(seconds: seconds)),
  );
}

/// Approves a QR challenge so another device can sign in.
Future<void> approveQrLogin(QrLoginLink link, String accessToken) async {
  final challenge = link.challenge;
  if (link.mode != 'approve' || challenge == null || challenge.isEmpty || accessToken.isEmpty) {
    throw const InvalidQrLogin();
  }
  await _jsonPost(link.core.resolve(qrApprovePath), {'challenge': challenge}, bearer: accessToken);
}

Json idTokenClaimsSafe(String token) {
  final parts = token.split('.');
  if (parts.length != 3) return {};
  try {
    final Object? value = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    return value is Json ? value : {};
  } on Exception {
    return {};
  }
}

Future<Json> _jsonPost(Uri url, Json body, {String? bearer}) async {
  if (url.scheme != 'https') throw const CoreSsoException(CoreFailure.failed, 'HTTPS required');
  final http = HttpClient();
  try {
    final request = await http.postUrl(url);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (bearer != null && bearer.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close().timeout(const Duration(seconds: 20));
    final text = await const Utf8Decoder(allowMalformed: true).bind(response).join();
    Json json = {};
    try {
      final Object? value = jsonDecode(text);
      if (value is Json) json = value;
    } on FormatException {
      json = {};
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CoreSsoException(
          response.statusCode == 401 || response.statusCode == 403 ? CoreFailure.denied : CoreFailure.failed,
          'QR request refused');
    }
    return json;
  } finally {
    http.close(force: true);
  }
}
