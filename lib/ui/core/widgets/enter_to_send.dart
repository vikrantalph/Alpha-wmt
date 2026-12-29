import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Enter sends and Shift+Enter starts a new line, as in Slack.
class EnterToSend extends StatelessWidget {
  const EnterToSend({
    super.key,
    required this.onSend,
    required this.controller,
    required this.child,
    this.onEscape,
    this.onUp,
    this.onDown,
    this.onTab,
  });

  final VoidCallback onSend;
  final TextEditingController controller;
  final VoidCallback? onEscape;
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final VoidCallback? onTab;
  final Widget child;

  bool get _shiftHeld {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return HardwareKeyboard.instance.isShiftPressed ||
        keys.contains(LogicalKeyboardKey.shiftLeft) ||
        keys.contains(LogicalKeyboardKey.shiftRight);
  }

  void _insertNewline() {
    final value = controller.value;
    final start = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final end = value.selection.isValid ? value.selection.end : start;
    final text = value.text.replaceRange(start, end, '\n');
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + 1),
      composing: TextRange.empty,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        final arrow = key == LogicalKeyboardKey.arrowUp
            ? onUp
            : key == LogicalKeyboardKey.arrowDown
            ? onDown
            : key == LogicalKeyboardKey.tab
            ? onTab
            : null;
        if (arrow != null) {
          arrow();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape &&
            event is KeyDownEvent &&
            onEscape != null) {
          onEscape!();
          return KeyEventResult.handled;
        }
        final enter =
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter;
        if (!enter) return KeyEventResult.ignored;
        // Desktop TextFields do not insert a newline on their own here.
        if (_shiftHeld) {
          if (controller.text.isEmpty) return KeyEventResult.handled;
          _insertNewline();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent) onSend();
        return KeyEventResult.handled;
      },
      child: child,
    );
  }
}
