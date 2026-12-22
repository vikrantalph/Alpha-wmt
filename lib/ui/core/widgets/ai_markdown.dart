import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../alpha_theme.dart';

/// Shows an AI answer with Markdown formatting, as in the KKosh app.
/// The text can grow while the answer is still streaming.
class AiMarkdown extends StatelessWidget {
  const AiMarkdown({
    super.key,
    required this.text,
    this.fontSize = 15,
    this.color = AlphaColors.white,
  });

  final String text;
  final double fontSize;
  final Color color;

  /// Tables wider than this are shown as labeled lists so each value stays
  /// readable in a narrow panel.
  static const _wideTableColumns = 3;

  static List<String> _cells(String line) {
    var value = line.trim();
    if (value.startsWith('|')) value = value.substring(1);
    if (value.endsWith('|')) value = value.substring(0, value.length - 1);
    return [for (final cell in value.split('|')) cell.trim()];
  }

  static bool _isSeparator(String line) {
    final value = line.trim();
    if (!value.contains('-') || !value.contains('|')) return false;
    return RegExp(r'^\|?[\s:|-]+\|?$').hasMatch(value);
  }

  static bool _isRow(String line) => line.trim().contains('|');

  /// Turns wide Markdown tables into one labeled block per row.
  static String formatTables(String source) {
    final lines = source.replaceAll('\r\n', '\n').split('\n');
    final output = <String>[];
    var inCode = false;
    var index = 0;
    while (index < lines.length) {
      final line = lines[index];
      if (line.trimLeft().startsWith('```')) inCode = !inCode;
      final hasTable =
          !inCode &&
          index + 1 < lines.length &&
          _isRow(line) &&
          _isSeparator(lines[index + 1]);
      if (!hasTable) {
        output.add(line);
        index++;
        continue;
      }

      final headers = _cells(line);
      var end = index + 2;
      final rows = <List<String>>[];
      while (end < lines.length &&
          lines[end].trim().isNotEmpty &&
          _isRow(lines[end])) {
        rows.add(_cells(lines[end]));
        end++;
      }

      if (headers.length <= _wideTableColumns) {
        output.addAll(lines.sublist(index, end));
        index = end;
        continue;
      }

      if (output.isNotEmpty && output.last.trim().isNotEmpty) output.add('');
      for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
        final row = rows[rowIndex];
        final title = row.isEmpty || row.first.isEmpty
            ? 'Item ${rowIndex + 1}'
            : row.first;
        final titleLabel = headers.isEmpty ? '' : headers.first;
        output.add(
          titleLabel.isEmpty ? '**$title**' : '**$titleLabel:** $title',
        );
        for (var column = 1; column < headers.length; column++) {
          final value = column < row.length ? row[column] : '';
          if (value.isEmpty) continue;
          final label = headers[column].isEmpty
              ? 'Column ${column + 1}'
              : headers[column];
          output.add('- **$label:** $value');
        }
        output.add('');
      }
      index = end;
    }
    return output.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final base = AlphaType.body(fontSize, height: 1.45, color: color);
    if (text.trim().isEmpty) return const SizedBox.shrink();
    return MarkdownBody(
      data: formatTables(text),
      selectable: true,
      onTapLink: (text, href, title) {
        final uri = Uri.tryParse(href ?? '');
        if (uri == null) return;
        launchUrl(uri, mode: LaunchMode.externalApplication);
      },
      styleSheet: MarkdownStyleSheet(
        p: base,
        a: base.copyWith(decoration: TextDecoration.underline),
        strong: base.copyWith(fontWeight: FontWeight.w700),
        em: base.copyWith(fontStyle: FontStyle.italic),
        h1: base.copyWith(fontSize: fontSize + 7, fontWeight: FontWeight.w800),
        h2: base.copyWith(fontSize: fontSize + 5, fontWeight: FontWeight.w800),
        h3: base.copyWith(fontSize: fontSize + 3, fontWeight: FontWeight.w700),
        h4: base.copyWith(fontSize: fontSize + 1, fontWeight: FontWeight.w700),
        h5: base.copyWith(fontWeight: FontWeight.w700),
        h6: base.copyWith(fontWeight: FontWeight.w700),
        listBullet: base,
        blockquote: base.copyWith(color: AlphaColors.mist),
        blockquoteDecoration: const BoxDecoration(
          color: AlphaColors.ink,
          border: Border(left: BorderSide(color: AlphaColors.line, width: 3)),
        ),
        code: base.copyWith(
          fontFamily: 'monospace',
          fontSize: fontSize - 1,
          backgroundColor: AlphaColors.ink,
        ),
        codeblockDecoration: BoxDecoration(
          color: AlphaColors.ink,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AlphaColors.line),
        ),
        codeblockPadding: const EdgeInsets.all(10),
        tableHead: base.copyWith(fontWeight: FontWeight.w700),
        tableBody: base,
        tableBorder: TableBorder.all(color: AlphaColors.line),
        tableColumnWidth: const IntrinsicColumnWidth(),
        tableCellsPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 6,
        ),
        tableScrollbarThumbVisibility: true,
        horizontalRuleDecoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AlphaColors.line)),
        ),
        blockSpacing: 8,
      ),
    );
  }
}
