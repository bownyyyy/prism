import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/assistant/conversation_list.dart';
import 'package:prism_client/features/assistant/message_turn.dart';
import 'package:prism_client/features/assistant/note_proposal.dart';
import 'package:prism_client/features/shared/text_prompt.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/features/today/proposal.dart';
import 'package:prism_client/features/today/work_controls.dart';
import 'package:prism_client/shell/history_drawer.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class ChatWorkspace extends ConsumerStatefulWidget {
  const ChatWorkspace({super.key, this.conversationId, this.messageId});
  final String? conversationId, messageId;
  @override
  ConsumerState<ChatWorkspace> createState() => _ChatWorkspaceState();
}

class _ChatWorkspaceState extends ConsumerState<ChatWorkspace> {
  SearchHit? _match;
  String? _last;

  void _open(String id, {SearchHit? hit}) {
    _match = hit;
    _last = id;
    navigate(context, ref, chatPath(id, message: hit?.type == 'message' ? hit!.id : null));
  }

  void _back() {
    setState(() {
      _match = null;
      _last = null;
    });
    navigate(context, ref, '/assistant');
  }

  @override
  Widget build(BuildContext context) {
    final rows = ref
        .watch(conversationsProvider((query: '', archived: false, limit: 60)))
        .valueOrNull;
    // New messages or a pin can reorder the sidebar. Do not silently switch
    // the composer to a different conversation under the user's hands.
    if (rows != null && !rows.any((row) => row.id == _last)) _last = rows.firstOrNull?.id;
    return LayoutBuilder(
      builder: (context, box) {
        final split = box.maxWidth >= 720 && !context.narrow && context.scale <= 1.5;
        final id = widget.conversationId ?? (split ? _last : null);
        void create() => unawaited(createChat(context, ref, _open));
        final sidebar = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PaneBar(
              title: label('我的对话', strong: true),
              divider: false,
              children: [
                PrismButton(
                  key: const ValueKey('chat-create'),
                  leading: PrismIcons.plus,
                  label: '新建对话',
                  style: PrismButtonStyle.secondary,
                  onPressed: create,
                ),
                PrismIconButton(
                  icon: PrismIcons.history,
                  label: '历史会话',
                  onPressed: () => openHistory(context),
                ),
              ],
            ),
            Expanded(
              child: ConversationList(
                selectedId: id,
                onRemoved: (removed) {
                  if (removed == id) _back();
                },
                open: (row) => _open(row.id, hit: row.match),
              ),
            ),
          ],
        );
        final content = id == null
            ? NoticeView(
                '从一段新对话开始',
                icon: const PrismLogo(width: 24),
                action: PrismButton(label: '新建对话', onPressed: create),
              )
            : ConversationPane(
                key: ValueKey((id, widget.messageId)),
                id: id,
                messageId: widget.messageId,
                match: _match,
                back: split ? null : _back,
                onRemoved: _back,
                create: create,
              );
        if (!split) return id == null ? sidebar : content;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: (box.maxWidth * .29).clamp(258, 342),
              decoration: BoxDecoration(border: Border(right: context.edge)),
              child: sidebar,
            ),
            Expanded(child: content),
          ],
        );
      },
    );
  }
}

/// The same paged, version-aware stream is used for note/topic questions.
/// A contextual composer supplies its own revision guard and source reference.
class ConversationPane extends ConsumerStatefulWidget {
  const ConversationPane({
    super.key,
    required this.id,
    this.messageId,
    this.match,
    this.back,
    this.onRemoved,
    this.create,
    this.contextComposer,
    this.contextSummary,
  });
  final String id;
  final String? messageId;
  final SearchHit? match;
  final VoidCallback? back, onRemoved, create;
  final Widget? contextComposer, contextSummary;
  @override
  ConsumerState<ConversationPane> createState() => _ConversationPaneState();
}

class _ConversationPaneState extends ConsumerState<ConversationPane> {
  final _scroll = ScrollController();
  final _marker = GlobalKey();
  final _selected = <String, MessageObject>{};
  bool _multi = false, _busy = false, _follow = true, _located = false;
  late String? _anchor = widget.messageId;
  int _offset = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _locate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _marker.currentContext;
      if (_anchor != null && !_located && target != null) {
        _located = true;
        _follow = false;
        unawaited(Scrollable.ensureVisible(target, alignment: .25));
      } else if (_follow && _offset == 0 && _anchor == null) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _page(int offset) {
    setState(() {
      _anchor = null;
      _offset = offset;
      _follow = offset == 0;
    });
  }

