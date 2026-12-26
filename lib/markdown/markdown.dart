enum MdAlign { left, center, right }

sealed class MdBlock {}

class MdHeading extends MdBlock {
  final int level;
  final List<MdInline> inlines;
  MdHeading(this.level, this.inlines);
}

class MdParagraph extends MdBlock {
  final List<MdInline> inlines;
  MdParagraph(this.inlines);
}

class MdQuote extends MdBlock {
  final List<MdBlock> children;
  MdQuote(this.children);
}

class MdList extends MdBlock {
  final bool ordered;
  final int start;
  final List<List<MdBlock>> items;
  MdList({required this.ordered, this.start = 1, required this.items});
}

class MdCodeBlock extends MdBlock {
  final String? language;
  final String code;
  MdCodeBlock(this.code, {this.language});
}

class MdTable extends MdBlock {
  final List<MdAlign> aligns;
  final List<List<MdInline>> headers;
  final List<List<List<MdInline>>> rows;
  MdTable({required this.aligns, required this.headers, required this.rows});
}

class MdRule extends MdBlock {}

sealed class MdInline {}

class MdText extends MdInline {
  final String text;
  MdText(this.text);
}

class MdStrong extends MdInline {
  final List<MdInline> children;
  MdStrong(this.children);
}

class MdEmph extends MdInline {
  final List<MdInline> children;
  MdEmph(this.children);
}

class MdStrike extends MdInline {
  final List<MdInline> children;
  MdStrike(this.children);
}

class MdCode extends MdInline {
  final String text;
  MdCode(this.text);
}

class MdLink extends MdInline {
  final String href;
  final List<MdInline> children;
  MdLink(this.href, this.children);
}

class MdBreak extends MdInline {}

String markdownPlainText(List<MdInline> inlines) {
  final buffer = StringBuffer();
  for (final inline in inlines) {
    switch (inline) {
      case MdText(:final text):
        buffer.write(text);
      case MdStrong(:final children):
      case MdEmph(:final children):
      case MdStrike(:final children):
      case MdLink(:final children):
        buffer.write(markdownPlainText(children));
      case MdCode(:final text):
        buffer.write(text);
      case MdBreak():
        buffer.write('\n');
    }
  }
  return buffer.toString();
}

bool markdownLinkAllowed(Uri uri) =>
    uri.scheme == 'https' || uri.scheme == 'http' || uri.scheme == 'mailto';

List<MdBlock> parseMarkdown(String source) => _MarkdownParser(source).parse();

class _MarkdownParser {
  final List<String> lines;
  int index = 0;
  _MarkdownParser(String source)
      : lines = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

  List<MdBlock> parse() => _blocks(stop: (_) => false);

  List<MdBlock> _blocks({required bool Function(String line) stop}) {
    final blocks = <MdBlock>[];
    while (index < lines.length) {
      final line = lines[index];
      if (stop(line)) break;
      if (line.trim().isEmpty) {
        index++;
        continue;
      }
      if (_isFence(line)) {
        blocks.add(_fence());
        continue;
      }
      if (_isRule(line)) {
        blocks.add(MdRule());
        index++;
        continue;
      }
      if (_isHeading(line)) {
        blocks.add(_heading());
        continue;
      }
      if (_isQuote(line)) {
        blocks.add(_quote());
        continue;
      }
      if (_listMarker(line) != null) {
        blocks.add(_list());
        continue;
      }
      if (_isTableStart()) {
        blocks.add(_table());
        continue;
      }
      blocks.add(_paragraph());
    }
    return blocks;
  }

  bool _isFence(String line) => RegExp(r'^ {0,3}(`{3,}|~{3,})([^`]*)$').hasMatch(line);

  MdCodeBlock _fence() {
    final match = RegExp(r'^ {0,3}(`{3,}|~{3,})([^`]*)$').firstMatch(lines[index])!;
    final marker = match[1]!;
    final language = match[2]!.trim();
    index++;
    final body = <String>[];
    while (index < lines.length) {
      final current = lines[index];
      if (RegExp('^ {0,3}${RegExp.escape(marker[0])}{${marker.length},}\\s*\$').hasMatch(current)) {
        index++;
        break;
      }
      body.add(current);
      index++;
    }
    return MdCodeBlock(body.join('\n'), language: language.isEmpty ? null : language);
  }

  bool _isRule(String line) => RegExp(r'^ {0,3}((\*\s*){3,}|(_\s*){3,}|((-\s*){3,}))$').hasMatch(line);

  bool _isHeading(String line) => RegExp(r'^ {0,3}#{1,6}\s+\S').hasMatch(line);

  MdHeading _heading() {
    final match = RegExp(r'^ {0,3}(#{1,6})\s+(.*?)(?:\s+#*)?\s*$').firstMatch(lines[index])!;
    index++;
    return MdHeading(match[1]!.length, parseMarkdownInline(match[2]!));
  }

