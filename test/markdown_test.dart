import 'package:command_center_mobile/l10n/app_localizations.dart';
import 'package:command_center_mobile/markdown/markdown.dart';
import 'package:command_center_mobile/markdown/markdown_view.dart';
import 'package:command_center_mobile/models/control.dart';
import 'package:command_center_mobile/screens/calm_home_screen.dart';
import 'package:command_center_mobile/screens/help_assistant_screen.dart';
import 'package:command_center_mobile/screens/standards_screen.dart';
import 'package:command_center_mobile/services/control_plane_client.dart';
import 'package:command_center_mobile/services/session_manager.dart';
import 'package:command_center_mobile/theme/blasto_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const sample = '''
# Status

Workspace **ready** with *care* and ~~delay~~.

- First item
- Second item

1. Open queue
2. Review impact

> Park high-impact work.

Use `astra-6.3-ultra`.

```
GET /api/home
```

See [Command Center](https://example.invalid/docs).

| Name | State |
| --- | --- |
| Pulse | Ready |
''';

class MarkdownClient extends ControlPlaneClient {
  MarkdownClient() : super(Uri.https('example.invalid'), SessionManager());
  final paths = <String>[];
  String reply = sample;

  @override
  Stream<void> changes() => const Stream<void>.empty();

  @override
  Future<Json> call(String path, {Json? body, String? surface, String? method}) async {
    if (path == '/entitlements') {
      return {
        'api_version': '1',
        'switcher': {'current_app': 'command-center', 'revision': 0, 'entitled_apps': <Json>[]},
      };
    }
    paths.add(path);
    if (path == '/chief-of-staff/turn') return {'text': reply};
    return {
      'modules': {'standards': ['pulse'], 'bots': true, 'chief': true},
      'me': {
        'tenant_id': 'a',
        'role': 'owner',
        'account': true,
        'permissions': ['attention:read', 'attention:act', 'chief_of_staff:tier0', 'standards:read', 'bots:read'],
      },
      'history': [
        {'prompt': 'Status', 'text': 'Workspace **ready**'},
      ],
      'bots': [
        {
          'bot_id': 'b1',
          'display_name': 'Intake',
          'status': 'blocked',
          'current_objective': 'Fix **login**',
          'blocker_summary': 'See [runbook](https://example.invalid/runbook)',
          'tenant_id': 'a',
        },
      ],
      'attention': [
        {'id': '1', 'title': 'Hold shipment', 'severity': 'warn', 'reason': 'blocked', 'bot_id': 'b1'},
      ],
      'summary': {'pulse': {'hard_drift': 0}},
      'warnings': <int>[],
      'standards': <Json>[],
    };
  }
}

class _HelpAssetBundle extends PlatformAssetBundle {
  _HelpAssetBundle(this.path, this.document);
  final String path;
  final String document;

  @override
  Future<String> loadString(String key, {bool cache = true}) {
    if (key == path) return Future.value(document);
    return super.loadString(key, cache: cache);
  }
}

Widget app(Widget screen) => MaterialApp(
      theme: blastoTheme(Brightness.light),
      darkTheme: blastoTheme(Brightness.dark),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: screen,
    );

void main() {
  test('parser covers headings, emphasis, lists, quotes, code, links and tables', () {
    final blocks = parseMarkdown(sample);
    expect(blocks.whereType<MdHeading>().single.level, 1);
    expect(markdownPlainText(blocks.whereType<MdHeading>().single.inlines), 'Status');
    final paragraph = blocks.whereType<MdParagraph>().first;
    expect(paragraph.inlines.whereType<MdStrong>(), isNotEmpty);
    expect(paragraph.inlines.whereType<MdEmph>(), isNotEmpty);
    expect(paragraph.inlines.whereType<MdStrike>(), isNotEmpty);
    expect(blocks.whereType<MdList>().map((list) => list.ordered), [false, true]);
    expect(blocks.whereType<MdQuote>(), isNotEmpty);
    expect(blocks.whereType<MdParagraph>().any((p) => p.inlines.whereType<MdCode>().isNotEmpty), isTrue);
    expect(blocks.whereType<MdCodeBlock>().single.code, 'GET /api/home');
    expect(blocks.whereType<MdParagraph>().any((p) => p.inlines.whereType<MdLink>().isNotEmpty), isTrue);
    final table = blocks.whereType<MdTable>().single;
    expect(markdownPlainText(table.headers.first), 'Name');
    expect(markdownPlainText(table.rows.single.last), 'Ready');
    expect(markdownLinkAllowed(Uri.parse('https://example.invalid')), isTrue);
    expect(markdownLinkAllowed(Uri.parse('javascript:alert(1)')), isFalse);
    expect(parseMarkdownInline('keep_under_score').single, isA<MdText>());
    expect(markdownPlainText(parseMarkdownInline(r'C:\Users\Alice and \d+')), r'C:\Users\Alice and \d+');
    final escaped = parseMarkdown('| Name | State |\n| --- | --- |\n| a \\| b | enabled |')
        .whereType<MdTable>()
        .single;
    expect(markdownPlainText(escaped.rows.single.first), 'a | b');
    expect(markdownPlainText(escaped.rows.single.last), 'enabled');
  });

  testWidgets('renderer shows formatted Markdown and opens allowed links', (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(app(Scaffold(
      body: MarkdownView(sample, onOpen: (url) async {
        opened.add(url);
        return true;
      }),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Status'), findsOneWidget);
    expect(find.textContaining('ready'), findsWidgets);
    expect(find.text('First item'), findsOneWidget);
    expect(find.text('Open queue'), findsOneWidget);
    expect(find.text('Park high-impact work.'), findsOneWidget);
    expect(find.text('astra-6.3-ultra'), findsOneWidget);
    expect(find.text('GET /api/home'), findsOneWidget);
    expect(find.text('Command Center'), findsOneWidget);
    expect(find.text('Pulse'), findsOneWidget);
    expect(find.text('Ready'), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
    expect(find.textContaining('##'), findsNothing);
    await tester.tap(find.text('Command Center'));
    await tester.pump();
    expect(opened.single, Uri.parse('https://example.invalid/docs'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('help assistant renders the bundled Markdown guide', (tester) async {
    const document = '''
## Find work that needs attention

Open the **Attention Queue**.

- Tap an item
- Pull to refresh
''';
    await tester.pumpWidget(DefaultAssetBundle(
      bundle: _HelpAssetBundle('docs/en.md', document),
      child: app(const HelpAssistantScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Find work that needs attention'), findsOneWidget);
    expect(find.textContaining('Attention Queue'), findsOneWidget);
    expect(find.text('Tap an item'), findsOneWidget);
    expect(find.textContaining('## '), findsNothing);
    expect(find.textContaining('**'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chief of staff history and replies render Markdown', (tester) async {
    final client = MarkdownClient();
    await tester.pumpWidget(app(CalmHomeScreen(client)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Conversation'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ready'), findsWidgets);
    expect(find.textContaining('**ready**'), findsNothing);
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Status');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(find.text('Chief of Staff'), findsOneWidget);
    expect(find.text('Status'), findsWidgets);
    expect(find.text('First item'), findsOneWidget);
    expect(find.text('GET /api/home'), findsOneWidget);
    expect(find.text('Command Center'), findsWidgets);
    expect(client.paths, contains('/chief-of-staff/turn'));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('bot objectives, attention details and standard descriptions render Markdown', (tester) async {
    final client = MarkdownClient();
    await tester.pumpWidget(app(CalmHomeScreen(client)));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Bot Roster'));
    await tester.pumpAndSettle();
    expect(find.textContaining('login'), findsOneWidget);
    expect(find.textContaining('**login**'), findsNothing);
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hold shipment'));
    await tester.pumpAndSettle();
    expect(find.text('runbook'), findsOneWidget);
    expect(find.textContaining('[runbook]'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await tester.pumpWidget(app(StandardsScreen([
      {
        'standard_id': 's1',
        'live': {
          'name': 'Hours',
          'description': 'Keep **stores** open',
          'version': 'v2',
          'rules_payload': {'field': 'x', 'op': 'eq', 'value': 1},
        },
        'history': [
          {'version': 'v2', 'state': 'published', 'change_summary': 'Widen *hours*'},
        ],
      },
    ], (_) async {})));
    await tester.pumpAndSettle();
    expect(find.textContaining('stores'), findsOneWidget);
    expect(find.textContaining('**stores**'), findsNothing);
    await tester.tap(find.text('Hours'));
    await tester.pumpAndSettle();
    expect(find.textContaining('hours'), findsWidgets);
    expect(find.textContaining('*hours*'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
