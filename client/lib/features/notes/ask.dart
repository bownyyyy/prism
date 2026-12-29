import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/chat.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

final _contextProvider = FutureProvider.autoDispose.family<ConversationObject?, String>(
  (ref, id) => ref.watch(libraryProvider).request(FindContextConversation(id)),
);

class AskPane extends ConsumerWidget {
  const AskPane({super.key, required this.id, this.topic = false, this.collection = false});
  final String id;
  final bool topic, collection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final note = ref.watch(objectProvider(id)).valueOrNull;
    final access = ref.watch(noteAccessProvider(id));
    final allowed = access.valueOrNull == true && note != null && !note.local;
    final provider = _contextProvider(id);
    final result = allowed ? ref.watch(provider) : null;
    final chat = result?.valueOrNull;
    final name = note == null ? '' : String.fromCharCodes(objectTitle(note).runes.take(42));
    final empty =
        chat == null ||
        ref.watch(
          conversationProvider((
            id: chat.id,
            offset: 0,
            anchor: null,
          )).select((s) => s.valueOrNull?.messages.isEmpty == true),
        );
    final summary = PrismCard(
      subtle: true,
      child: Text(
        name,
        style: PrismTypography.cardTitle,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
    );
    final input = allowed
        ? _AskBox(
            key: ValueKey((id, note.v)),
            id: id,
            version: note.v,
            title: '${objectLabel(note.type)}问答 · $name',
            standalone: !const {'record', 'topic'}.contains(note.type),
            name: name,
            conversationId: chat?.id,
            empty: empty,
          )
        : null;
    return WorkspacePane(
      key: const ValueKey('ask-pane'),
      header: PrismPageHeader(
        compact: true,
        window: topic || collection || context.narrow,
        title: '问 AI',
        actions: [
          if (chat != null)
            PrismIconButton(
              icon: PrismIcons.expand,
              label: '打开完整对话',
              onPressed: () => context.go(chatPath(chat.id)),
            ),
          PrismIconButton(
            icon: PrismIcons.close,
            label: '收起问答',
            onPressed: () => context.go(
              topic
                  ? topicPath(id)
                  : collection
                  ? collectionPath(id)
                  : notePath(id),
            ),
          ),
        ],
      ),
      child: !allowed
          ? (access.isLoading ? const SizedBox.shrink() : const NoticeView('暂时无法引用'))
          : result?.hasError == true
          ? NoticeView(
              '暂时无法打开问答',
              action: PrismButton(label: '重试', onPressed: () => ref.invalidate(provider)),
            )
          : result?.hasValue != true
          ? const SizedBox.shrink()
          : chat == null
          ? LayoutBuilder(
              builder: (context, box) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.all(16),
                      child: summary,
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * .8),
                    child: SingleChildScrollView(primary: false, child: input),
                  ),
                ],
              ),
            )
          : ConversationPane(
              key: ValueKey(chat.id),
              id: chat.id,
              contextSummary: summary,
              contextComposer: input,
            ),
    );
  }
}

class _AskBox extends ConsumerStatefulWidget {
  const _AskBox({
    super.key,
    required this.id,
    required this.version,
    required this.conversationId,
    required this.title,
    required this.empty,
    required this.standalone,
    required this.name,
  });
  final String id, title, name;
  final String? conversationId;
  final int version;
  final bool empty, standalone;
  @override
  ConsumerState<_AskBox> createState() => _AskBoxState();
}

class _AskBoxState extends ConsumerState<_AskBox> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  late final keyName = 'ask:${widget.id}:v${widget.version}';
  bool _ready = false, _sending = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send([String? starter]) async {
    if (_sending || _text.value.isComposingRangeValid && !_text.value.composing.isCollapsed) return;
    final note = ref.read(objectProvider(widget.id)).valueOrNull;
    final draft = ref.read(captureProvider(keyName));
    if (note == null ||
        note.local ||
        note.v != widget.version ||
        ref.read(noteAccessProvider(widget.id)).valueOrNull != true ||
        !draft.ready ||
        draft.busy) {
      return;
    }
    if (starter != null) {
      _text.text = starter;
      draft.update({'text': starter});
    }
    if (!draft.canSend) return;
    final library = ref.read(libraryProvider);
    setState(() => _sending = true);
    try {
      // Only records and topics have a persistent contextId. Other sources
      // start a normal conversation atomically with their first referenced turn.
      final conversationId =
          widget.conversationId ??
          (widget.standalone
              ? PrismIds.operationId()
              : (await library.request(
                  EnsureContextConversation(widget.id, title: widget.title),
                )).id);
      final sent = await draft.submit(
        send: true,
        source: note.ref,
        conversationId: conversationId,
        createConversation: widget.standalone,
      );
      if (!mounted || sent == null) return;
      _text.clear();
      if (widget.standalone) {
        navigate(context, ref, chatPath(conversationId));
      } else if (widget.conversationId == null) {
        ref.invalidate(_contextProvider(widget.id));
      }
    } catch (e) {
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _voice() {
    unawaited(
      openVoiceSheet(
        context,
        insert: (s) {
          if (!mounted) return;
          final selection = _text.selection;
          final start = selection.isValid ? selection.start : _text.text.length;
          _text.value = TextEditingValue(
            text: _text.text.replaceRange(start, selection.isValid ? selection.end : start, s),
            selection: TextSelection.collapsed(offset: start + s.length),
          );
          ref.read(captureProvider(keyName)).update({'text': _text.text});
          focusEditor(_focus);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(captureProvider(keyName));
    if (draft.ready && !_ready) {
      _text.text = widget.standalone && draft.text.isEmpty ? '关于「${widget.name}」，' : draft.text;
      _ready = true;
    }
    final enabled = draft.ready && !draft.busy && !_sending;
    return EditorTarget(
      focus: _focus,
      enabled: enabled,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            if (widget.empty && draft.text.isEmpty)
              Wrap(
                spacing: 5,
                runSpacing: 4,
                children: [
                  for (final s in ['总结要点', '关联旧笔记', '提炼待办'])
                    PrismButton(
                      label: s,
                      pill: true,
                      style: PrismButtonStyle.secondary,
                      onPressed: enabled ? () => _send(s) : null,
                    ),
                ],
              ),
            Field(
              key: const ValueKey('ask-input'),
              focus: _focus,
              controller: _text,
              lines: 5,
              hint: '问 Prism…',
              active: enabled,
              action: TextInputAction.send,
              onChanged: (s) => draft.update({'text': s}),
              onSubmitted: (_) => _send(),
              leading: PrismIconButton(
                icon: PrismIcons.microphone,
                label: '语音输入',
                onPressed: enabled ? _voice : null,
              ),
              end: PrismIconButton(
                icon: PrismIcons.arrowUp,
                label: '发送问题',
                onPressed: enabled && draft.canSend ? _send : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
