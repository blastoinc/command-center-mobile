import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/blasto_theme.dart';
import 'markdown.dart';

class MarkdownView extends StatelessWidget {
  final String data;
  final TextStyle? style;
  final Future<bool> Function(Uri url)? onOpen;
  const MarkdownView(this.data, {this.style, this.onOpen, super.key});

  @override
  Widget build(BuildContext context) {
    final blocks = parseMarkdown(data);
    if (blocks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < blocks.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == blocks.length - 1 ? 0 : 8),
            child: _block(context, blocks[i]),
          ),
      ],
    );
  }

  Widget _block(BuildContext context, MdBlock block) {
    final styles = Theme.of(context).textTheme;
    final colors = BlastoColors.of(context);
    final body = style ?? styles.bodyLarge ?? TextStyle(color: colors.ink);
    switch (block) {
      case MdHeading(:final level, :final inlines):
        final heading = switch (level) {
          1 => styles.titleLarge,
          2 => styles.titleMedium,
          _ => styles.titleMedium?.copyWith(fontSize: 15),
        };
        return Semantics(
          header: true,
          child: _inline(context, inlines, heading ?? body),
        );
      case MdParagraph(:final inlines):
        return _inline(context, inlines, body);
      case MdQuote(:final children):
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: colors.accent, width: 3)),
          ),
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final child in children) _block(context, child),
              ],
            ),
          ),
        );
      case MdList(:final ordered, :final start, :final items):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(ordered ? '${start + i}.' : '•', style: body),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [for (final child in items[i]) _block(context, child)],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      case MdCodeBlock(:final code):
        return DecoratedBox(
          decoration: BoxDecoration(
            color: colors.sunken,
            borderRadius: BorderRadius.circular(BlastoRadii.input),
            border: Border.all(color: colors.line),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: Text(code, style: body.copyWith(fontFamily: 'monospace', fontSize: 13)),
          ),
        );
      case MdTable(:final aligns, :final headers, :final rows):
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.all(color: colors.line),
            children: [
              TableRow(
                decoration: BoxDecoration(color: colors.alt),
                children: [
                  for (var i = 0; i < headers.length; i++)
                    _cell(context, headers[i], body.copyWith(fontWeight: FontWeight.w600),
                        i < aligns.length ? aligns[i] : MdAlign.left),
                ],
              ),
              for (final row in rows)
                TableRow(children: [
                  for (var i = 0; i < headers.length; i++)
                    _cell(context, i < row.length ? row[i] : const [], body,
                        i < aligns.length ? aligns[i] : MdAlign.left),
                ]),
            ],
          ),
        );
      case MdRule():
        return Divider(color: colors.line, height: 16);
    }
  }

  Widget _cell(BuildContext context, List<MdInline> inlines, TextStyle style, MdAlign align) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Align(
        alignment: switch (align) {
          MdAlign.center => Alignment.center,
          MdAlign.right => Alignment.centerRight,
          MdAlign.left => Alignment.centerLeft,
        },
        child: _inline(context, inlines, style),
      ),
    );
  }

  Widget _inline(BuildContext context, List<MdInline> inlines, TextStyle style) {
    return Text.rich(TextSpan(style: style, children: [
      for (final inline in inlines) _span(context, inline, style),
    ]));
  }

  InlineSpan _span(BuildContext context, MdInline inline, TextStyle style) {
    final colors = BlastoColors.of(context);
    switch (inline) {
      case MdText(:final text):
        return TextSpan(text: text);
      case MdStrong(:final children):
        return TextSpan(
          style: const TextStyle(fontWeight: FontWeight.w600),
          children: [for (final child in children) _span(context, child, style)],
        );
      case MdEmph(:final children):
        return TextSpan(
          style: const TextStyle(fontStyle: FontStyle.italic),
          children: [for (final child in children) _span(context, child, style)],
        );
      case MdStrike(:final children):
        return TextSpan(
          style: const TextStyle(decoration: TextDecoration.lineThrough),
          children: [for (final child in children) _span(context, child, style)],
        );
      case MdCode(:final text):
        return WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: colors.sunken,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(text, style: style.copyWith(fontFamily: 'monospace', fontSize: (style.fontSize ?? 14) - 1)),
          ),
        );
      case MdLink(:final href, :final children):
        final uri = Uri.tryParse(href);
        final allowed = uri != null && markdownLinkAllowed(uri);
        return WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            onTap: allowed ? () => _open(uri) : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: BlastoRadii.touch,
                minHeight: BlastoRadii.touch,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  markdownPlainText(children),
                  style: style.copyWith(
                    color: allowed ? colors.accent : style.color,
                    decoration: allowed ? TextDecoration.underline : TextDecoration.none,
                  ),
                ),
              ),
            ),
          ),
        );
      case MdBreak():
        return const TextSpan(text: '\n');
    }
  }

  Future<void> _open(Uri uri) async {
    if (onOpen != null) {
      await onOpen!(uri);
      return;
    }
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on MissingPluginException {
      // Widget tests have no native browser.
    } on PlatformException {
      // Keep the rendered link if the host cannot open it.
    }
  }
}
