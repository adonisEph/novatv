import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A text field designed for both touch screens and TV remotes.
///
/// The problem it solves: a stock [TextField] opens the on-screen keyboard
/// the moment it gains focus — including when focus arrives via d-pad
/// traversal. On Android TV the visible IME swallows every directional
/// key, so the user can never leave the field or reach anything above it.
/// The form becomes a trap.
///
/// The fix: the field starts *read-only* — gaining focus does not open the
/// keyboard, and vertical d-pad navigation keeps working (see
/// dpad_text_field_escape.dart). Pressing CENTER/ENTER (or tapping) puts
/// the field into editing mode and opens the keyboard. When focus leaves,
/// the field returns to read-only, so navigation stays free.
///
/// Touch users see no difference: a tap edits immediately, exactly like
/// a stock field.
class TvTextField extends StatefulWidget {
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool obscureText;
  final bool autofocus;

  /// Donne le focus au champ à l'ouverture de l'écran SANS passer en mode
  /// édition — contrairement à [autofocus] qui ouvre le clavier. Pour les
  /// écrans TV : l'utilisateur voit immédiatement où il est, et le clavier
  /// ne s'ouvre que s'il appuie sur le bouton central.
  final bool focusOnStart;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final String? Function(String?)? validator;

  const TvTextField({
    super.key,
    this.controller,
    this.decoration,
    this.keyboardType,
    this.textInputAction,
    this.obscureText = false,
    this.autofocus = false,
    this.focusOnStart = false,
    this.onSubmitted,
    this.onChanged,
    this.validator,
  });

  @override
  State<TvTextField> createState() => _TvTextFieldState();
}

class _TvTextFieldState extends State<TvTextField> {
  bool _editing = false;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    // Autofocused fields (e.g. search bars) start in editing mode — the
    // user explicitly opened them, so the keyboard should appear at once.
    _editing = widget.autofocus;
    _focusNode = FocusNode(onKeyEvent: _onKeyEvent);
    _focusNode.addListener(_onFocusChange);
    if (widget.focusOnStart && !widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (_editing || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {
      setState(() => _editing = true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onFocusChange() {
    if (!_focusNode.hasFocus && _editing) {
      setState(() => _editing = false);
    }
  }

  void _startEditing() {
    if (!_editing) setState(() => _editing = true);
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: widget.controller,
      focusNode: _focusNode,
      readOnly: !_editing,
      showCursor: _editing,
      decoration: widget.decoration,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      obscureText: widget.obscureText,
      autofocus: widget.autofocus,
      onFieldSubmitted: widget.onSubmitted,
      onChanged: widget.onChanged,
      validator: widget.validator,
      onTap: _startEditing,
    );
  }
}
