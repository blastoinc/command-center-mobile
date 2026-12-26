import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_localizations.dart';
import '../l10n/labels.dart';
import '../markdown/markdown_view.dart';
import '../models/control.dart';
import '../models/trust.dart';
import '../services/blasto_accounts.dart';
import '../services/blasto_url.dart';
import '../services/car_play_template_controller.dart';
import '../services/car_play_voice_controller.dart';
import '../services/control_plane_client.dart';
import '../services/core_callbacks.dart';
import '../services/core_sso.dart';
import '../services/guards.dart';
import '../services/qr_login.dart';
import '../services/session_manager.dart';
import '../services/theme_preference.dart';
import '../services/trust_client.dart';
import '../theme/blasto_theme.dart';
import 'account_sheet.dart';
import 'app_switcher_bar.dart';
import 'help_assistant_screen.dart';
import 'login_screen.dart';
import 'qr_scan_screen.dart';
import 'standards_screen.dart';
import 'theme_sheet.dart';
import 'trust_screen.dart';

class CalmHomeScreen extends StatefulWidget {
  final ControlPlaneClient client;
  final CoreCallbacks? callbacks;
  final ThemeController? theme;
  final BlastoUrlStore? urls;
  final BlastoAccountStore? accounts;
  const CalmHomeScreen(this.client, {this.callbacks, this.theme, this.urls, this.accounts, super.key});
  @override
  State<CalmHomeScreen> createState() => _CalmHomeScreenState();
}

class _CalmHomeScreenState extends State<CalmHomeScreen> with WidgetsBindingObserver {
  final input = TextEditingController();
  final url = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  late final urls = widget.urls ?? BlastoUrlStore();
  late final accounts = widget.accounts ?? BlastoAccountStore();
  bool addingAccount = false;
  Json? home;
  TrustClient? trust;
  int trustRevision = 0;
  bool failed = false;
  bool connectionFailed = false;
  int sequence = 0;
  CoreSignIn? attempt;
  bool coreBusy = false;
  String? coreStatus;
  DateTime? coreChecked;
  StreamSubscription<Uri>? links;
  late StreamSubscription<void> subscription;
  late Timer timer;
  ControlPlaneClient get client => widget.client;
  SessionManager get sessions => client.sessions;
  AppLocalizations get t => AppLocalizations.of(context)!;
  RbacGuard get guard => RbacGuard(Principal(home!['me']));
  List<AttentionItem> get items => rows(home?['attention']).map(AttentionItem.new).toList();
  Future<void> speak(String text) => platform.invokeMethod<void>('speak', text);
  Future<String> listen() async => await platform.invokeMethod<String>('listen', client.language) ?? '';

  Map<String, String> pauseTargets() {
    final me = home!['me'];
    return {
      'user': t.userScope,
      for (final store in strings(me['store_ids'])) 'store/$store': '${t.store} $store',
      for (final org in {...strings(me['org_ids']), if (me['org_id'] is String) me['org_id']})
        'org/$org': '${t.orgScope} $org',
      for (final bot in rows(home!['bots']))
        if (guard.allows(Permission.botsRead, bot))
          'bot/${bot['bot_id']}': '${t.botScope} ${bot['display_name']}',
    };
  }