  bool _isQuote(String line) => RegExp(r'^ {0,3}>').hasMatch(line);

  MdQuote _quote() {
    final quoted = <String>[];
    while (index < lines.length && _isQuote(lines[index])) {
      quoted.add(lines[index].replaceFirst(RegExp(r'^ {0,3}> ?'), ''));
      index++;
    }
    return MdQuote(_MarkdownParser(quoted.join('\n')).parse());
  }

  _ListMark? _listMarker(String line) {
    final unordered = RegExp(r'^( {0,3})([-*+])\s+(.*)$').firstMatch(line);
    if (unordered != null) {
      return _ListMark(false, 1, unordered[1]!.length, unordered[3]!);
    }
    final ordered = RegExp(r'^( {0,3})(\d{1,9})[.)]\s+(.*)$').firstMatch(line);
    if (ordered != null) {
      return _ListMark(true, int.parse(ordered[2]!), ordered[1]!.length, ordered[3]!);
    }
    return null;
  }

  MdList _list() {
    final first = _listMarker(lines[index])!;
    final items = <List<MdBlock>>[];
    while (index < lines.length) {
      final mark = _listMarker(lines[index]);
      if (mark == null || mark.ordered != first.ordered) break;
      index++;
      final itemLines = <String>[mark.text];
      while (index < lines.length) {
        final line = lines[index];
        if (line.trim().isEmpty) {
          final next = index + 1 < lines.length ? lines[index + 1] : '';
          final nextMark = _listMarker(next);
          if (nextMark != null && nextMark.ordered == first.ordered) break;
          if (next.startsWith(' ') || next.startsWith('\t')) {
            itemLines.add('');
            index++;
            continue;
          }
          break;
        }
        if (_listMarker(line) != null && _indent(line) <= mark.indent) break;
        if (_indent(line) > mark.indent || line.startsWith(' ') || line.startsWith('\t')) {
          itemLines.add(line.replaceFirst(RegExp('^ {0,${mark.indent + 2}}'), ''));
          index++;
          continue;
        }
        break;
      }
      items.add(_MarkdownParser(itemLines.join('\n')).parse());
    }
    return MdList(ordered: first.ordered, start: first.start, items: items);
  }

  int _indent(String line) {
    var count = 0;
    for (final unit in line.codeUnits) {
      if (unit == 32) {
        count++;
      } else if (unit == 9) {
        count += 4;
      } else {
        break;
      }
    }
    return count;
  }

  bool _isTableStart() {
    if (index + 1 >= lines.length) return false;
    return _tableCells(lines[index]) != null && _tableAligns(lines[index + 1]) != null;
  }

  List<String>? _tableCells(String line) {
    final trimmed = line.trim();
    if (!trimmed.contains('|')) return null;
    var body = trimmed;
    if (body.startsWith('|')) body = body.substring(1);
    if (body.endsWith('|')) body = body.substring(0, body.length - 1);
    final cells = _splitTableCells(body);
    return cells.isEmpty ? null : cells;
  }

  List<String> _splitTableCells(String body) {
    final cells = <String>[];
    final buffer = StringBuffer();
    for (var i = 0; i < body.length; i++) {
      if (body[i] == '\\' && i + 1 < body.length) {
        buffer.write(body[i]);
        buffer.write(body[i + 1]);
        i++;
        continue;
      }
      if (body[i] == '|') {
        cells.add(buffer.toString().trim());
        buffer.clear();
        continue;
      }
      buffer.write(body[i]);
    }
    cells.add(buffer.toString().trim());
    return cells;
  }

  List<MdAlign>? _tableAligns(String line) {
    final cells = _tableCells(line);
    if (cells == null || cells.isEmpty) return null;
    final aligns = <MdAlign>[];
    for (final cell in cells) {
      if (!RegExp(r'^:?-{3,}:?$').hasMatch(cell.replaceAll(' ', ''))) return null;
      final compact = cell.replaceAll(' ', '');
      aligns.add(compact.startsWith(':') && compact.endsWith(':')
          ? MdAlign.center
          : compact.endsWith(':')
              ? MdAlign.right
              : MdAlign.left);
    }
    return aligns;
  }

  MdTable _table() {
    final headers = [for (final cell in _tableCells(lines[index])!) parseMarkdownInline(cell)];
    final aligns = _tableAligns(lines[index + 1])!;
    index += 2;
    final rows = <List<List<MdInline>>>[];
    while (index < lines.length) {
      final cells = _tableCells(lines[index]);
      if (cells == null || lines[index].trim().isEmpty) break;
      rows.add([
        for (var i = 0; i < headers.length; i++)
          parseMarkdownInline(i < cells.length ? cells[i] : ''),
      ]);
      index++;
    }
    return MdTable(aligns: aligns, headers: headers, rows: rows);
  }