  Future<void> _continue(List<MessageObject> messages) async {
    if (_busy) return;
    final selected = messages.where((m) => m.role == 'user' && m.text.trim().isNotEmpty);
    final initial = _multi
        ? selected.map((m) => m.text.trim()).join('\n\n')
        : selected.lastOrNull?.text ?? '';
    final draft = await sheetDialog<String>(
      context,
      TextPrompt(
        '新开续聊',
        initial: initial,
        hint: '概括想继续讨论的背景…',
        lines: 7,
        action: '创建并带入草稿',
        description: '核对要带入的背景。新对话只保留这段本机草稿，点击发送后 AI 才会收到。',
      ),
      width: 540,
    );
    if (draft == null || !mounted) return;
    setState(() => _busy = true);
    final next = await attempt(
      context,
      () => ref.read(libraryProvider).request(CreateConversation(title: '续聊', draft: draft)),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (next != null) navigate(context, ref, chatPath(next.id));
  }

  List<MessageObject> get _ordered =>
      _selected.values.toList()..sort((a, b) => a.created.compareTo(b.created));

  Future<void> _organize(bool ask) async {
    if (_busy || _selected.isEmpty) return;
    setState(() => _busy = true);
    final messages = _ordered;
    final saved = await (ask
        ? requestNoteProposal(context, ref, messages)
        : curateMessages(context, messages));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (saved) {
        _multi = false;
        _selected.clear();
        if (ask) {
          _offset = 0;
          _anchor = null;
          _follow = true;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final page = (id: widget.id, offset: _offset, anchor: _anchor);
    final state = ref.watch(conversationProvider(page));
    final detail = state.valueOrNull;
    final status = ref.watch(statusProvider).valueOrNull;
    final ready = status?.online == true && status?.bot == true;
    final t = context.prism;
    final compact = widget.contextComposer != null;
    if (detail == null) {
      return state.hasError
          ? NoticeView(
              '对话已移除或暂时不可用',
              action: PrismButton(label: '返回', onPressed: widget.onRemoved ?? widget.back),
            )
          : const SizedBox.shrink();
    }
    final chat = detail.conversation;
    final messages = detail.messages;
    final plans = [
      for (final item in detail.artifacts)
        if (item.kind == 'plan') (artifact: item, adopted: detail.adoptedPlans.contains(item.id)),
    ];
    final proposals = detail.artifacts.where(
      (a) => a.isNoteProposal && a.proposalStatus != 'dismissed',
    );
    final targets = <String, List<ArtifactObject>>{};
    final trailing = <ArtifactObject>[];
    for (final proposal in proposals) {
      final match =
          messages.reversed
              .where((m) => m.role != 'user' && m.workId != null && m.workId == proposal.workId)
              .firstOrNull ??
          messages.reversed
              .where((m) => proposal.evidence.any((r) => r.matches(m) && r.id == m.id))
              .firstOrNull;
      if (match != null) {
        (targets[match.id] ??= []).add(proposal);
      } else if (detail.offset == 0) {
        trailing.add(proposal);
      }
    }
    final hit = widget.match;
    final latest = detail.offset == 0;
    _locate();
    final stream = NotificationListener<ScrollMetricsNotification>(
      onNotification: (event) {
        if (event.depth == 0 && _follow) _locate();
        return false;
      },
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (event) {
          if (event.depth == 0) _follow = event.metrics.extentAfter < 32;
          return false;
        },
        child: SingleChildScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: context.handset
              ? ScrollViewKeyboardDismissBehavior.onDrag
              : null,
          padding: EdgeInsets.symmetric(
            horizontal: compact || context.narrow ? 14 : 24,
            vertical: 14,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              if (detail.more)
                Align(
                  child: PrismButton(
                    label: '查看更早的消息',
                    style: PrismButtonStyle.quiet,
                    onPressed: () => _page(detail.offset + 60),
                  ),
                ),
              if (messages.isEmpty && detail.works.isEmpty && trailing.isEmpty)
                widget.contextSummary ??
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Center(child: label('在这里开始一段独立对话', color: t.ink3)),
                    ),
              for (final message in messages) ...[
                Container(
                  key: message.id == _anchor ? _marker : ValueKey(message.id),
                  decoration: message.id == _anchor
                      ? context.surface(fill: t.accentSoft, stroke: t.accent)
                      : null,
                  padding: message.id == _anchor ? const EdgeInsets.all(8) : null,
                  child: MessageTurn(
                    message,
                    activity: detail.activity,
                    plans: plans,
                    compact: compact,
                    canAsk: !chat.archived,
                    highlight: hit?.id == message.id && hit?.v == message.v ? hit?.passage : null,
                    selected: _multi ? _selected.containsKey(message.id) : null,
                    onSelect: _busy
                        ? null
                        : () => setState(() {
                            if (_selected.remove(message.id) == null) {
                              _selected[message.id] = message;
                            }
                          }),
                  ),
                ),
                for (final proposal in targets[message.id] ?? const <ArtifactObject>[])
                  NoteProposalCard(proposal, key: ValueKey(proposal.id)),
              ],
              if (latest) ...[
                for (final w in detail.works)
                  if (w.status == 'waiting')
                    Align(
                      alignment: Alignment.centerLeft,
                      child: PrismButton(
                        label: w.asksQuestion ? '查看待答任务 ›' : '查看等待条件 ›',
                        style: PrismButtonStyle.secondary,
                        onPressed: () => context.go(taskPath(w.id, reply: w.asksQuestion)),
                      ),
                    )
                  else
                    LiveReply(w, key: ValueKey('work:${w.id}')),
                for (final p in plans)
                  if (p.artifact.slots.isNotEmpty &&
                      !messages.any(
                        (m) =>
                            m.role != 'user' && m.workId != null && m.workId == p.artifact.workId,
                      ))
                    Proposal(
                      key: ValueKey((p.artifact.id, p.artifact.v)),
                      slots: p.artifact.slots,
                      source: p.artifact.ref,
                      adopted: p.adopted,
                    ),
                for (final a in trailing) NoteProposalCard(a, key: ValueKey(a.id)),
              ] else
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    PrismButton(
                      label: '查看较新消息',
                      style: PrismButtonStyle.ghost,
                      onPressed: () => _page(detail.offset - 60),
                    ),
                    PrismButton(
                      label: '回到最新',
                      style: PrismButtonStyle.ghost,
                      onPressed: () => _page(0),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    final header = PaneBar(
      leading: widget.back == null
          ? null
          : PrismIconButton(icon: PrismIcons.arrowLeft, label: '返回对话列表', onPressed: widget.back),
      title: Row(
        spacing: 6,
        children: [
          Semantics(label: ready ? '助手在线' : '助手未连接', child: dot(ready ? t.sigOk : t.ink3)),
          Expanded(child: label(conversationTitle(chat), strong: true)),
        ],
      ),
      children: [
        PrismButton(
          label: _multi ? '取消多选' : '多选整理',
          style: PrismButtonStyle.ghost,
          onPressed: _busy
              ? null
              : () => setState(() {
                  _multi = !_multi;
                  _selected.clear();
                }),
        ),
        if (!_multi && messages.isNotEmpty)
          if (context.narrow || context.scale > 1.3)
            PrismIconButton(
              icon: PrismIcons.arrowRight,
              label: '新开续聊',
              onPressed: _busy ? null : () => _continue(messages),
            )
          else
            PrismButton(
              label: '新开续聊',
              style: PrismButtonStyle.ghost,
              onPressed: _busy ? null : () => _continue(messages),
            ),
        if (widget.create != null)
          PrismIconButton(icon: PrismIcons.plus, label: '新建对话', onPressed: widget.create),
        ConversationActions(chat, onRemoved: widget.onRemoved ?? () {}),
      ],
    );
    final footer = _multi
        ? Wrap(
            spacing: 8,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              label('已选 ${_selected.length} 条', color: t.ink2, size: PrismSize.caption),
              PrismButton(
                label: '整理为笔记',
                onPressed: _busy || _selected.isEmpty ? null : () => _organize(false),
              ),
              PrismButton(
                label: '新开续聊',
                style: PrismButtonStyle.ghost,
                onPressed: _busy || _selected.isEmpty ? null : () => _continue(_ordered),
              ),
              if (!chat.archived)
                PrismButton(
                  label: '请 AI 提炼提案',
                  style: PrismButtonStyle.secondary,
                  onPressed: _busy || _selected.isEmpty ? null : () => _organize(true),
                ),
            ],
          )
        : chat.archived
        ? Center(
            child: PrismButton(
              label: '恢复对话',
              style: PrismButtonStyle.secondary,
              onPressed: () => attempt(
                context,
                () => ref
                    .read(libraryProvider)
                    .request(UpdateConversation(chat.id, chat.v, status: 'active')),
              ),
            ),
          )
        : widget.contextComposer ??
              MainComposer(
                key: ValueKey('composer-${chat.id}'),
                conversationId: chat.id,
                onSent: () => _page(0),
              );
    return LayoutBuilder(
      builder: (context, box) {
        final tight = box.maxHeight < 310;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!compact && !tight) header,
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: SizedBox.expand(child: SyncList(child: stream)),
                ),
              ),
            ),
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 820,
                  maxHeight: box.maxHeight * (tight ? .78 : .5),
                ),
                child: SingleChildScrollView(
                  primary: false,
                  padding: compact ? EdgeInsets.zero : const EdgeInsets.fromLTRB(14, 5, 14, 12),
                  child: footer,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
