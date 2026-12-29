import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/chat.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

final _contextProvider = FutureProvider.autoDispose
    .family<ConversationObject, ({String id, String title})>(
      (ref, k) =>
          ref.watch(libraryProvider).request(EnsureContextConversation(k.id, title: k.title)),
    );

class AskPane extends ConsumerWidget {
  const AskPane({super.key, required this.id, this.topic = false});
  final String id;
  final bool topic;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final note = ref.watch(objectProvider(id)).valueOrNull;
    final allowed = ref.watch(noteAccessProvider(id)).valueOrNull == true;
    final name = note == null
        ? ''
        : note.title.trim().isNotEmpty
        ? note.title
        : note.text.trim().split('\n').first;
    final title = '${topic ? '主题' : '笔记'}问答 · ${String.fromCharCodes(name.runes.take(32))}';
    final provider = _contextProvider((id: id, title: title));
    final result = note != null && allowed ? ref.watch(provider) : null;
    final chat = result?.valueOrNull;
    return WorkspacePane(
      key: const ValueKey('ask-pane'),
      header: PaneBar(
        window: true,
        title: Row(
          spacing: 6,
          children: [
            const PrismLogo(width: 12),
            Expanded(child: label(topic ? '针对这个主题提问' : '针对这篇笔记提问', strong: true)),
          ],
        ),
        children: [
          if (chat != null)
            PrismIconButton(
              icon: PrismIcons.expand,
              label: '打开完整对话',
              onPressed: () => context.go(chatPath(chat.id)),
            ),
          PrismIconButton(
            icon: PrismIcons.close,
            label: '收起问答',
            onPressed: () => context.go(topic ? topicPath(id) : notePath(id)),
          ),
        ],
      ),
      child: !allowed || note == null
          ? NoticeView('暂时无法引用', detail: topic ? '请检查主题和原件的读取权限。' : '请检查这篇笔记的读取权限。')
          : result?.hasError == true
          ? NoticeView(
              '暂时无法打开问答',
              action: PrismButton(label: '重试', onPressed: () => ref.invalidate(provider)),
            )
          : chat == null
          ? const SizedBox.shrink()
          : ConversationPane(
              key: ValueKey(chat.id),
              id: chat.id,
              contextSummary: Container(
                padding: const EdgeInsets.all(11),
                decoration: context.surface(fill: t.subtle),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    label(
                      '将引用当前${topic ? '主题' : '笔记'} · v${note.v}',
                      color: t.ink3,
                      size: PrismSize.caption,
                    ),
                    Text(
                      note.title.isEmpty ? note.text : note.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: PrismTypography.serif(
                        PrismSize.body.sp,
                        weight: FontWeight.w500,
                        height: 1.55,
                      ),
                    ),
                    label('此处问答保存在独立对话中。', size: PrismSize.caption, lines: null, color: t.ink2),
                  ],
                ),
              ),
              contextComposer: _AskBox(
                key: ValueKey((chat.id, id, note.v)),
                id: id,
                version: note.v,
                conversationId: chat.id,
              ),
            ),
    );
  }
}

class _AskBox extends ConsumerStatefulWidget {
  const _AskBox({super.key, required this.id, required this.version, required this.conversationId});
  final String id, conversationId;
  final int version;
  @override
  ConsumerState<_AskBox> createState() => _AskBoxState();
}

class _AskBoxState extends ConsumerState<_AskBox> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  late final keyName = 'ask:${widget.id}:v${widget.version}';
  bool _ready = false;
  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_text.value.isComposingRangeValid && !_text.value.composing.isCollapsed) return;
    final note = ref.read(objectProvider(widget.id)).valueOrNull;
    if (note == null ||
        note.v != widget.version ||
        ref.read(noteAccessProvider(widget.id)).valueOrNull != true) {
      return;
    }
    final result = await attempt(
      context,
      () => ref
          .read(captureProvider(keyName))
          .submit(send: true, source: note.ref, conversationId: widget.conversationId),
    );
    if (mounted && result != null) _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(captureProvider(keyName));
    if (draft.ready && !_ready) {
      _text.text = draft.text;
      _ready = true;
    }
    return EditorTarget(
      focus: _focus,
      enabled: draft.ready && !draft.busy,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Field(
          key: const ValueKey('ask-input'),
          focus: _focus,
          controller: _text,
          lines: 5,
          hint: '针对这一页接着问…',
          active: draft.ready && !draft.busy,
          action: TextInputAction.send,
          onChanged: (s) => draft.update({'text': s}),
          onSubmitted: (_) => unawaited(_send()),
          end: PrismIconButton(
            icon: PrismIcons.arrowUp,
            label: '发送问题',
            onPressed: draft.canSend ? _send : null,
          ),
        ),
      ),
    );
  }
}