  Future<Object?> handleCarPlay(MethodCall call) async {
    if (!sessions.carPlayConnected) return null;
    final generation = sessions.generation;
    final voice = CarPlayVoiceController(client, t, speak, listen);
    try {
      await sessions.requireSession(surface: 'carplay');
      if (!mounted || generation != sessions.generation) return null;
      if (home == null) throw SessionUnavailable();
      final car = CarPlayTemplateController(voice, items);
      final core = trust;
      final targets = core?.features.has('kill_switch') == true ? pauseTargets() : <String, String>{};
      final args = call.arguments;
      if (call.method == 'trustReview' || call.method == 'trustPause') {
        if (core == null || core.surface != 'carplay' || args is! Map || args['revision'] != trustRevision) {
          throw SessionUnavailable();
        }
      }
      switch (call.method) {
        case 'trustPause':
          final key = (args as Map)['id'];
          if (key is! String) throw SessionUnavailable();
          if (core == null || !targets.containsKey(key)) throw SessionUnavailable();
          final scope = key.split('/').first;
          await core.pause(scope, key == 'user' ? '' : key.substring(scope.length + 1));
          await voice.speak(t.paused);
        case 'trustReview':
          if (core == null) throw SessionUnavailable();
          await voice.reviewMessage(core);
        case 'templates':
          return {'labels': car.labels, 'revision': trustRevision,
            if (core?.features.spoken == true) 'review': t.reviewMessage,
            'pauses': [for (final target in targets.entries)
              {'id': target.key, 'title': '${t.pauseAll} · ${target.value}'}],
            'queue': car.queue.map((i) =>
              {'title': i.title, 'severity': t.label(i.severity), 'id': i.id}).toList()};
        case 'trigger':
          await car.activate(call.arguments as int);
        case 'read':
          final selected = car.queue.where((i) => i.id == call.arguments).firstOrNull;
          if (selected != null) await car.voice.read(selected);
      }
    } on TrustFailure catch (failure) {
      if (mounted && generation == sessions.generation) await speak(t.trustError(failure.code));
    } on Exception {
      if (!mounted || generation != sessions.generation) return null;
      // Replace stale urgent items even when the host has no usable session.
      if (call.method == 'templates') {
        return {'labels': CarPlayTemplateController(voice, []).labels, 'queue': []};
      }
      await speak(t.carplayUnavailable);
    }
    return null;
  }

  void changeSurface(bool connected) {
    attempt = null;
    sessions.setCarPlayConnected(connected);
    resetWorkspace();
  }

