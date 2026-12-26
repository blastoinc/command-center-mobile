import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../markdown/markdown_view.dart';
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
            return SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: MarkdownView(snapshot.requireData),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