  MdParagraph _paragraph() {
    final parts = <String>[];
    while (index < lines.length) {
      final line = lines[index];
      if (line.trim().isEmpty) break;
      if (_isFence(line) ||
          _isRule(line) ||
          _isHeading(line) ||
          _isQuote(line) ||
          _listMarker(line) != null ||
          _isTableStart()) {
        break;
      }
      parts.add(line);
      index++;
    }
    if (parts.isEmpty) {
      parts.add(lines[index]);
      index++;
    }
    return MdParagraph(parseMarkdownInline(parts.join('\n')));
  }
}

class _ListMark {
  final bool ordered;
  final int start;
  final int indent;
  final String text;
  _ListMark(this.ordered, this.start, this.indent, this.text);
}

List<MdInline> parseMarkdownInline(String source) {
  final out = <MdInline>[];
  final buffer = StringBuffer();
  void flush() {
    if (buffer.isEmpty) return;
    out.add(MdText(buffer.toString()));
    buffer.clear();
  }

  var i = 0;
  while (i < source.length) {
    if (source[i] == '\\' && i + 1 < source.length && _escapable(source[i + 1])) {
      buffer.write(source[i + 1]);
      i += 2;
      continue;
    }
    if (source[i] == '\n') {
      if (i > 0 && source[i - 1] == ' ') {
        flush();
        out.add(MdBreak());
      } else {
        buffer.write('\n');
      }
      i++;
      continue;
    }
    if (source[i] == '`') {
      final close = source.indexOf('`', i + 1);
      if (close > i) {
        flush();
        out.add(MdCode(source.substring(i + 1, close)));
        i = close + 1;
        continue;
      }
    }
    if (source.startsWith('~~', i)) {
      final close = source.indexOf('~~', i + 2);
      if (close > i + 2) {
        flush();
        out.add(MdStrike(parseMarkdownInline(source.substring(i + 2, close))));
        i = close + 2;
        continue;
      }
    }
    final strong = _delimited(source, i, '**') ?? _delimited(source, i, '__');
    if (strong != null) {
      flush();
      out.add(MdStrong(parseMarkdownInline(strong.$1)));
      i = strong.$2;
      continue;
    }
    final emph = _emph(source, i);
    if (emph != null) {
      flush();
      out.add(MdEmph(parseMarkdownInline(emph.$1)));
      i = emph.$2;
      continue;
    }
    if (source[i] == '[') {
      final link = _link(source, i);
      if (link != null) {
        flush();
        out.add(MdLink(link.$1, parseMarkdownInline(link.$2)));
        i = link.$3;
        continue;
      }
    }
    if (source[i] == '<') {
      final close = source.indexOf('>', i + 1);
      if (close > i + 1) {
        final href = source.substring(i + 1, close);
        final uri = Uri.tryParse(href);
        if (uri != null && markdownLinkAllowed(uri)) {
          flush();
          out.add(MdLink(href, [MdText(href)]));
          i = close + 1;
          continue;
        }
      }
    }
    buffer.write(source[i]);
    i++;
  }
  flush();
  return out;
}

(String, int)? _delimited(String source, int start, String marker) {
  if (!source.startsWith(marker, start)) return null;
  if (marker == '__' && start > 0 && _word(source[start - 1])) return null;
  final close = source.indexOf(marker, start + marker.length);
  if (close <= start + marker.length) return null;
  if (marker == '__' && close + 2 < source.length && _word(source[close + 2])) return null;
  return (source.substring(start + marker.length, close), close + marker.length);
}

(String, int)? _emph(String source, int start) {
  final marker = source[start];
  if (marker != '*' && marker != '_') return null;
  if (start + 1 < source.length && source[start + 1] == marker) return null;
  if (marker == '_' && start > 0 && _word(source[start - 1])) return null;
  var i = start + 1;
  while (i < source.length) {
    if (source[i] == '\\') {
      i += 2;
      continue;
    }
    if (source[i] == marker && (i + 1 >= source.length || source[i + 1] != marker)) {
      if (marker == '_' && i + 1 < source.length && _word(source[i + 1])) {
        i++;
        continue;
      }
      if (i == start + 1) return null;
      return (source.substring(start + 1, i), i + 1);
    }
    i++;
  }
  return null;
}

(String, String, int)? _link(String source, int start) {
  final labelEnd = source.indexOf(']', start + 1);
  if (labelEnd < 0 || labelEnd + 1 >= source.length || source[labelEnd + 1] != '(') return null;
  final hrefEnd = source.indexOf(')', labelEnd + 2);
  if (hrefEnd < 0) return null;
  final href = source.substring(labelEnd + 2, hrefEnd).trim();
  if (href.isEmpty) return null;
  return (href, source.substring(start + 1, labelEnd), hrefEnd + 1);
}

bool _word(String char) => RegExp(r'[A-Za-z0-9]').hasMatch(char);

bool _escapable(String char) => r'''!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~'''.contains(char);
