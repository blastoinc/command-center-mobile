import 'dart:convert';
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../l10n/labels.dart';
import '../models/control.dart';
import '../theme/blasto_theme.dart';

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
              if (r['live']?['version'] is String) Text(r['live']['version']),
              if (r['draft']?['change_summary'] is String) Text(r['draft']['change_summary']),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final d in rows(r['drift']))
                  StatusPill('${d['target_id']} · ${t.label(d['status'])}', tone: '${d['status']}'),
              ]),
            ]),
            children: [
              SelectableText(const JsonEncoder.withIndent('  ').convert(r['history'])),
              TextButton(onPressed: () => handoff(r['standard_id']), child: Text(t.continueDesk)),
            ],
          )),
      ]),
    );
  }
}
