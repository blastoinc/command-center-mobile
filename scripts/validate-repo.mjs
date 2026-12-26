import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

process.chdir(fileURLToPath(new URL('../', import.meta.url)));
const read = file => readFileSync(file, 'utf8');
function json(file) {
  try {
    return JSON.parse(read(file));
  } catch (error) {
    throw new Error(file + ' is invalid', { cause: error });
  }
}

const banned = ['blasto' + '333', 'fore' + 'man'];
const unofficial = /Command Center (Desktop|App|iOS|Android|CarPlay)\b|Blasto Command Center (Web|Mobile|Desktop)\b/i;
const ignored = new Set(['.git', '.dart_tool', '.gradle', 'node_modules', 'build', 'dist', 'coverage', 'Pods', 'ephemeral']);
function scan(dir) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    if (entry.isSymbolicLink() || ignored.has(entry.name)) continue;
    const file = dir + '/' + entry.name;
    if (entry.isDirectory()) {
      scan(file);
      continue;
    }
    if (/\.(json|blastospec|arb)$/i.test(file)) json(file);
    if (!/\.(json|blastospec|arb|md|m?js|tsx?|dart|ya?ml|xml|plist|strings|kts?|swift|pbxproj|xcconfig|storyboard|properties|toml|gitignore)$/i.test(file)) continue;
    const source = read(file);
    assert(!banned.some(name => source.toLowerCase().includes(name)), file + ' contains retired branding');
    assert.doesNotMatch(source, unofficial, file + ' contains an unofficial product name');
    assert(!source.includes('\u2014'), file + ' contains an em dash');
  }
}
scan('.');

const service = json('spec/service.blastospec');
const i18n = json('spec/i18n.blastospec');
for (const [kind, spec] of Object.entries({ service, i18n })) {
  assert.equal(spec.schema, 'blasto.' + kind + '.v5');
  assert.equal(spec.version, 5);
  assert.equal(spec.repository, 'blastoinc/command-center-mobile');
}
assert.equal(service.id, 'command-center-mobile');
assert.equal(service.name, 'Command Center Mobile');
assert.equal(service.surfaces.mobile.name, service.name);
assert.deepEqual(service.surfaces.mobile.platforms, ['iOS', 'Android', 'CarPlay']);
const pubspec = read('pubspec.yaml');
assert.match(pubspec, /^name: command_center_mobile$/m);
assert.match(read('ios/Runner/Info.plist'), /<key>CFBundleDisplayName<\/key>\s*<string>Command Center Mobile<\/string>/);
assert.match(read('android/app/src/main/AndroidManifest.xml'), /<application\b[^>]*\bandroid:label="Command Center Mobile"/);
assert.match(read('android/app/src/main/AndroidManifest.xml'), /android.permission.CAMERA/);
assert.match(read('ios/Runner/Info.plist'), /NSCameraUsageDescription/);
assert.match(read('lib/main.dart'), /\btitle:\s*'Command Center Mobile'/);

