import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/design_system/components/prism_omnibox.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

class MainComposer extends ConsumerStatefulWidget {
  const MainComposer({super.key, this.conversationId, this.onSent});
  final String? conversationId;
  final VoidCallback? onSent;
  @override
  ConsumerState<MainComposer> createState() => _MainComposerState();
}

class _MainComposerState extends ConsumerState<MainComposer> {
  bool get _chat => widget.conversationId != null;
  late final _key = _chat ? DraftKeys.chat(widget.conversationId!) : DraftKeys.main;
  late final _draft = ref.read(captureProvider(_key));
  late final _text = PrismMarkdownEditingController(
    text: _draft.text,
    mode: _chat ? PrismMarkdownMode.chat : PrismMarkdownMode.reading,
  );
  bool _loaded = false;
  final _focus = FocusNode();
  bool _hadKeyboard = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = context.ime;
    if (_hadKeyboard && !visible && context.handset && _focus.hasFocus) {
      // Back can close just the keyboard. Collapse an empty editor after
      // layout while keeping the selection in an existing draft.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_hadKeyboard &&
            _focus.hasFocus &&
            _text.text.isEmpty &&
            !_draft.busy &&
            !_draft.hasMedia &&
            !_draft.local) {
          _focus.unfocus();
        }
      });
    }
    _hadKeyboard = visible;
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(_changed);
  }

  void _changed() {
    if (_text.text != _draft.text) _draft.update({'text': _text.text});
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final send = _chat;
    final editing = _text.value;
    if (editing.isComposingRangeValid && !editing.composing.isCollapsed) return;
    final saved = await attempt(
      context,
      () => _draft.submit(
        send: send,
        conversationId: widget.conversationId ?? PrismConstants.mainConversationId,
        origin: send ? null : RecordOrigin.personal,
        expressed: send ? null : ref.read(clockProvider).utcIso(),
      ),
    );
    if (!mounted || saved == null) return;
    _text.clear();
    if (send) widget.onSent?.call();
    if (!send) notice(context, saved.local ? '已存为仅本机笔记' : '已存为笔记');
    if (context.handset) {
      _focus.unfocus();
    } else {
      focusEditor(_focus);
    }
  }

  Future<void> _attach() async {
    await attempt(context, () => _draft.attach());
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(captureProvider(_key));
    if (draft.ready && !_loaded) {
      _loaded = true;
      if (_text.text != draft.text) _text.text = draft.text;
    }
    final mobile = context.handset;
    final t = context.prism;
    void voice() => unawaited(
      openVoiceSheet(
        context,
        insert: (text) {
          if (!mounted) return;
          final selection = _text.selection;
          final a = selection.isValid ? selection.start : _text.text.length;
          final b = selection.isValid ? selection.end : a;
          _text.value = TextEditingValue(
            text: _text.text.replaceRange(a, b, text),
            selection: TextSelection.collapsed(offset: a + text.length),
          );
          focusEditor(_focus);
        },
      ),
    );
    final box = PrismOmnibox(
      mode: _chat ? PrismComposerMode.chat : PrismComposerMode.note,
      controller: _text,
      focusNode: _focus,
      busy: !draft.ready || draft.busy,
      onSend: (_) => unawaited(_submit()),
      onSave: (_, {required localOnly}) => unawaited(_submit()),
      localOnly: draft.local,
      onLocalOnlyChanged: (v) => draft.update({'local': v}),
      onVoice: voice,
      onAttach: _attach,
      attachment: draft.attachment,
      onRemoveAttachment: () => draft.update({}, clearMedia: true),
    );
    final mobileBox = ListenableBuilder(
      listenable: _focus,
      builder: (context, _) {
        final expanded =
            _focus.hasFocus ||
            _text.text.isNotEmpty ||
            draft.hasMedia ||
            draft.local ||
            context.ime;
        final surface = Container(
          decoration: context.surface(
            fill: t.subtle,
            radius: 14,
            stroke: _focus.hasFocus ? t.accent : t.line,
          ),
          padding: const EdgeInsets.fromLTRB(11, 4, 7, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (draft.attachment != null)
                Row(
                  children: [
                    Expanded(child: label(draft.attachment!)),
                    PrismIconButton(
                      icon: PrismIcons.close,
                      label: '移除附件',
                      onPressed: () => draft.update({}, clearMedia: true),
                    ),
                  ],
                ),
              Row(
                children: [
                  Expanded(
                    child: CallbackShortcuts(
                      bindings: {
                        const SingleActivator(
                          LogicalKeyboardKey.enter,
                          control: true,
                          includeRepeats: false,
                        ): () =>
                            unawaited(_submit()),
                        const SingleActivator(
                          LogicalKeyboardKey.enter,
                          control: true,
                          shift: true,
                          includeRepeats: false,
                        ): () =>
                            unawaited(_submit()),
                      },
                      child: TextField(
                        controller: _text,
                        focusNode: _focus,
                        readOnly: !draft.ready || draft.busy,
                        canRequestFocus: draft.ready && !draft.busy,
                        minLines: 1,
                        maxLines: 4,
                        style: PrismTypography.input.copyWith(color: t.ink1),
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        decoration: InputDecoration.collapsed(
                          hintText: _chat
                              ? '发消息给 AI 助手…'
                              : draft.local
                              ? '仅本机笔记…'
                              : '随手记下这一刻…',
                          hintStyle: PrismTypography.input.copyWith(color: t.ink3),
                        ),
                      ),
                    ),
                  ),
                  if (!expanded)
                    HoverTile(
                      touch: true,
                      onTap: draft.busy ? null : () => focusEditor(_focus),
                      padding: const EdgeInsets.all(5),
                      child: label(_chat ? '发送' : '存笔记', medium: true, color: t.ink2),
                    ),
                ],
              ),
              if (expanded)
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        PrismIconButton(
                          icon: PrismIcons.attachment,
                          label: '添加附件或照片',
                          onPressed: draft.busy ? null : _attach,
                        ),
                        PrismIconButton(
                          icon: PrismIcons.microphone,
                          label: '语音输入',
                          onPressed: !draft.ready || draft.busy ? null : voice,
                        ),
                        if (!_chat)
                          PrismFilterChip(
                            label: '仅本机',
                            selected: draft.local,
                            onSelected: (v) => draft.update({'local': v}),
                          ),
                      ],
                    ),
                    Wrap(
                      spacing: 5,
                      children: [
                        if (!_chat)
                          PrismButton(
                            label: '存笔记',
                            pill: true,
                            onPressed: draft.canSave ? _submit : null,
                          ),
                        if (_chat)
                          PrismButton(
                            label: '发送',
                            trailing: PrismIcons.arrowUp,
                            pill: true,
                            onPressed: draft.canSend ? _submit : null,
                          ),
                      ],
                    ),
                  ],
                ),
            ],
          ),
        );
        return EditorTarget(focus: _focus, enabled: draft.ready && !draft.busy, child: surface);
      },
    );
    return CaptureDrop(
      draft: draft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (draft.error != null) label(failureText(draft.error!), lines: null, color: t.ink2),
          mobile ? mobileBox : box,
        ],
      ),
    );
  }
}
