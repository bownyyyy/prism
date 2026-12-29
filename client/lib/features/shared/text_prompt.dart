import 'package:flutter/material.dart';
import 'package:prism_client/shell/ui.dart';

/// A versioned mutation is performed by the caller only after confirmation.
class TextPrompt extends StatefulWidget {
  const TextPrompt(
    this.title, {
    super.key,
    this.initial = '',
    this.hint = '',
    this.description,
    this.lines = 1,
    this.action = '确定',
  });
  final String title, initial, hint, action;
  final String? description;
  final int lines;

  @override
  State<TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<TextPrompt> {
  late final _text = TextEditingController(text: widget.initial);

  void _confirm() {
    final value = _text.value;
    if (value.text.trim().isEmpty || value.isComposingRangeValid && !value.composing.isCollapsed) {
      return;
    }
    Navigator.pop(context, value.text.trim());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 14,
    children: [
      Text(widget.title, style: PrismTypography.section),
      if (widget.description != null)
        label(widget.description!, lines: null, color: context.prism.ink2),
      Field(
        controller: _text,
        hint: widget.hint,
        autofocus: true,
        lines: widget.lines,
        minLines: widget.lines > 1 ? 3 : 1,
        onChanged: (_) => setState(() {}),
        onSubmitted: widget.lines == 1 ? (_) => _confirm() : null,
      ),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 6,
        children: [
          PrismButton(
            label: '取消',
            style: PrismButtonStyle.ghost,
            onPressed: () => Navigator.pop(context),
          ),
          PrismButton(label: widget.action, onPressed: _text.text.trim().isEmpty ? null : _confirm),
        ],
      ),
    ],
  );
}
