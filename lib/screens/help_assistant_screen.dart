import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../theme/blasto_theme.dart';

class HelpAssistantScreen extends StatefulWidget {
  const HelpAssistantScreen({super.key});

  @override
  State<HelpAssistantScreen> createState() => _HelpAssistantScreenState();
}

class _HelpAssistantScreenState extends State<HelpAssistantScreen> {
  late Future<String> document;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).languageCode;
    document = DefaultAssetBundle.of(context).loadString('docs/$language.md');
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final styles = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(t.help)),
      body: SafeArea(
        child: FutureBuilder<String>(
          future: document,
          builder: (context, snapshot) {
            if (snapshot.hasError) return Center(child: Text(t.invalid));
            if (!snapshot.hasData) {
              return const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(width: 120, child: BrandRule()),
                SizedBox(height: 16),
                CircularProgressIndicator(),
              ]));
            }
            final paragraphs = snapshot.requireData.trim().split(RegExp(r'\r?\n\r?\n'));
            return SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final paragraph in paragraphs)
                        if (paragraph.startsWith('## '))
                          Semantics(header: true, child: Text(
                            paragraph.substring(3), style: styles.titleMedium,
                          ))
                        else
                          Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 16),
                            child: Text(paragraph, style: styles.bodyLarge),
                          ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
