import 'package:flutter_quill/flutter_quill.dart';

export 'package:flutter_quill/flutter_quill.dart' show QuillController;
import 'package:markdown/markdown.dart' as md;
import 'package:markdown_quill/markdown_quill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/alpha_theme.dart';

/// Creates a rich text controller from a Markdown description.
QuillController descriptionController(String markdown) {
  Document document;
  if (markdown.trim().isEmpty) {
    document = Document();
  } else {
    try {
      final delta = MarkdownToDelta(
        markdownDocument: md.Document(
          encodeHtml: false,
          extensionSet: md.ExtensionSet.gitHubFlavored,
        ),
      ).convert(markdown);
      document = delta.isEmpty ? Document() : Document.fromDelta(delta);
    } on Object {
      document = Document()..insert(0, markdown);
    }
  }
  return QuillController(
    document: document,
    selection: const TextSelection.collapsed(offset: 0),
  );
}

/// Returns the editor content as Markdown, so saved descriptions keep
/// working with the existing Markdown display.
String descriptionMarkdown(QuillController controller) {
  if (controller.document.toPlainText().trim().isEmpty) return '';
  return DeltaToMarkdown().convert(controller.document.toDelta()).trim();
}

/// Rich text editor for descriptions, with bold, italic, links, and lists.
class DescriptionEditor extends StatefulWidget {
  const DescriptionEditor({
    super.key,
    required this.controller,
    this.enabled = true,
    this.placeholder =
        'Write a description. You can add links, bold text, and lists.',
  });

  final QuillController controller;
  final bool enabled;
  final String placeholder;

  @override
  State<DescriptionEditor> createState() => _DescriptionEditorState();
}

class _DescriptionEditorState extends State<DescriptionEditor> {
  final _focusNode = FocusNode();
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.readOnly = !widget.enabled;
  }

  @override
  void didUpdateWidget(DescriptionEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) {
      widget.controller.readOnly = !widget.enabled;
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _openLink(String url) async {
    var value = url.trim();
    if (value.isEmpty) return;
    if (!value.contains('://') && !value.startsWith('mailto:')) {
      value = 'https://$value';
    }
    final uri = Uri.tryParse(value);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final body = AlphaType.body(15, height: 1.45);
    final block = DefaultTextBlockStyle(
      body,
      const HorizontalSpacing(0, 0),
      const VerticalSpacing(4, 4),
      const VerticalSpacing(0, 0),
      null,
    );
    const dialogTheme = QuillDialogTheme(
      dialogBackgroundColor: AlphaColors.panel,
      inputTextStyle: TextStyle(color: AlphaColors.white),
      labelTextStyle: TextStyle(color: AlphaColors.mist),
      buttonTextStyle: TextStyle(color: AlphaColors.white),
    );

    return Container(
      decoration: BoxDecoration(
        color: AlphaColors.black,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AlphaColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuillSimpleToolbar(
            controller: widget.controller,
            config: QuillSimpleToolbarConfig(
              multiRowsDisplay: true,
              toolbarIconAlignment: WrapAlignment.start,
              color: const Color(0xFF111111),
              sectionDividerColor: AlphaColors.line,
              showFontFamily: false,
              showFontSize: false,
              showSmallButton: false,
              showInlineCode: false,
              showColorButton: false,
              showBackgroundColorButton: false,
              showCodeBlock: false,
              showSubscript: false,
              showSuperscript: false,
              showSearchButton: false,
              showIndent: false,
              showListCheck: false,
              dialogTheme: dialogTheme,
              iconTheme: QuillIconTheme(
                iconButtonUnselectedData: IconButtonData(
                  color: AlphaColors.white,
                  iconSize: 18,
                ),
                iconButtonSelectedData: IconButtonData(
                  color: AlphaColors.black,
                  iconSize: 18,
                ),
              ),
            ),
          ),
          const Divider(height: 1, color: AlphaColors.line),
          SizedBox(
            height: 220,
            child: QuillEditor(
              controller: widget.controller,
              focusNode: _focusNode,
              scrollController: _scrollController,
              config: QuillEditorConfig(
                placeholder: widget.placeholder,
                padding: const EdgeInsets.all(16),
                dialogTheme: dialogTheme,
                onLaunchUrl: _openLink,
                customStyles: DefaultStyles(
                  paragraph: block,
                  placeHolder: DefaultTextBlockStyle(
                    body.copyWith(color: AlphaColors.mute),
                    const HorizontalSpacing(0, 0),
                    const VerticalSpacing(0, 0),
                    const VerticalSpacing(0, 0),
                    null,
                  ),
                  bold: const TextStyle(fontWeight: FontWeight.w700),
                  italic: const TextStyle(fontStyle: FontStyle.italic),
                  link: const TextStyle(
                    color: AlphaColors.white,
                    decoration: TextDecoration.underline,
                    decorationColor: AlphaColors.white,
                  ),
                  lists: DefaultListBlockStyle(
                    body,
                    const HorizontalSpacing(0, 0),
                    const VerticalSpacing(4, 4),
                    const VerticalSpacing(0, 0),
                    null,
                    null,
                  ),
                  h1: DefaultTextBlockStyle(
                    AlphaType.display(28),
                    const HorizontalSpacing(0, 0),
                    const VerticalSpacing(8, 4),
                    const VerticalSpacing(0, 0),
                    null,
                  ),
                  h2: DefaultTextBlockStyle(
                    AlphaType.display(24),
                    const HorizontalSpacing(0, 0),
                    const VerticalSpacing(8, 4),
                    const VerticalSpacing(0, 0),
                    null,
                  ),
                  h3: DefaultTextBlockStyle(
                    AlphaType.body(19, weight: FontWeight.w700),
                    const HorizontalSpacing(0, 0),
                    const VerticalSpacing(6, 4),
                    const VerticalSpacing(0, 0),
                    null,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
