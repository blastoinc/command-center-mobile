import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../l10n/labels.dart';
import '../models/control.dart';
import '../models/trust.dart';
import '../services/trust_client.dart';
import '../theme/blasto_theme.dart';

class TrustScreen extends StatefulWidget {
  final TrustClient client;
  final AttentionItem? remediation;
  const TrustScreen(this.client, {this.remediation, super.key});

  @override
  State<TrustScreen> createState() => _TrustScreenState();
}

class _TrustScreenState extends State<TrustScreen> {
  TrustClient get api => widget.client;
  AppLocalizations get t => AppLocalizations.of(context)!;
  final fields = <String, TextEditingController>{};
  late final Timer timer;
  late String section = widget.remediation == null ? sections.keys.first : 'dry';
  bool busy = false;
  String? failure;

  List<Approval>? pending;
  List<Stop>? stops;
  List<Audit>? entries;
  Map<String, String> filters = {};
  String risk = '';
  DateTime? from, to;
  List<Policy>? policies;
  String capScope = 'user';
  String? loadedBot;
  Usage? usage;
  String stopScope = 'user';
  final scopes = <String>{};
  String? redacted;
  Decision? decision;
  List<Rule>? rules;
  List<BreakerAlert> alerts = [];

  Map<String, String> get sections {
    final f = api.features;
    return {
      if (f.has('kill_switch')) 'stops': t.stopsTitle,
      if (f.approvals) 'approvals': t.approvalsTitle,
      if (f.has('hard_caps')) 'caps': t.capsTitle,
      if (f.has('audit')) 'audit': t.audit,
      if (f.has('scoped_leases') || f.has('secret_redaction')) 'leases': t.connectorsTitle,
      if (f.has('dry_run')) 'dry': t.dryRun,
      if (f.has('circuit_breakers')) 'breakers': t.breakersTitle,
    };
  }

