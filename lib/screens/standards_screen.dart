import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../l10n/labels.dart';
import '../markdown/markdown_view.dart';
import '../models/control.dart';
import '../theme/blasto_theme.dart';

String plainValue(Object? value) {
  if (value == null) return '';
  if (value is List) return value.map(plainValue).where((part) => part.isNotEmpty).join(', ');
  if (value is Map) {
    return [
      for (final entry in value.entries)
        if (plainValue(entry.value).isNotEmpty) '${entry.key}: ${plainValue(entry.value)}',
    ].join(', ');
  }
  return '$value';
}

String standardSentence(Object? node, AppLocalizations t) {
  if (node is! Map) return plainValue(node);
  final rule = Map<String, dynamic>.from(node);
  if (rule['not'] != null) return t.standardNot(standardSentence(rule['not'], t));
  if (rule['all'] is List) {
    return t.standardAll([for (final item in rule['all'] as List) standardSentence(item, t)].join('; '));
  }
  if (rule['any'] is List) {
    return t.standardAny([for (final item in rule['any'] as List) standardSentence(item, t)].join('; '));
  }
  final field = '${rule['field'] ?? ''}';
  final value = plainValue(rule['value']);
  return switch (rule['op']) {
    'eq' => t.standardEq(field, value),
    'neq' => t.standardNeq(field, value),
    'gt' => t.standardGt(field, value),
    'gte' => t.standardGte(field, value),
    'lt' => t.standardLt(field, value),
    'lte' => t.standardLte(field, value),
    'in' => t.standardIn(field, value),
    'not_in' => t.standardNotIn(field, value),
    'contains' => t.standardContains(field, value),
    'range' when rule['value'] is List && (rule['value'] as List).length >= 2 =>
      t.standardRange(field, plainValue((rule['value'] as List)[0]), plainValue((rule['value'] as List)[1])),
    'regex' => t.standardRegex(field, value),
    'exists' => rule['value'] == false ? t.standardMissing(field) : t.standardExists(field),
    _ => field.isEmpty ? value : '$field $value'.trim(),
  };
}

String appliesTo(Object? scope, AppLocalizations t) {
  if (scope is! Map) return t.appliesToAll;
  final type = '${scope['type'] ?? 'global'}';
  final ids = strings(scope['ids']);
  if (type == 'global' || ids.isEmpty) return t.trustLabel(type == 'global' ? 'global' : type);
  return t.appliesToTargets(t.trustLabel(type), ids.join(', '));
}

class StandardsScreen extends StatelessWidget {
  final List<Json> standards;
  final Future<void> Function(String) handoff;
  const StandardsScreen(this.standards, this.handoff, {super.key});

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(t.standards)),
      body: ListView(children: [
        for (final r in standards)
          Card(child: ExpansionTile(
            title: Text((r['draft'] ?? r['live'])['name']),
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if ((r['draft'] ?? r['live'])['description'] is String)
                MarkdownView((r['draft'] ?? r['live'])['description'],
                    style: Theme.of(context).textTheme.bodyMedium),
              if (r['live']?['version'] is String) Text(r['live']['version']),
              if (r['draft']?['change_summary'] is String)
                MarkdownView(r['draft']['change_summary'],
                    style: Theme.of(context).textTheme.bodyMedium),
              Text('${t.appliesTo} · ${appliesTo(r['scope'], t)}'),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final d in rows(r['drift']))
                  StatusPill('${d['target_id']} · ${t.label(d['status'])}', tone: '${d['status']}'),
              ]),
            ]),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(t.conditions, style: Theme.of(context).textTheme.titleMedium),
                  Text(standardSentence((r['draft'] ?? r['live'])['rules_payload'], t)),
                  if (rows(r['history']).isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 12, bottom: 6),
                      child: Text(t.changes, style: Theme.of(context).textTheme.titleMedium),
                    ),
                    for (final version in rows(r['history']))
                      MarkdownView([
                        if (version['version'] is String) version['version'],
                        if (version['state'] is String) t.label(version['state']),
                        if (version['change_summary'] is String) version['change_summary'],
                      ].join(' · '), style: Theme.of(context).textTheme.bodyMedium),
                  ],
                  TextButton(onPressed: () => handoff(r['standard_id']), child: Text(t.continueDesk)),
                ]),
              ),
            ],
          )),
      ]),
    );
  }
}
