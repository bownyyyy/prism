import 'package:flutter/material.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_editor_target.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_layout.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

class PrismSearchBar extends StatefulWidget {
  const PrismSearchBar({
    super.key,
    this.controller,
    this.focusNode,
    this.hint = '搜索',
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.trailing,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String hint;
  final ValueChanged<String>? onChanged, onSubmitted;
  final bool autofocus;
  final Widget? trailing;

  @override
  State<PrismSearchBar> createState() => _PrismSearchBarState();
}

class _PrismSearchBarState extends State<PrismSearchBar> {
  TextEditingController? _localController;
  FocusNode? _localFocus;
  TextEditingController get _controller =>
      widget.controller ?? (_localController ??= TextEditingController());
  FocusNode get _focus => widget.focusNode ?? (_localFocus ??= FocusNode());

  @override
  void didUpdateWidget(PrismSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == null && oldWidget.controller != null) {
      _controller.value = oldWidget.controller!.value;
    }
  }

  @override
  void dispose() {
    _localController?.dispose();
    _localFocus?.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    focusEditor(_focus);
    widget.onChanged?.call('');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final style = PrismTypography.ui(PrismSize.input.sp, color: t.ink1, height: 1.3);
    final height = context.handset ? 44.0 : 40.0;
    return EditorTarget(
      focus: _focus,
      child: ListenableBuilder(
        listenable: Listenable.merge([_controller, _focus]),
        child: TextField(
          controller: _controller,
          focusNode: _focus,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
          autofocus: widget.autofocus,
          autocorrect: false,
          textInputAction: TextInputAction.search,
          style: style,
          cursorWidth: 1.5,
          cursorColor: t.accent,
          decoration: InputDecoration.collapsed(
            hintText: widget.hint,
            hintStyle: style.copyWith(color: t.ink3),
          ),
        ),
        builder: (context, field) => AnimatedContainer(
          duration: PrismMotion.duration(context, PrismMotion.hover),
          curve: PrismMotion.hoverCurve,
          constraints: BoxConstraints(minHeight: height),
          decoration: BoxDecoration(color: t.subtle, borderRadius: BorderRadius.circular(11)),
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: _focus.hasFocus ? t.accent : t.line, width: context.hairline),
            borderRadius: BorderRadius.circular(11),
          ),
          padding: const EdgeInsets.only(left: 12, right: 6),
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                PrismIcon(PrismIcons.search, color: t.ink3),
                const SizedBox(width: 8),
                Expanded(child: field!),
                if (_controller.text.isNotEmpty)
                  PrismIconButton(icon: PrismIcons.close, label: '清空搜索', onPressed: _clear),
                if (widget.trailing != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .4),
                    child: SingleChildScrollView(
                      primary: false,
                      scrollDirection: Axis.horizontal,
                      child: widget.trailing,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
