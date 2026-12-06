import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Lets DPAD_UP / DPAD_DOWN escape single-line text fields on TV.
///
/// The problem: Flutter's [EditableText] consumes every directional arrow
/// for cursor control. Inside a single-line field, UP and DOWN have no
/// cursor meaning, yet they are still swallowed — so on a TV remote the
/// user is trapped inside the first text field and can never reach the
/// rest of the form. This is the classic "unusable on Android TV" bug of
/// most Flutter IPTV apps.
///
/// The fix: a HardwareKeyboard-level handler that runs *before* the focus
/// system. When the primary focus is inside a single-line editable text
/// and UP/DOWN is pressed, we move the focus in that direction ourselves
/// and swallow the event. LEFT/RIGHT are never touched — they keep their
/// cursor meaning.
///
/// Multi-line fields are not affected (none exist in this app, and there
/// UP/DOWN genuinely move the cursor).
bool dpadTextFieldEscapeHandler(KeyEvent event) {
  if (event is! KeyDownEvent) return false;

  final direction = switch (event.logicalKey) {
    LogicalKeyboardKey.arrowUp => TraversalDirection.up,
    LogicalKeyboardKey.arrowDown => TraversalDirection.down,
    _ => null,
  };
  if (direction == null) return false;

  final focus = FocusManager.instance.primaryFocus;
  final context = focus?.context;
  if (focus == null || context == null) return false;

  // Is the focused node inside an EditableText? The focus context may
  // *be* the EditableText element itself, so check it before ancestors.
  EditableText? editable;
  if (context is Element && context.widget is EditableText) {
    editable = context.widget as EditableText;
  } else {
    context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is EditableText) {
        editable = widget;
        return false;
      }
      return true;
    });
  }
  final target = editable;
  if (target == null) return false;

  // Multi-line fields keep their vertical cursor movement.
  if (target.maxLines != 1) return false;

  // When the soft keyboard is open, the IME consumes d-pad events itself —
  // this handler only ever sees them when the keyboard is hidden.
  final moved = focus.focusInDirection(direction);
  assert(() {
    debugPrint('dpad-escape: direction=$direction moved=$moved');
    return true;
  }());
  return moved;
}
