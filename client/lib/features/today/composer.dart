import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/design_system/components/prism_omnibox.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/features/shared/actions.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

class MainComposer extends ConsumerStatefulWidget {
  const MainComposer({
    super.key,
    this.conversationId,
    this.waiting,
    this.onSent,
    this.autofocus = false,
  });
  final String? conversationId;
  final WorkObject? waiting;
  final VoidCallback? onSent;
  final bool autofocus;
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
  bool _autofocused = false;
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
    if (_text.text == _draft.text) return;
    _draft.update({'text': _text.text});
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool send}) async {
    if (send ? !_draft.canSend : _chat || !_draft.canSave) return;
    final editing = _text.value;
    if (editing.isComposingRangeValid && !editing.composing.isCollapsed) return;
    final waiting = widget.waiting;
    final reply =
        send &&
        waiting != null &&
        waiting.actionsAt(ref.read(clockProvider).now).contains(WorkAction.reply);
    final saved = await attempt(
      context,
      () => _draft.submit(
        send: send,
        replyTo: reply ? waiting : null,
        conversationId: widget.conversationId ?? PrismConstants.mainConversationId,
        origin: send ? null : RecordOrigin.personal,
        expressed: send ? null : ref.read(clockProvider).utcIso(),
      ),
    );
    if (!mounted || saved == null) return;
    _text.clear();
    if (send && !_chat) {
      navigate(context, ref, chatPath(PrismConstants.mainConversationId));
      return;
    }
    if (send) widget.onSent?.call();
    if (!send) {
      notice(
        context,
        saved.local ? '已存为仅本机笔记' : '已存为笔记',
        duration: Duration(seconds: context.handset ? 1 : 3),
      );
    }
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
    // The draft may still be loading when a launcher shortcut opens a chat.
    // Request focus once, after the field becomes editable, including on a warm route.
    if (!widget.autofocus) _autofocused = false;
    if (widget.autofocus && !_autofocused && draft.ready && !draft.busy) {
      _autofocused = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.autofocus) focusEditor(_focus);
      });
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
      mode: _chat ? PrismComposerMode.chat : PrismComposerMode.mixed,
      controller: _text,
      focusNode: _focus,
      busy: !draft.ready || draft.busy,
      onSend: (_) => unawaited(_submit(send: true)),
      onSave: (_, {required localOnly}) => unawaited(_submit(send: false)),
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
        final ready = draft.ready && !draft.busy;
        final actions = Wrap(
          spacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_chat)
              PrismButton(
                label: '发送',
                pill: true,
                onPressed: draft.canSend
                    ? () => _submit(send: true)
                    : (!expanded && ready ? () => focusEditor(_focus) : null),
              )
            else ...[
              HoverTile(
                touch: true,
                radius: 999,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                onTap: draft.canSave
                    ? () => _submit(send: false)
                    : (!expanded && ready ? () => focusEditor(_focus) : null),
                child: label('存笔记', medium: true, color: t.ink2),
              ),
              AskButton(
                onPressed: draft.canSend
                    ? () => _submit(send: true)
                    : (!expanded && ready ? () => focusEditor(_focus) : null),
              ),
            ],
          ],
        );
        final stacked = expanded || context.screenWidth < 350 * context.scale;
        final surface = Container(
          decoration: context.surface(
            fill: t.subtle,
            radius: 16,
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
                            unawaited(_submit(send: true)),
                        const SingleActivator(
                          LogicalKeyboardKey.enter,
                          control: true,
                          shift: true,
                          includeRepeats: false,
                        ): () =>
                            unawaited(_submit(send: _chat)),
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
                              ? '发消息给 Prism…'
                              : draft.local
                              ? '仅本机笔记…'
                              : '记一笔，或问 Prism…',
                          hintStyle: PrismTypography.input.copyWith(color: t.ink3),
                        ),
                      ),
                    ),
                  ),
                  if (!stacked) actions,
                ],
              ),
              if (stacked)
                Wrap(
                  alignment: expanded ? WrapAlignment.spaceBetween : WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (expanded)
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
                              onSelected: !ready ? null : (v) => draft.update({'local': v}),
                            ),
                        ],
                      ),
                    actions,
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
