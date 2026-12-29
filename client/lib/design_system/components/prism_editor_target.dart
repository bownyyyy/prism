import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:prism_client/design_system/prism_layout.dart';

/// Android Back can hide the IME while the editor still owns primary focus.
/// Let EditableText reattach its client if a read-only interval closed it.
void focusEditor(FocusNode focus) {
  if (!focus.canRequestFocus) return;
  if (!focus.hasFocus) {
    focus.requestFocus();
    return;
  }
  final editor = focus.context?.findAncestorStateOfType<EditableTextState>();
  if (editor != null) {
    editor.requestKeyboard();
  } else if (focus.hasPrimaryFocus && focus.context != null) {
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.show'));
  }
}

/// Extend the field into its surrounding padding. Text selection and buttons
/// inside still win their own taps, and the wrapper never claims a drag.
class EditorTarget extends StatelessWidget {
  const EditorTarget({super.key, required this.focus, required this.child, this.enabled = true});
  final FocusNode focus;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!context.handset) return child;
    return TextFieldTapRegion(
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: enabled ? () => focusEditor(focus) : null,
        child: child,
      ),
    );
  }
}