assert(service.capabilities.includes('help-assistant'));
const home = read('lib/screens/calm_home_screen.dart');
const help = read('lib/screens/help_assistant_screen.dart');
assert.match(home, /tooltip:\s*t\.help\b/);
assert.match(home, /Navigator\.push\([^;]*\bHelpAssistantScreen\(/);
assert.match(help, /loadString\('docs\/\$language\.md'\)/);
for (const language of ['en', 'es']) {
  const file = 'docs/' + language + '.md';
  assert.match(read(file), /^## .+\r?\n\r?\n\S/m, 'Missing help content in ' + file);
  assert(pubspec.includes('    - ' + file), 'Missing help asset ' + file);
  assert.equal(json('lib/l10n/app_' + language + '.arb').help, json('locales/' + language + '.json').help);
  const descriptions = read('ios/Runner/' + language + '.lproj/InfoPlist.strings');
  assert.match(descriptions, /"NSMicrophoneUsageDescription"\s*=\s*"[^"]+";/);
  assert.match(descriptions, /"NSSpeechRecognitionUsageDescription"\s*=\s*"[^"]+";/);
  assert.match(descriptions, /"NSCameraUsageDescription"\s*=\s*"[^"]+";/);
}

const android = read('android/app/src/main/kotlin/dev/blasto/command/center/MainActivity.kt');
const delegate = read('ios/Runner/AppDelegate.swift');
const scene = read('ios/Runner/CommandCenter.swift');
const sessions = read('lib/services/session_manager.dart');
const client = read('lib/services/control_plane_client.dart');
for (const suffix of ['', '.carplay']) {
  assert(delegate.includes('"dev.blasto.command.center.session' + suffix + '"'));
}
assert.match(scene, /case "session": reply\(session\(false\)\)/);
assert.match(scene, /case "carplaySession": reply\(session\(true\)\)/);
assert.match(android, /"session"\s*->.*getString\("session", null\)/);
assert.match(android, /"carplaySession"\s*->.*getString\("session_carplay", null\)/);
for (const event of ['carplayConnected', 'carplayDisconnected']) {
  assert(scene.includes('invokeMethod("' + event + '"'));
  assert(home.includes("case '" + event + "'"));
}
assert.match(sessions, /invokeMethod<String>\('carplaySession'\)/);
assert.match(sessions, /binding\['surface'\] != 'carplay'\)\s*{\s*throw SessionUnavailable/);
assert.match(sessions, /token == mobile\?\.trim\(\)\) throw SessionUnavailable/);
assert.match(home, /requireSession\(surface: 'carplay'\)/);
assert.match(client, /sessions\.requireSession\(surface: surface\)/);
assert(client.includes("_open('/sync/stream', session)"));
assert(client.includes("request.headers.set('X-Surface', session.surface)"));
assert.match(client, /request\.followRedirects = false/);
assert.match(client, /origin\.scheme != 'https'/);
assert.match(home, /invokeMethod<void>\('speak', text\)/);
assert.match(android, /"speak"\s*->/);
assert.match(android, /\bTextToSpeech\(/);
assert.match(android, /override fun onDone\(/);
assert.match(android, /override fun onDestroy\(\)[^}]*\.shutdown\(\)/);

const model = read('lib/models/control.dart');
assert.equal(service.ai.model_id, 'astra-6.3-ultra');
assert.equal(service.ai.fallback, false);
assert(model.includes("static const model = 'astra-6.3-ultra'"), 'Unexpected Astra model in control.dart');
const permissions = [...model.matchAll(/\w+\('(\w+:\w+)'\)/g)].map(match => match[1]);
assert.deepEqual([...service.rbac.permissions].sort(), permissions.sort());
assert.deepEqual(service.rbac.roles, ['owner', 'admin', 'store_manager', 'team_lead', 'operator', 'viewer']);
assert.equal(service.standards.deterministic, true);
assert.equal(service.standards.versioned, true);
assert.deepEqual(service.standards.products, ['vibe', 'pulse']);
for (const op of service.standards.operators) {
  assert(model.includes("'" + op + "' =>"), 'Missing condition operator ' + op);
}

assert.equal(service.api.contract, 'contracts/api-v1.json');
const api = json(service.api.contract);
assert.equal(api.repository, 'blastoinc/command-center');
assert.equal(service.api.repository, api.repository);
assert.equal(api.version, 'v1');
assert.equal(service.api.version, api.version);
assert.match(client, /static const apiVersion = 'v1';/);
assert.equal(api.transport, 'HTTPS');
assert.match(api.requiredHeaders.Authorization, /^Bearer .+$/);
assert.deepEqual(api.requiredHeaders['X-Surface'], ['mobile', 'carplay']);
assert.deepEqual(service.api.sessionSurfaces, api.requiredHeaders['X-Surface']);
for (const note of [api.sessionSurface, read('README.md')]) {
  assert.match(note, /server binds [^.]*session[^.]*mobile[^.]*carplay/i);
  assert.match(note, /rejects unbound sessions with HTTP 403/i);
  assert.match(note, /ignores `?X-Surface|X-Surface is ignored/i);
  assert.match(note, /fails? closed/i);
}
assert.deepEqual(api.requiredHeaders['Accept-Language'], ['en', 'es']);
assert.equal(api.sse.method, 'GET');
assert.equal(api.sse.path, '/api/sync/stream');
assert.equal(api.sse.contentType, 'text/event-stream');
assert.equal(api.sse.format, 'data: {"refresh":true}\n\n');
assert.deepEqual(api.routes, service.routes);
assert.equal(new Set(api.routes).size, api.routes.length, 'Duplicate API route');
for (const route of api.routes) assert.match(route, /^(GET|PATCH|POST|PUT) \/api\/[\w:/-]+$/);
assert.deepEqual(api.app_switcher, service.app_switcher);
for (const route of [
  'GET /api/home', 'GET /api/health', 'GET /api/capabilities', 'GET /api/rbac/me',
  'GET /api/bots', 'GET /api/standards', 'GET /api/audit', 'GET /api/sync/stream',
  'GET /api/attention', 'GET /api/entitlements', 'GET /api/app-switcher',
  'GET /api/profile/theme', 'PUT /api/profile/theme',
]) {
  assert(api.routes.includes(route), 'Missing route ' + route);
}
assert(api.routes.includes('POST ' + service.ai.gateway));

assert.equal(i18n.keyParity, true);
assert.equal(i18n.placeholderParity, true);
assert.deepEqual(i18n.locales, ['en-US', 'es-ES']);
assert.equal(i18n.defaultLocale, 'en-US');
assert.equal(i18n.register['es-ES'], 'usted');
assert.deepEqual(i18n.catalogs, ['locales', 'lib/l10n']);

const keys = catalog => Object.keys(catalog).filter(key => !key.startsWith('@')).sort();
function placeholders(value) {
  const matches = value.matchAll(/\{+\s*([A-Za-z_]\w*)\s*[,}]|%\d*\$?[sdif]/g);
  return [...matches].map(match => match[1] || match[0]).sort();
}
function parity(en, es) {
  const names = keys(en);
  assert(names.length > 0);
  assert.deepEqual(names, keys(es));
  for (const key of names) {
    for (const catalog of [en, es]) {
      assert(typeof catalog[key] === 'string' && catalog[key].trim(), 'Empty translation for ' + key);
    }
    assert.deepEqual(placeholders(en[key]), placeholders(es[key]), key);
    const metadata = catalog => Object.keys(catalog['@' + key]?.placeholders ?? {}).sort();
    assert.deepEqual(metadata(en), metadata(es), key);
    assert.doesNotMatch(es[key], /(?<!\p{L})(tú|tu|tus|haz|puedes|tienes|elige|revisa|confirma tú)(?!\p{L})/iu, key);
  }
  return names.length;
}
const shared = parity(json('locales/en.json'), json('locales/es.json'));
const mobile = parity(json('lib/l10n/app_en.arb'), json('lib/l10n/app_es.arb'));
const trust = service.trust_guardrails;
assert(service.capabilities.includes('trust_guardrails'));
assert.equal(trust.repository, 'blastoinc/core');
assert.equal(trust.optional, true);
assert.equal(trust.discovery, 'GET /api/capabilities');
assert.equal(trust.path, 'capabilities.trust_guardrails');
assert.equal(trust.api_version, 'v1');
assert.equal(trust.base, '/api/trust');
assert.deepEqual(trust.carplay.spoken_carplay, ['message.send']);
assert.equal(trust.carplay.spoken_confirmation, true);
assert.equal(trust.carplay.resume, false);
const features = read('lib/models/trust.dart');
const consumer = read('lib/services/trust_client.dart');
for (const [flag, routes] of Object.entries(trust.features)) {
  assert(features.includes("'" + flag + "'"), 'Missing discovery flag ' + flag);
  if (flag === 'risk_tiers') continue;
  for (const route of routes) {
    assert.match(route, /^(GET|POST|PUT) \/[\w:/-]+$/);
    const path = route.split(' ')[1].split('/:id')[0];
    assert(consumer.includes(path), 'Missing Core route ' + path);
  }
}
const { sso } = service;
assert(service.capabilities.includes('core-sso'));
for (const [key, value] of Object.entries(api.sso)) assert.deepEqual(sso[key], value, 'sso.' + key);
assert.equal(sso.optional, true);
assert.equal(sso.codeChallengeMethod, 'S256');
assert.equal(sso.surface, 'mobile');
assert.match(sso.redirectUri, /^blasto-[a-z-]{1,40}:\/\/auth\/callback$/);
const core = read('lib/services/core_sso.dart');
for (const value of [sso.clientId, sso.redirectUri, sso.scope, sso.login, sso.surface, ...sso.status]) {
  assert(core.includes("'" + value + "'"), 'Core sign-in does not use ' + value);
}
assert(core.includes(sso.discovery));
assert.match(core, /request\.followRedirects = false/);
const scheme = sso.redirectUri.split(':')[0];
assert(read('ios/Runner/Info.plist').includes('<key>CFBundleURLSchemes</key><array><string>' + scheme + '</string></array>'));
assert(read('android/app/src/main/AndroidManifest.xml')
  .includes('android:scheme="' + scheme + '" android:host="auth" android:pathPrefix="/callback"'));
for (const method of ['coreSession', 'adoptCoreSession', 'saveCoreSession', 'clearSessions', 'openUrl']) {
  assert(sessions.includes("'" + method + "'") || home.includes("'" + method + "'"), 'Unused channel method ' + method);
  assert(android.includes('"' + method + '" ->'), 'Missing Android method ' + method);
  assert(scene.includes('case "' + method + '":'), 'Missing iOS method ' + method);
}
assert.match(sessions, /token == core\?\.accessToken\) throw SessionUnavailable/);

assert(service.capabilities.includes('theme-preference'));
assert.equal(service.theme.setting, 'theme_preference');
assert.deepEqual(service.theme.values, ['system', 'light', 'dark']);
assert.equal(service.theme.default, 'system');
assert.equal(service.theme.light, '06 Iridescent Horizon');
assert.equal(service.theme.dark, '03 Dusk Atelier');
assert.deepEqual(service.theme.profile, ['GET /api/profile/theme', 'PUT /api/profile/theme']);
const theme = read('lib/theme/blasto_theme.dart');
const themePref = read('lib/services/theme_preference.dart');
const main = read('lib/main.dart');
for (const token of ['F8F7FC', '7C3AED', 'FF785A', '141318', '0D9488', '34D399']) {
  assert(theme.toUpperCase().includes(token), 'Missing theme token ' + token);
}
assert.match(theme, /button = 11/);
assert.match(theme, /input = 10/);
assert.match(theme, /card = 16/);
assert.match(theme, /sheet = 20/);
assert.match(theme, /touch = 44/);
assert.match(themePref, /theme_preference/);
assert.match(themePref, /\/profile\/theme/);
assert.match(main, /themeMode: theme\.mode/);
assert.match(main, /blastoTheme\(Brightness\.light\)/);
assert.match(main, /blastoTheme\(Brightness\.dark\)/);
assert(android.includes('"themePreference"'));
assert(android.includes('"saveThemePreference"'));
assert(scene.includes('case "themePreference":'));
assert(scene.includes('case "saveThemePreference":'));
const legacy = ['086459', '282725', 'fffefa', 'ad4828', 'f29a75', '1f1e1d', 'f7f6f2', 'd9d9cf', '5b5c53'];
for (const file of ['lib/main.dart', 'lib/theme/blasto_theme.dart', 'lib/screens/app_switcher_bar.dart',
    'lib/screens/calm_home_screen.dart', 'lib/screens/theme_sheet.dart']) {
  const source = read(file).toLowerCase();
  for (const color of legacy) assert(!source.includes(color), file + ' still uses legacy color ' + color);
}

for (const language of ['en', 'es']) {
  const arb = json('lib/l10n/app_' + language + '.arb');
  const catalog = json('locales/' + language + '.json');
  for (const key of keys(arb)) {
    const sharedKey = key.replace(/[A-Z]/g, letter => '_' + letter.toLowerCase());
    if (sharedKey in catalog) assert.equal(arb[key], catalog[sharedKey], key);
  }
}

console.log('Validated v5 specs, names, JSON,', api.routes.length, 'v1 routes and EN/ES parity for',
  shared, 'shared and', mobile, 'mobile keys.');