  /// Discards everything that belonged to the previous session.
  void resetWorkspace() {
    trust?.invalidate();
    trust = null;
    if (home != null) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      ScaffoldMessenger.of(context).clearSnackBars();
    }
    input.clear();
    setState(() {
      home = null;
      failed = false;
      connectionFailed = false;
    });
    refresh();
  }

  Future<bool> applyBlastoUrl() async {
    final typed = url.text.trim().isEmpty ? urls.prefill(current: client.origin) : url.text;
    if (typed.trim().isEmpty) {
      if (mounted) setState(() => coreStatus = t.coreUrlInvalid);
      return false;
    }
    try {
      final resolved = await resolveBlastoUrl(typed);
      client.useOrigin(resolved.commandCenter);
      final shown = displayBlastoUrl(typed);
      url.text = shown;
      await urls.save(shown);
      return true;
    } on InvalidBlastoUrl {
      if (mounted) setState(() => coreStatus = t.coreUrlInvalid);
      return false;
    } on Exception {
      if (mounted) {
        setState(() {
          connectionFailed = true;
          coreStatus = t.coreUnreachable;
        });
      }
      return false;
    }
  }

  /// Runs one step of Core sign-in and shows the status it returns.
  Future<void> runCore(Future<String?> Function() step) async {
    if (coreBusy) return;
    setState(() {
      coreBusy = true;
      coreStatus = null;
    });
    String? status;
    try {
      status = await step();
    } catch (e) {
      final denied = e is CoreSsoException && e.reason == CoreFailure.denied;
      if (mounted) {
        status = e is InvalidQrLogin ? t.coreQrInvalid : (denied ? t.coreDenied : t.coreFailed);
      }
    }
    if (!mounted) return;
    setState(() {
      coreBusy = false;
      coreStatus = status;
    });
  }

  Future<void> startCore() => runCore(() async {
    attempt = null;
    if (!await applyBlastoUrl()) return mounted ? (coreStatus ?? t.coreFailed) : null;
    try {
      if (!addingAccount) {
        await client.call('/home');
        if (mounted) resetWorkspace();
        return null;
      }
    } on SessionUnavailable {
      // No saved session. Continue with Blasto Core when the Worker offers it.
    } on Exception {
      if (mounted) {
        setState(() {
          connectionFailed = true;
          coreStatus = t.coreUnreachable;
        });
      }
      return mounted ? t.coreUnreachable : null;
    }
    if (!await coreEnabled(client.origin)) throw const CoreSsoException(CoreFailure.failed, 'sso off');
    final next = CoreSignIn(client.origin, await CoreProvider.find(client.origin));
    if (!mounted || sessions.carPlayConnected) return null;
    attempt = next;
    if (await openBrowser(next.authorizationUrl, auth: true)) return mounted ? t.coreContinue : null;
    attempt = null;
    throw const CoreSsoException(CoreFailure.failed, 'no browser');
  });

  Future<void> startPassword() => runCore(() async {
    attempt = null;
    if (!await applyBlastoUrl()) return mounted ? (coreStatus ?? t.coreFailed) : null;
    if (!await coreEnabled(client.origin)) throw const CoreSsoException(CoreFailure.failed, 'sso off');
    if (!mounted || sessions.carPlayConnected) return null;
    final next = CoreSignIn(client.origin, await CoreProvider.find(client.origin));
    await client.signIn(await next.password(email.text, password.text));
    TextInput.finishAutofillContext(shouldSave: true);
    password.clear();
    await rememberCore();
    addingAccount = false;
    if (mounted) resetWorkspace();
    return null;
  });

  Future<void> scanQrLink() => runCore(() async {
    final raw = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const QrScanScreen()));
    if (raw == null || raw.isEmpty) return null;
    final link = parseQrLogin(raw);
    if (link.mode != 'link') throw const InvalidQrLogin();
    final redeemed = await redeemQrLogin(link);
    final resolved = await resolveBlastoUrl(link.core.origin);
    client.useOrigin(resolved.commandCenter);
    url.text = displayBlastoUrl(link.core);
    await urls.save(url.text);
    final session = CoreSession.restore(
      server: resolved.commandCenter.origin,
      provider: await CoreProvider.find(resolved.commandCenter),
      accessToken: redeemed.accessToken,
      idToken: redeemed.idToken,
      subject: redeemed.subject,
      refreshToken: redeemed.refreshToken.isEmpty ? null : redeemed.refreshToken,
      expires: redeemed.expires,
    );
    await client.signIn(session);
    final existing = accounts.data.accounts.where((account) => account.id == redeemed.subject).firstOrNull;
    await accounts.rememberAccount(BlastoAccount(
      id: redeemed.subject,
      blastoUrl: url.text,
      email: redeemed.email,
      displayName: redeemed.displayName,
      accessToken: redeemed.accessToken,
      refreshToken: redeemed.refreshToken,
      idToken: redeemed.idToken,
      expiresAt: redeemed.expires.toUtc().toIso8601String(),
      addedAt: existing?.addedAt ?? DateTime.now().toUtc().toIso8601String(),
    ));
    sessions.accounts = accounts;
    addingAccount = false;
    if (mounted) resetWorkspace();
    return null;
  });

  Future<void> rememberCore() async {
    final core = sessions.core;
    if (core == null) return;
    final saved = urls.saved.trim();
    var blastoUrl = client.origin.origin;
    try {
      if (saved.isNotEmpty) blastoUrl = normalizeBlastoUrl(saved).origin;
    } on InvalidBlastoUrl {
      // Keep the resolved Command Center origin.
    }
    await accounts.remember(core, blastoUrl);
    sessions.accounts = accounts;
  }

  Future<void> finishCore(Uri link) async {
    final current = attempt;
    if (current == null) return;
    await runCore(() async {
      // A link for another attempt fails here and leaves this one open.
      final code = current.codeFrom(link);
      attempt = null;
      await client.signIn(await current.exchange(code));
      await rememberCore();
      addingAccount = false;
      if (mounted) resetWorkspace();
      return null;
    });
  }

  Future<bool> openBrowser(Uri url, {bool auth = false}) async {
    try {
      if (auth) {
        final started = await platform.invokeMethod<bool>('openAuthSession', '$url');
        if (started != null) return started;
      }
      return await platform.invokeMethod<bool>('openUrl', '$url') ?? false;
    } on Exception {
      return false;
    }
  }

  Uri? coreTrustUrl() {
    for (final app in client.switcher.apps) {
      if (app.id == 'core') return app.web;
    }
    final issuer = sessions.core?.provider.issuer;
    return issuer == null ? null : Uri.tryParse(issuer);
  }

  String reviewText(Json challenge) {
    final lines = <String>[];
    final impact = challenge['impact'];
    if (impact is Map) {
      final action = impact['action'];
      final name = impact['name'];
      if (action is String) lines.add('${t.label(action)} ${name ?? ''}'.trim());
    }
    final scope = challenge['scope'];
    if (scope is Map) {
      final stores = strings(scope['store_ids'] ?? scope['stores']);
      final teams = strings(scope['team_ids'] ?? scope['teams']);
      if (stores.isNotEmpty) lines.add('${t.store}: ${stores.join(', ')}');
      if (teams.isNotEmpty) lines.add('${t.team}: ${teams.join(', ')}');
    }
    return lines.isEmpty ? t.review : lines.join('\n');
  }

  Future<void> openAccounts() async {
    await accounts.sync();
    if (!mounted) return;
    final action = await showAccountSheet(context, accounts.data);
    if (action == null || !mounted) return;
    if (action == 'add') {
      setState(() {
        addingAccount = true;
        home = null;
        failed = true;
        connectionFailed = false;
        coreStatus = null;
      });
      return;
    }
    if (action.startsWith('switch:')) {
      await switchAccount(action.substring(7));
      return;
    }
    if (action == 'scanQr') {
      await scanQrApprove();
      return;
    }
    if (action == 'signOut') await signOut();
  }

  Future<void> scanQrApprove() async {
    final raw = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const QrScanScreen()));
    if (raw == null || raw.isEmpty || !mounted) return;
    try {
      final link = parseQrLogin(raw);
      if (link.mode != 'approve') throw const InvalidQrLogin();
      final approved = await showModalBottomSheet<bool>(
        context: context,
        builder: (ctx) {
          final labels = AppLocalizations.of(ctx)!;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
                Text(labels.coreQrApprove, style: Theme.of(ctx).textTheme.titleMedium, textAlign: TextAlign.center),
                Text(labels.coreQrApproveHelp(link.host), textAlign: TextAlign.center),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(labels.confirm)),
                ),
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(labels.cancel)),
              ]),
            ),
          );
        },
      );
      if (approved != true) return;
      final token = sessions.core?.accessToken ?? accounts.active?.accessToken ?? '';
      await approveQrLogin(link, token);
    } on Exception {
      if (mounted) message(t.coreQrInvalid);
    }
  }

  Future<void> switchAccount(String id) async {
    await accounts.save(accounts.data.activate(id));
    final restored = await accounts.restoreActive(client);
    if (restored == null) {
      if (mounted) message(t.coreFailed);
      return;
    }
    try {
      await client.signIn(restored);
    } on Exception {
      if (mounted) message(t.coreFailed);
      return;
    }
    addingAccount = false;
    resetWorkspace();
  }

  Future<void> signOut() async {
    final core = sessions.core;
    final approved = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(t.coreSignOutAccount),
      content: Text(t.coreSignOutHelp),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t.cancel)),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(t.confirm)),
      ],
    ));
    if (approved != true || !mounted || core == null || !identical(core, sessions.core)) return;
    final current = accounts.active?.id ?? core.subject;
    final remaining = accounts.data.remove(current);
    await accounts.save(remaining);
    if (remaining.active != null) {
      await switchAccount(remaining.active!.id);
      if (sessions.core != null && sessions.core!.subject == current) {
        await sessions.dropLocal();
        resetWorkspace();
        if (mounted) message(t.coreFailed);
      }
      return;
    }
    final done = sessions.signOut();
    resetWorkspace();
    if (await done || await openBrowser(core.logoutUrl)) return;
    if (mounted) message(t.coreSignOutFailed);
  }

  Future<void> restoreShared() async {
    if (sessions.carPlayConnected) return;
    sessions.accounts = accounts;
    await accounts.sync();
    try {
      final existing = await platform.invokeMethod<String>('coreSession');
      if (existing != null && existing.isNotEmpty) return;
    } on Exception {
      // Hosts without a saved Core session continue with the shared store.
    }
    if (accounts.active == null) return;
    final restored = await accounts.restoreActive(client);
    if (restored == null) return;
    try {
      await client.signIn(restored);
    } on Exception {
      // The Worker refused the saved account. The login card stays available.
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    client.switcher.addListener(switcherChanged);
    links = widget.callbacks?.links.listen(finishCore);
    subscription = client.changes().listen((_) => refresh());
    timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    platform.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'carplayConnected':
          changeSurface(true);
        case 'carplayDisconnected':
          changeSurface(false);
        case 'trustReview':
        case 'trustPause':
        case 'templates':
        case 'trigger':
        case 'read':
          return handleCarPlay(call);
        case 'notification':
          final item = items.where((i) => i.id == call.arguments).firstOrNull;
          if (item != null) await inspect(item);
      }
      return null;
    });
    url.text = urls.prefill(current: client.origin);
    if (widget.urls == null) {
      urls.load().then((_) {
        if (mounted && url.text.isEmpty) url.text = urls.prefill(current: client.origin);
      });
    }
    restoreShared().whenComplete(() {
      if (mounted) refresh();
    });
  }

  void switcherChanged() {
    if (client.switcher.suspended && home != null) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !sessions.carPlayConnected) {
      unawaited(client.switcher.refresh(resumed: true));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    client.language = Localizations.localeOf(context).languageCode;
  }

  @override
  void dispose() {
    platform.setMethodCallHandler(null);
    timer.cancel();
    subscription.cancel();
    links?.cancel();
    input.dispose();
    url.dispose();
    email.dispose();
    password.dispose();
    trust?.invalidate();
    WidgetsBinding.instance.removeObserver(this);
    client.switcher.removeListener(switcherChanged);
    client.close();
    super.dispose();
  }

  Future<void> refresh() async {
    final id = ++sequence;
    Json? result;
    var signedOut = false;
    var unreachable = false;
    if (!client.hasOrigin) {
      signedOut = true;
    } else {
      try {
        result = await client.call('/home');
      } on SessionUnavailable {
        if (!mounted || id != sequence) return;
        client.switcher.clear(suspended: client.switcher.suspended);
        signedOut = true;
      } on Exception {
        result = null;
        unreachable = true;
      }
    }
    if (!mounted || id != sequence) return;
    if (home != null && (result == null ||
        jsonEncode(home!['me']) != jsonEncode(result['me']) ||
        jsonEncode(home!['modules']) != jsonEncode(result['modules']))) {
      trust?.invalidate();
      trust = null;
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    setState(() {
      home = result;
      failed = result == null;
      connectionFailed = unreachable;
      if (result != null) coreStatus = null;
      if (unreachable) coreStatus = t.coreUnreachable;
    });
    if (result == null) {
      if (signedOut) coreChecked = DateTime.now();
    } else {
      if (!sessions.carPlayConnected) {
        final entitlements = result['entitlements'];
        final revision = result['entitlements_revision'] ?? result['entitlement_revision'] ??
            (entitlements is Json ? entitlements['revision'] : null);
        client.switcher.bind(jsonEncode([result['tenant_id'], result['user_sub'], result['me'], result['modules']]),
            revision: revision is int ? revision : null);
        final theme = widget.theme;
        if (theme != null) unawaited(theme.pull(client));
      }
      TrustClient? next;
      try {
        next = await TrustClient.discover(client);
      } catch (_) {
        // Optional Core discovery must not disable the Worker.
      }
      if (!mounted || id != sequence) return;
      final unchanged = trust?.matches(next) ?? (next == null);
      if (!unchanged) {
        trustRevision++;
        if (trust != null) {
          trust!.invalidate();
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
        setState(() => trust = next);
      }
    }
    try {
      await platform.invokeMethod<void>('attention', {'items': items.map((i) => i.data).toList(), 'open': t.open});
    } on MissingPluginException {
      // Widget hosts have no native notification surface.
    } on PlatformException {
      if (mounted) message(t.invalid);
    }
  }

  void message(String text, [String? undo]) {
    if (!mounted) return;
    final generation = sessions.generation;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text),
      action: undo == null ? null : SnackBarAction(label: t.undo, onPressed: () {
        if (generation == sessions.generation) post('/undo', {'id': undo});
      })));
  }

  Future<void> showReply(String text, [String? undo]) async {
    if (!mounted) return;
    final generation = sessions.generation;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(t.chief, style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.6),
                child: SingleChildScrollView(child: MarkdownView(text)),
              ),
              if (undo != null)
                TextButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    if (generation == sessions.generation) post('/undo', {'id': undo});
                  },
                  child: Text(t.undo),
                ),
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t.close)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> post(String path, Json body) async {
    final generation = sessions.generation;
    try {
      final result = await client.call(path, body: body);
      if (!mounted || generation != sessions.generation) return;
      final Json? challenge = result['confirmation'];
      if (challenge != null) {
        if (sessions.carPlayConnected) {
          message(t.parked);
          return;
        }
        final approved = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: Text(t.review),
          content: SingleChildScrollView(child: Text(reviewText(challenge))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t.cancel)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(t.confirm)),
          ],
        ));
        if (approved == true && mounted && generation == sessions.generation) {
          await post('/confirm', {'id': challenge['id']});
        }
        return;
      }
      if (path == '/chief-of-staff/turn' && result['text'] is String) {
        await showReply(result['text'] as String, result['undo'] is String ? result['undo'] as String : null);
      } else {
        message(result['text'] ?? t.saved, result['undo']);
      }
      await refresh();
    } catch (_) {
      if (mounted) message(t.invalid);
    }
  }

  bool canApprove(AttentionItem i) => i.reason == 'needs_approval' &&
      guard.allows(Permission.approve) && guard.allows(Permission.act);

  Future<void> inspect(AttentionItem i) async {
    final generation = sessions.generation;
    final b = rows(home!['bots']).where((b) => b['bot_id'] == i.data['bot_id']).firstOrNull;
    final choices = <String, String>{
      if (canApprove(i)) ...{'approve': t.approve, 'reject': t.reject},
      if (guard.allows(Permission.act) && i.reason == 'parked') 'review': t.review,
      if (guard.allows(Permission.act) && guard.allows(Permission.remediate) && i.reason == 'hard_drift')
        'remediate': t.remediate,
      if (guard.allows(Permission.act) && guard.allows(Permission.direct) && ['blocked','error'].contains(i.reason))
        'resolve': t.resolve,
      if (i.data['rank'] != 0) 'desk': t.desk,
    };
    final action = await showModalBottomSheet<String>(context: context, builder: (ctx) =>
      SafeArea(child: ListView(shrinkWrap: true, children: [
        ListTile(title: Text(i.title), subtitle: MarkdownView(
            '${b?['blocker_summary'] ?? b?['current_objective'] ?? t.label(i.reason)}',
            style: Theme.of(context).textTheme.bodyMedium)),
        for (final entry in choices.entries)
          ListTile(title: Text(entry.value), onTap: () => Navigator.pop(ctx, entry.key)),
      ])));
    if (action == null || !mounted || generation != sessions.generation) return;
    if (action == 'desk') return post('/handoff/desk', {'id': i.id});
    await post('/attention/${i.id}/resolve', {'action': action});
  }

  Future<void> talk() async {
    final generation = sessions.generation;
    try {
      final prompt = await listen();
      if (prompt.isNotEmpty && mounted && generation == sessions.generation) {
        await post('/chief-of-staff/turn', {'prompt': prompt, 'voice': true});
      }
    } on Exception {
      if (mounted) message(t.invalid);
    }
  }

  Widget signedOut() {
    final status = coreStatus ?? (sessions.coreEnded ? t.coreEnded : null);
    final showRetry = connectionFailed || status != null;
    Future<void> retry() async {
      coreChecked = null;
      if (mounted) {
        setState(() {
          connectionFailed = false;
          coreStatus = null;
        });
      }
      if (!sessions.carPlayConnected && url.text.trim().isNotEmpty) {
        if (!await applyBlastoUrl()) return;
      }
      await refresh();
    }

    if (sessions.carPlayConnected) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(t.carplayUnavailable, textAlign: TextAlign.center),
          if (showRetry) TextButton(onPressed: retry, child: Text(t.retry)),
        ]),
      );
    }
    return LoginCard(
      url: url,
      email: email,
      password: password,
      status: status,
      busy: coreBusy,
      showRetry: showRetry,
      onSignIn: startCore,
      onPasswordSignIn: startPassword,
      onScanQr: scanQrLink,
      onRetry: retry,
      onCancel: addingAccount && sessions.core != null
          ? () => setState(() {
                addingAccount = false;
                failed = false;
                refresh();
              })
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = home;
    final generation = sessions.generation;
    final help = IconButton(
      icon: const Icon(Icons.help_outline),
      tooltip: t.help,
      onPressed: () => Navigator.push(context,
          MaterialPageRoute<void>(builder: (_) => const HelpAssistantScreen())),
    );
    final theme = widget.theme;
    final appearance = theme == null ? null : IconButton(
      icon: const Icon(Icons.brightness_6_outlined),
      tooltip: t.appearance,
      onPressed: () => showThemeSheet(context, theme, client: client, onSaved: message),
    );
    final account = [
      if (appearance != null) appearance,
      if (sessions.core != null)
        IconButton(icon: const Icon(Icons.account_circle_outlined), tooltip: t.coreAccounts, onPressed: openAccounts),
    ];
    AppBar bar(List<Widget> actions) => sessions.carPlayConnected
        ? AppBar(title: const Text('Command Center Mobile'), actions: actions)
        : switcherBar(context, client.switcher, actions, enabled: h != null);
    if (client.switcher.suspended) {
      return Scaffold(appBar: bar(account), body: Center(child: Padding(
        padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(t.licenseSuspended),
          TextButton(onPressed: refresh, child: Text(t.retry)),
        ]),
      )));
    }
    if (h == null) {
      return Scaffold(
        appBar: bar([help, ...account]),
        body: Center(child: addingAccount || failed || !client.hasOrigin ? signedOut() : Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 120, child: BrandRule()),
          const SizedBox(height: 16),
          const CircularProgressIndicator(),
        ])),
      );
    }
    final core = trust;
    final modules = Entitlements(h['modules']);
    final bots = rows(h['bots']).where((b) => guard.allows(Permission.botsRead, b));
    final activated = strings(h['activated']);
    return Scaffold(
      appBar: bar([
        if (modules.chief) IconButton(icon: const Icon(Icons.history), tooltip: t.history, onPressed: () =>
          showModalBottomSheet<void>(context: context, builder: (_) => ListView(children: [
            for (final turn in rows(h['history'])) ListTile(
              title: Text('${turn['prompt'] ?? ''}'),
              subtitle: MarkdownView('${turn['text'] ?? ''}', style: Theme.of(context).textTheme.bodyMedium),
              trailing: turn['undo'] == null ? null : TextButton(
                onPressed: () {
                  if (generation == sessions.generation) post('/undo', {'id': turn['undo']});
                }, child: Text(t.undo))),
          ]))),
        help,
        ...account,
      ]),
      body: SafeArea(child: RefreshIndicator(onRefresh: refresh, child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (modules.chief && guard.allows(Permission.tier0))
            TextField(controller: input, decoration: InputDecoration(hintText: t.ask,
              prefixIcon: IconButton(tooltip: t.voice, icon: const Icon(Icons.mic), onPressed: talk),
              suffixIcon: IconButton(tooltip: t.send, icon: const Icon(Icons.send), onPressed: () {
                post('/chief-of-staff/turn', {'prompt': input.text});
                input.clear();
              }))),
          if (activated.isNotEmpty) Card(child: ListTile(title: Text('${t.activated} · ${activated.map(t.label).join(', ')}'),
            trailing: IconButton(tooltip: t.dismiss, icon: const Icon(Icons.close),
              onPressed: () => post('/entitlements/dismiss', {})))),
          if ((h['warnings'] as List).isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 8),
                child: StatusPill('${t.usage} · ${h['warnings'].last}%', tone: 'warning')),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (core != null && core.surface == 'mobile')
              ActionChip(avatar: const Icon(Icons.shield_outlined), label: Text(t.trustTitle),
                onPressed: () => Navigator.push(context, MaterialPageRoute<void>(
                  builder: (_) => TrustScreen(core, coreUrl: coreTrustUrl(), openCore: openBrowser)))),
            if (modules.bots) ActionChip(label: Text('${t.bots} · ${bots.length}'), onPressed: () =>
              showModalBottomSheet<void>(context: context, builder: (_) => ListView(children: [
                for (final b in bots) ListTile(title: Text(b['display_name']),
                  subtitle: MarkdownView('${b['current_objective'] ?? ''}',
                      style: Theme.of(context).textTheme.bodyMedium),
                  trailing: StatusPill(t.label(b['status']), tone: '${b['status']}')),
              ]))),
            for (final product in modules.standards)
              ActionChip(label: Text('${t.label(product)} · ${h['summary'][product]['hard_drift']} ${t.drift}'),
                onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) =>
                  StandardsScreen(rows(h['standards']).where((r) => r['product'] == product &&
                    guard.allows(Permission.standards, r)).toList(),
                    (id) => post('/handoff/desk', {'standard_id': id}))))),
          ]),
          if (guard.allows(Permission.read)) ...[
            Padding(padding: const EdgeInsets.only(top: 16, bottom: 8),
                child: Text(t.attention, style: Theme.of(context).textTheme.titleLarge)),
            if (items.isEmpty) Card(child: ListTile(
                leading: Icon(Icons.check_circle_outline, color: BlastoColors.of(context).success.text),
                title: Text(t.clear))),
            for (final i in items) Dismissible(
              key: ValueKey(i.id),
              direction: canApprove(i) ? DismissDirection.horizontal : DismissDirection.none,
              background: Align(alignment: Alignment.centerLeft, child: StatusPill(t.approve, tone: 'success')),
              secondaryBackground: Align(alignment: Alignment.centerRight, child: StatusPill(t.reject, tone: 'danger')),
              confirmDismiss: (direction) async {
                await post('/attention/${i.id}/resolve', {'action': direction == DismissDirection.startToEnd ? 'approve' : 'reject'});
                return false;
              },
              child: Card(child: ListTile(title: Text(i.title),
                subtitle: Padding(padding: const EdgeInsets.only(top: 6),
                    child: StatusPill(t.label(i.reason), tone: i.reason)),
                trailing: const Icon(Icons.chevron_right), onTap: () => inspect(i))),
            ),
          ],
        ],
      ))),
    );
  }
}