  @override
  void initState() {
    super.initState();
    final item = widget.remediation;
    controller('action').text = 'standards.remediate';
    controller('payload').text = jsonEncode(item == null
        ? {}
        : {
            'method': 'POST',
            'path': '/api/attention/${Uri.encodeComponent(item.id)}/resolve',
            'body': {'action': 'remediate'},
          });
    controller('dryBot').text = item?.data['bot_id'] ?? '';
    controller('ttl').text = '300';
    timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (section == 'breakers' || section == 'caps' || section == 'approvals') {
        run(load, silent: true);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) run(load);
    });
  }

  @override
  void dispose() {
    timer.cancel();
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  TextEditingController controller(String key) => fields.putIfAbsent(key, () => TextEditingController());
  String value(String key) => controller(key).text.trim();
  String date(DateTime time) => DateFormat.yMd(t.localeName).add_jm().format(time.toLocal());
  String number(num n) => (NumberFormat.decimalPattern(t.localeName)..maximumFractionDigits = 6).format(n);
  String pretty(Object? data) => const JsonEncoder.withIndent('  ').convert(data);

  Future<void> run(Future<void> Function() work, {bool silent = false, String? success}) async {
    if (busy || !api.active) return;
    setState(() {
      busy = true;
      if (!silent) failure = null;
    });
    try {
      await work();
      if (!mounted || !api.active) return;
      failure = null;
      if (success != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(success)));
      }
    } on TrustFailure catch (e) {
      if (!mounted || !api.active) return;
      failure = e.code;
      if (['unauthorized', 'forbidden', 'carplay_forbidden'].contains(e.code)) {
        pending = null;
        entries = null;
        stops = null;
        rules = null;
        alerts = [];
        api.clearGrants();
        decision = null;
        redacted = null;
        usage = null;
        policies = null;
        loadedBot = null;
      }
    } on FormatException {
      failure = 'invalid_request';
    } catch (_) {
      failure = 'invalid_response';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    switch (section) {
      case 'stops':
        stops = await api.stops();
      case 'approvals':
        pending = await api.approvals();
      case 'audit':
        entries = await api.audit(filters);
      case 'caps':
        if (policies == null) {
          policies = await api.policies();
          if (!mounted) return;
          populateCaps();
        }
        usage = await api.usage(loadedBot ?? '');
      case 'breakers':
        final result = await api.breakers();
        rules = result.rules;
        alerts = result.alerts;
    }
  }

  Widget field(String key, String label, {int lines = 1, bool numeric = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
            key: ValueKey(key),
            controller: controller(key),
            minLines: lines,
            maxLines: lines,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: section == 'dry' ? (_) => setState(() => decision = null) : null,
            readOnly: busy && section == 'dry',
            keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : null,
            decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
      );

  Widget choice(String selected, Map<String, String> values, void Function(String) change) =>
      DropdownButton<String>(
          value: selected,
          isExpanded: true,
          items: [
            for (final e in values.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: busy ? null : (key) => setState(() => change(key!)));

  Widget button(String label, Future<void> Function() work, {bool write = false, String? success}) =>
      OutlinedButton(
          onPressed: busy
              ? null
              : () => run(() async {
                    await work();
                    if (write && mounted && api.active) await load();
                  }, success: write ? t.saved : success),
          child: Text(label));

  Widget heading(String label) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 6),
      child: Text(label, style: Theme.of(context).textTheme.titleMedium));

  Widget card(List<Widget> children) => Card(
      child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)));

  @override
  Widget build(BuildContext context) {
    if (!api.active || api.surface != 'mobile') return const SizedBox.shrink();
    return Scaffold(
      appBar: AppBar(title: Text(t.trustTitle), actions: [
        if (section != 'dry' && section != 'leases')
          IconButton(
              tooltip: t.refreshTrust, icon: const Icon(Icons.refresh), onPressed: busy ? null : () => run(load)),
      ]),
      body: SafeArea(
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                choice(section, sections, (next) {
                  section = next;
                  run(load);
                }),
                if (busy) const LinearProgressIndicator(),
                if (failure != null)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 8),
                      child: StatusPill(t.trustError(failure!), tone: 'danger')),
                Expanded(
                    child: ListView(
                        key: ValueKey(section),
                        padding: const EdgeInsets.only(bottom: 24),
                        children: switch (section) {
                          'stops' => emergency(),
                          'approvals' => approvals(),
                          'caps' => limits(),
                          'audit' => audit(),
                          'leases' => connectors(),
                          'dry' => simulation(),
                          _ => breakers(),
                        })),
              ]))),
    );
  }

  List<Widget> emergency() => [
        choice(stopScope, {
          for (final k in ['user', 'bot', 'store', 'org']) k: t.trustLabel(k)
        }, (v) {
          stopScope = v;
          controller('target').clear();
        }),
        if (stopScope != 'user') field('target', t.targetId),
        FilledButton.icon(
            icon: const Icon(Icons.stop_circle_outlined),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: busy
                ? null
                : () => run(() async {
                      await api.pause(stopScope, value('target'));
                      await load();
                    }, success: t.paused),
            label: Text(t.pauseAll)),
        Text(t.stopHelp),
        heading(t.activeStops),
        if (stops?.isEmpty == true) Text(t.clear),
        for (final stop in stops ?? <Stop>[])
          card([
            Text('${t.trustLabel(stop.scope)} · ${stop.scope_id}'),
            if (stop.actor != null) Text(stop.actor!),
            if (stop.at != null) Text(date(stop.at!)),
            if (stop.reason != null) Text(stop.reason!),
            field('resume/${stop.id}', t.reason),
            button(t.resume, () => api.resume(stop, value('resume/${stop.id}')), write: true),
          ]),
      ];

  List<Widget> approvals() => [
        if (pending?.isEmpty == true) Text(t.clear),
        for (final approval in pending ?? <Approval>[])
          card([
            heading(approval.action),
            StatusPill('${t.riskTier} · ${t.trustLabel(approval.risk_tier)}',
                tone: approval.risk_tier == 'high_risk' ? 'danger' : 'queued'),
            Text('${t.actorLabel} · ${approval.actor ?? approval.user}'),
            Text('${t.surfaceLabel} · ${t.trustLabel(approval.context.surface ?? '')}'),
            Text(date(approval.created_at)),
            Text('${t.reason} · ${approval.reason ?? '-'}'),
            heading(t.redactedPreview),
            SelectableText(pretty(approval.preview)),
            Wrap(spacing: 8, children: [
              button(t.approve, () => api.decide(approval, approve: true), write: true),
              button(t.deny, () => api.decide(approval, approve: false), write: true),
            ]),
          ]),
      ];

  List<Widget> breakers() => [
        Text(t.breakerHelp),
        if (rules?.isEmpty == true) Text(t.clear),
        for (final rule in rules ?? <Rule>[])
          card([
            heading('${rule.bot_id} · ${rule.service}'),
            StatusPill('${rule.open ? t.breakerOpen : t.breakerClosed} · ${t.trustLabel(rule.signal)}',
                tone: rule.open ? 'danger' : 'success'),
            Text('${number(rule.threshold)} / ${number(rule.window_seconds)} ${t.seconds}'),
            if (rule.open) ...[
              field('reset/${rule.id}', t.reason),
              button(t.resetBreaker, () => api.reset(rule, value('reset/${rule.id}')), write: true),
            ],
          ]),
        heading(t.alerts),
        for (final alert in alerts)
          ListTile(
              leading: const Icon(Icons.warning_amber),
              title: Text('${t.label(alert.source)} · ${alert.bot_id} · ${alert.service}'),
              subtitle: Text('${t.trustLabel(alert.signal)} · ${date(alert.at)}')),
      ];

  List<Widget> simulation() => [
        Text(t.dryHelp),
        field('action', t.actionLabel),
        field('dryBot', t.botId),
        field('payload', t.payload, lines: 4),
        button(t.dryRun, () async {
          decision = null;
          final payload = jsonDecode(value('payload'));
          if (payload is! Wire || value('action').isEmpty) throw const TrustFailure('invalid_request');
          decision = await api.simulate(value('action'), payload, bot: value('dryBot'));
        }),
        if (decision case final d?)
          card([
            heading(d.action),
            StatusPill(t.trustLabel(d.decision), tone: d.decision == 'allow' ? 'success' : 'danger'),
            StatusPill(t.trustLabel(d.risk_tier),
                tone: d.risk_tier == 'high_risk' ? 'danger' : 'queued'),
            if (d.code != null) Text(t.trustError(d.code!)),
            heading(t.redactedPreview),
            SelectableText(pretty(d.preview)),
            if (d.side_effects.isNotEmpty) heading(t.effects),
            for (final effect in d.side_effects) Text(effect),
            for (final h in d.headroom) room(h),
          ]),
      ];

  void populateCaps() {
    final bot = capScope == 'bot' ? value('capBot') : '';
    if (capScope == 'bot' && bot.isEmpty) throw const TrustFailure('invalid_request');
    loadedBot = bot;
    usage = null;
    final policy =
        policies!.where((p) => p.scope == capScope && (capScope != 'bot' || p.bot_id == bot)).firstOrNull;
    for (final period in ['daily', 'monthly']) {
      final values =
          policy == null ? <String, dynamic>{} : metricValues(period == 'daily' ? policy.daily : policy.monthly);
      for (final key in metricKeys) {
        final n = values[key];
        controller('$period/$key').text = n == null ? '' : (NumberFormat('0.######', t.localeName).format(n));
      }
    }
  }

  Metrics limitsFor(String period) => readMetrics({
        for (final k in metricKeys)
          if (value('$period/$k').isNotEmpty) k: parseLimit(k, value('$period/$k')),
      });

  Widget room(Headroom h) {
    final frozen = h.limit != null && h.used >= h.limit!;
    final percent = NumberFormat.percentPattern(t.localeName);
    return ListTile(
      title: Text(
          '${t.trustLabel(h.scope)} ${h.bot_id ?? ''} · ${t.trustLabel(h.period)} · ${t.trustLabel(h.metric)}'),
      subtitle: Text('${number(h.used)} / ${h.limit == null ? t.unlimited : number(h.limit!)}'
          '${h.threshold == null ? '' : ' · ${percent.format(h.threshold! / 100)}'}'
          '${frozen ? ' · ${t.frozen}' : ''}'),
    );
  }

  List<Widget> limits() => [
        choice(capScope, {
          for (final k in ['user', 'tenant', 'bot']) k: t.trustLabel(k)
        }, (v) {
          capScope = v;
          loadedBot = null;
          usage = null;
          if (v != 'bot' && policies != null) {
            populateCaps();
            run(load);
          }
        }),
        if (capScope == 'bot') ...[
          Wrap(spacing: 6, children: [
            for (final p in policies ?? <Policy>[])
              if (p.bot_id != null)
                ActionChip(
                    label: Text(p.bot_id!),
                    onPressed: busy
                        ? null
                        : () {
                            controller('capBot').text = p.bot_id!;
                            populateCaps();
                            run(load);
                          }),
          ]),
          field('capBot', t.botId),
        ],
        button(t.loadCaps, () async {
          policies = await api.policies();
          if (!mounted) return;
          populateCaps();
          await load();
        }),
        if (usage case final u?) ...[
          heading(t.usageTitle),
          if (u.frozen) StatusPill(t.frozen, tone: 'danger'),
          if (u.alerts.isNotEmpty) heading(t.alerts),
          for (final alert in u.alerts) room(alert),
          for (final h in u.headroom) room(h),
        ],
        if (loadedBot != null) ...[
          heading('${t.trustLabel(capScope)} $loadedBot'),
          Text(t.capsHelp),
          for (final period in ['daily', 'monthly']) ...[
            heading(t.trustLabel(period)),
            for (final k in metricKeys) field('$period/$k', t.trustLabel(k), numeric: true),
          ],
          button(t.saveCaps, () async {
            if (capScope == 'bot' && value('capBot') != loadedBot) throw const TrustFailure('invalid_request');
            await api.setCaps(capScope, loadedBot!, limitsFor('daily'), limitsFor('monthly'));
            policies = null;
          }, write: true),
        ],
      ];

  Future<void> selectDate(bool start) async {
    final selected = await showDatePicker(
        context: context,
        firstDate: DateTime(1970),
        lastDate: DateTime.now(),
        initialDate: (start ? from : to) ?? DateTime.now());
    if (!mounted || selected == null) return;
    if (start) {
      from = selected;
    } else {
      to = selected;
    }
  }

  Future<void> search() async {
    if (from != null && to != null && from!.isAfter(to!)) throw const TrustFailure('invalid_request');
    final next = {
      for (final k in ['q', 'actor', 'bot', 'action', 'surface']) k: value('audit/$k'),
      'risk_tier': risk,
      if (from != null) 'from': from!.toUtc().toIso8601String(),
      if (to != null) 'to': DateTime(to!.year, to!.month, to!.day, 23, 59, 59, 999).toUtc().toIso8601String(),
    };
    entries = null;
    entries = await api.audit(next);
    filters = next;
  }

  Future<void> saveAudit(bool csv) async {
    final data = await api.export(filters, csv: csv);
    if (!mounted || !api.active) return;
    await FilePicker.platform.saveFile(fileName: 'audit.${csv ? 'csv' : 'json'}', bytes: utf8.encode(data));
  }

  List<Widget> audit() => [
        field('audit/q', t.search),
        ExpansionTile(title: Text(t.filters), children: [
          field('audit/actor', t.actorLabel),
          field('audit/bot', t.botId),
          field('audit/action', t.actionLabel),
          field('audit/surface', t.surfaceLabel),
          choice(
              risk,
              {
                '': '${t.riskTier} · ${t.allValues}',
                for (final k in ['read', 'write_reversible', 'high_risk']) k: t.trustLabel(k)
              },
              (v) => risk = v),
          Wrap(spacing: 6, children: [
            for (final (start, label, day) in [(true, t.auditFrom, from), (false, t.auditTo, to)])
              button(day == null ? label : '$label ${DateFormat.yMd(t.localeName).format(day)}',
                  () => selectDate(start)),
            IconButton(
                icon: const Icon(Icons.clear),
                tooltip: t.dismiss,
                onPressed: () => setState(() {
                      from = to = null;
                    })),
          ]),
        ]),
        button(t.search, search),
        if (entries != null)
          Wrap(spacing: 8, children: [
            button(t.exportJson, () => saveAudit(false)),
            button(t.exportCsv, () => saveAudit(true)),
          ]),
        if (entries?.isEmpty == true) Text(t.clear),
        for (final entry in entries ?? <Audit>[])
          card([
            heading(entry.action),
            StatusPill(t.trustLabel(entry.decision),
                tone: entry.decision == 'allow' ? 'success' : 'danger'),
            Text('${date(entry.at)} · ${entry.actor} · ${t.trustLabel(entry.context.surface ?? '')}'),
            Text('${entry.tenant} · ${t.trustLabel(entry.risk_tier)}'),
            if (entry.context.bot_id != null) Text('${t.botId} · ${entry.context.bot_id}'),
            ExpansionTile(title: Text(t.inspect), children: [
              SelectableText(pretty({'id': entry.id, 'inputs': entry.inputs, 'outputs': entry.outputs})),
            ]),
            if (api.features.has('undo') && canUndo(entry)) button(t.undo, () => api.undo(entry), write: true),
          ]),
      ];

  List<Widget> connectors() => [
        if (api.features.has('secret_redaction')) ...[
          Text(t.redactionOn),
          field('redact', t.value, lines: 2),
          button(t.redact, () async {
            redacted = null;
            final raw = value('redact');
            controller('redact').clear();
            final input = jsonDecode(raw);
            redacted = pretty(await api.redact(input));
          }),
          if (redacted != null) SelectableText(redacted!),
        ] else
          Text(t.redactionOff),
        if (api.features.has('scoped_leases')) ...[
          heading(t.scope),
          Text(t.leaseHelp),
          Wrap(spacing: 4, children: [
            for (final scope in const [
              'email:read',
              'email:draft',
              'email:send',
              'calendar:read',
              'calendar:write',
              'tasks:read',
              'tasks:write',
              'payments:read',
              'payments:charge',
              'files:read',
              'contacts:read',
              'jobs:submit',
              'deploy:prod',
              'connector:read',
              'connector:write',
              'connector:invoke',
            ])
              FilterChip(
                  label: Text(scope),
                  selected: scopes.contains(scope),
                  onSelected: busy ? null : (v) => setState(() => v ? scopes.add(scope) : scopes.remove(scope))),
          ]),
          for (final grant in api.grants)
            card([
              SelectableText(grant.lease.id),
              Text('${grant.lease.context.bot_id} · ${grant.lease.context.task_id}'),
              Text(grant.lease.scopes.join(', ')),
              Text('${t.expiry} · ${date(grant.lease.expires_at)}'),
              button(t.verifyLease, () => api.verify(grant, scopes.toList()), success: t.leaseValid),
              button(t.revokeLease, () => api.revoke(grant.lease.id), write: true),
            ]),
          field('bot', t.botId),
          field('task', t.taskId),
          field('store', t.storeId),
          field('org', t.orgId),
          field('ttl', t.ttl, numeric: true),
          button(t.issueLease, () async {
            await api.issue((
              // ignore: non_constant_identifier_names
              bot_id: value('bot'),
              // ignore: non_constant_identifier_names
              task_id: value('task'),
              surface: api.surface,
              // ignore: non_constant_identifier_names
              store_id: value('store').isEmpty ? null : value('store'),
              // ignore: non_constant_identifier_names
              org_id: value('org').isEmpty ? null : value('org'),
            ), scopes.toList(), int.tryParse(value('ttl')) ?? 0);
          }, write: true),
          field('lease', t.leaseId),
          button(t.revokeLease, () => api.revoke(value('lease')), write: true),
        ],
      ];
}
