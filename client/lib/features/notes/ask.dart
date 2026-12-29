import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/today/assistant.dart';
import 'package:prism_client/features/today/work_controls.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

/// A contextual projection of prism:main. No duplicate conversations or
/// detached AI thread is created when the reading pane is closed.
class AskPane extends ConsumerWidget {
  const AskPane({super.key, required this.id, this.topic = false});
  final String id;
  final bool topic;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final height = MediaQuery.sizeOf(context).height;
    final available = (height - MediaQuery.viewInsetsOf(context).bottom).clamp(0.0, height);
    final note = ref.watch(objectProvider(id)).valueOrNull;
    final allowed = ref.watch(noteAccessProvider(id)).valueOrNull == true;
    final data = ref.watch(todayProvider).valueOrNull;
    final messages = data?.day.messages ?? const [];
    final linked = {
      for (final m in messages)
        if (m.evidence.any((r) => r.id == id && r.matches(note))) m.id,
    };
    final turns = messages
        .where((m) => linked.contains(m.id) || linked.contains(m.replyTo))
        .toList();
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
          PrismIconButton(
            icon: PrismIcons.close,
            label: '收起问答',
            onPressed: () => context.go(topic ? topicPath(id) : notePath(id)),
          ),
        ],
      ),
      child: !allowed || note == null
          ? NoticeView('暂时无法引用', detail: topic ? '请检查主题和原件的读取权限。' : '请检查这篇笔记的读取权限。')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ListView(
                      keyboardDismissBehavior: context.handset
                          ? ScrollViewKeyboardDismissBehavior.onDrag
                          : null,
                      shrinkWrap: true,
                      reverse: true,
                      padding: const EdgeInsets.all(14),
                      children: [
                        if (data != null)
                          for (final w in data.day.work)
                            if (w.status == 'running' && linked.contains(w.messageId)) LiveReply(w),
                        for (final m in turns.reversed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: MessageTurn(m, compact: true),
                          ),
                        if (turns.isEmpty)
                          Container(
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
                                label(
                                  '问题和回答也会出现在主对话中。',
                                  size: PrismSize.caption,
                                  lines: null,
                                  color: t.ink2,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: context.handset && context.ime ? available * .42 : height * .32,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    child: _AskBox(key: ValueKey('$id:${note.v}'), id: id, version: note.v),
                  ),
                ),
              ],
            ),
    );
  }
}

class _AskBox extends ConsumerStatefulWidget {
  const _AskBox({super.key, required this.id, required this.version});
  final String id;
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
      () => ref.read(captureProvider(keyName)).submit(send: true, source: note.ref),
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
