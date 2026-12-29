import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

enum PrismComposerMode { mixed, note, chat }

typedef PrismSaveNote = void Function(String text, {required bool localOnly});

/// Ownership of the draft stays with the caller. Dictation may change the
/// controller, but only an explicit button or shortcut invokes a submission.
class PrismOmnibox extends StatefulWidget {
  const PrismOmnibox({
    super.key,
    required this.controller,
    required this.onSend,
    required this.onSave,
    required this.localOnly,
    required this.onLocalOnlyChanged,
    required this.onVoice,
    required this.onAttach,
    this.attachment,
    this.onRemoveAttachment,
    this.focusNode,
    this.busy = false,
    this.mode = PrismComposerMode.mixed,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final ValueChanged<String> onSend;
  final PrismSaveNote onSave;
  final bool localOnly;
  final ValueChanged<bool> onLocalOnlyChanged;
  final VoidCallback? onVoice;
  final VoidCallback? onAttach;
  final String? attachment;
  final VoidCallback? onRemoveAttachment;
  final bool busy;
  final PrismComposerMode mode;

  @override
  State<PrismOmnibox> createState() => _PrismOmniboxState();
}

class _PrismOmniboxState extends State<PrismOmnibox> {
  bool _focused = false;

  bool get _ready {
    final value = widget.controller.value;
    return !widget.busy &&
        (!value.isComposingRangeValid || value.composing.isCollapsed) &&
        (value.text.trim().isNotEmpty || widget.attachment != null);
  }

  void _send() {
    if (widget.mode == PrismComposerMode.note) return _save();
    if (_ready && !widget.localOnly) widget.onSend(widget.controller.text);
  }

  void _save() {
    if (_ready && widget.mode != PrismComposerMode.chat) {
      widget.onSave(widget.controller.text, localOnly: widget.localOnly);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    const radius = 14.0;
    return CustomPaint(
      foregroundPainter: context.topLight(radius, elevated: true),
      child: AnimatedContainer(
        duration: PrismMotion.duration(context, PrismMotion.hover),
        curve: PrismMotion.hoverCurve,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 9),
        decoration: BoxDecoration(
          color: t.elevated,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: _focused ? t.accent : t.line2, width: context.hairline),
          boxShadow: [
            ...t.floatShadow,
            if (_focused) BoxShadow(color: t.accentSoft, spreadRadius: 3),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.attachment != null)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: t.subtle,
                      border: Border.all(color: t.line, width: context.hairline),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              widget.attachment!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink2),
                            ),
                          ),
                          PrismIconButton(
                            icon: PrismIcons.close,
                            label: '移除附件',
                            size: PrismIcon.small,
                            onPressed: widget.busy ? null : widget.onRemoveAttachment,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 2, 2, 9),
              child: Focus(
                canRequestFocus: false,
                onFocusChange: (value) => setState(() => _focused = value),
                child: CallbackShortcuts(
                  bindings: <ShortcutActivator, VoidCallback>{
                    for (final key in [
                      LogicalKeyboardKey.enter,
                      LogicalKeyboardKey.numpadEnter,
                    ]) ...{
                      SingleActivator(key, control: true, includeRepeats: false): _send,
                      SingleActivator(key, control: true, shift: true, includeRepeats: false):
                          _save,
                    },
                  },
                  child: TextField(
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    minLines: 1,
                    maxLines: 6,
                    readOnly: widget.busy,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    cursorColor: t.accent,
                    cursorWidth: 1.5,
                    style: PrismTypography.chat.copyWith(color: t.ink1),
                    decoration: InputDecoration.collapsed(
                      hintText: widget.localOnly
                          ? '写一条仅存本机的笔记…'
                          : switch (widget.mode) {
                              PrismComposerMode.note => '随手记下这一刻…',
                              PrismComposerMode.chat => '发消息给 AI 助手…',
                              PrismComposerMode.mixed => '输入消息发给助手，或直接保存为笔记…',
                            },
                      hintStyle: PrismTypography.chat.copyWith(color: t.ink3),
                    ),
                  ),
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: widget.controller,
              builder: (context, value, child) => LayoutBuilder(
                builder: (context, box) {
                  final size = PrismSize.button.sp;
                  final scale = MediaQuery.textScalerOf(context).scale(size) / size;
                  final narrow = box.maxWidth < 350 * scale;
                  final tools = Wrap(
                    spacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PrismButton(
                        label: '语音',
                        leading: PrismIcons.microphone,
                        style: PrismButtonStyle.voice,
                        tooltip: '听写后可继续编辑',
                        onPressed: widget.busy ? null : widget.onVoice,
                      ),
                      PrismIconButton(
                        icon: PrismIcons.attachment,
                        label: '添加附件或照片',
                        onPressed: widget.busy ? null : widget.onAttach,
                      ),
                      if (widget.mode != PrismComposerMode.chat)
                        PrismFilterChip(
                          label: '仅本机',
                          icon: PrismIcons.lock,
                          selected: widget.localOnly,
                          onSelected: widget.busy ? null : widget.onLocalOnlyChanged,
                        ),
                    ],
                  );
                  final save = PrismButton(
                    label: '存笔记',
                    style: widget.mode == PrismComposerMode.note
                        ? PrismButtonStyle.primary
                        : PrismButtonStyle.secondary,
                    pill: !narrow,
                    stretch: narrow,
                    tooltip: widget.mode == PrismComposerMode.note
                        ? '存笔记  Ctrl + Enter'
                        : '存笔记  Ctrl + Shift + Enter',
                    onPressed: _ready ? _save : null,
                  );
                  final send = PrismButton(
                    label: '发送',
                    pill: !narrow,
                    stretch: narrow,
                    trailing: PrismIcons.arrowUp,
                    tooltip: widget.localOnly ? '仅本机的笔记不会发给助手' : '发送  Ctrl + Enter',
                    onPressed: _ready && !widget.localOnly ? _send : null,
                  );
                  if (narrow) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        tools,
                        const SizedBox(height: 6),
                        if (widget.mode == PrismComposerMode.note)
                          save
                        else if (widget.mode == PrismComposerMode.chat)
                          send
                        else if (box.maxWidth < 168 * scale)
                          Column(mainAxisSize: MainAxisSize.min, spacing: 6, children: [save, send])
                        else
                          Row(
                            children: [
                              Expanded(child: save),
                              const SizedBox(width: 8),
                              Expanded(child: send),
                            ],
                          ),
                      ],
                    );
                  }
                  return Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      tools,
                      Wrap(
                        spacing: 5,
                        children: [
                          if (widget.mode != PrismComposerMode.chat) save,
                          if (widget.mode != PrismComposerMode.note) send,
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
