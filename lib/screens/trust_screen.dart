import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../l10n/labels.dart';
import '../models/trust.dart';
import '../services/trust_client.dart';
import '../theme/blasto_theme.dart';

class TrustScreen extends StatefulWidget {
  final TrustClient client;
  final Uri? coreUrl;
  final Future<bool> Function(Uri url)? openCore;
  const TrustScreen(this.client, {this.coreUrl, this.openCore, super.key});

  @override
  State<TrustScreen> createState() => _TrustScreenState();
}

class _TrustScreenState extends State<TrustScreen> {
  TrustClient get api => widget.client;
  AppLocalizations get t => AppLocalizations.of(context)!;
  final fields = <String, TextEditingController>{};
  late final Timer timer;
  bool busy = false;
  String? failure;
  List<Approval>? pending;
  List<Stop>? stops;
  String stopScope = 'user';

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 30), (_) => run(load, silent: true));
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
        stops = null;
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
    Object? error;
    StackTrace? stack;
    Future<void> read(Future<void> Function() work) async {
      try {
        await work();
      } catch (e, s) {
        error ??= e;
        stack ??= s;
      }
    }
    if (api.features.has('kill_switch')) {
      await read(() async => stops = await api.stops());
    }
    if (api.features.approvals) {
      await read(() async => pending = await api.approvals());
    }
    if (error != null) Error.throwWithStackTrace(error!, stack!);
  }

  Widget field(String key, String label) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
            key: ValueKey(key),
            controller: controller(key),
            autocorrect: false,
            enableSuggestions: false,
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

  Widget button(String label, Future<void> Function() work, {bool write = false}) => OutlinedButton(
      onPressed: busy
          ? null
          : () => run(() async {
                await work();
                if (write && mounted && api.active) await load();
              }, success: write ? t.saved : null),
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
        IconButton(
            tooltip: t.refreshTrust, icon: const Icon(Icons.refresh), onPressed: busy ? null : () => run(load)),
      ]),
      body: SafeArea(
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (busy) const LinearProgressIndicator(),
                if (failure != null)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 8),
                      child: StatusPill(t.trustError(failure!), tone: 'danger')),
                Expanded(
                    child: ListView(
                        padding: const EdgeInsets.only(bottom: 24),
                        children: [
                          if (api.features.approvals) ...approvals(),
                          if (api.features.has('kill_switch')) ...emergency(),
                          if (widget.coreUrl != null && widget.openCore != null) ...coreLink(),
                        ])),
              ]))),
    );
  }

  List<Widget> approvals() => [
        heading(t.approvalsTitle),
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
            SelectableText(previewText(approval.preview)),
            Wrap(spacing: 8, children: [
              button(t.approve, () => api.decide(approval, approve: true), write: true),
              button(t.deny, () => api.decide(approval, approve: false), write: true),
            ]),
          ]),
      ];

  List<Widget> emergency() => [
        heading(t.stopsTitle),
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

  List<Widget> coreLink() => [
        heading(t.openCore),
        Text(t.coreTrustHelp),
        OutlinedButton(
            key: const ValueKey('open-core'),
            onPressed: busy
                ? null
                : () => run(() async {
                      if (!await widget.openCore!(widget.coreUrl!)) {
                        throw const TrustFailure('invalid_request');
                      }
                    }),
            child: Text(t.openCore)),
      ];
}
