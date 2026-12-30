import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/assistant/conversation_list.dart';
import 'package:prism_client/features/assistant/message_turn.dart';
import 'package:prism_client/features/assistant/note_proposal.dart';
import 'package:prism_client/features/assistant/reply.dart';
import 'package:prism_client/features/shared/text_prompt.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/features/today/proposal.dart';
import 'package:prism_client/features/today/work_controls.dart';
import 'package:prism_client/shell/history_drawer.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class ChatWorkspace extends ConsumerStatefulWidget {
  const ChatWorkspace({super.key, this.conversationId, this.messageId, this.autofocus = false});
  final String? conversationId, messageId;
  final bool autofocus;
  @override
  ConsumerState<ChatWorkspace> createState() => _ChatWorkspaceState();
}

class _ChatWorkspaceState extends ConsumerState<ChatWorkspace> {
  SearchHit? _match;

  void _open(String id, {SearchHit? hit}) {
    _match = hit;
    ref.read(activeChatProvider.notifier).state = id;
    navigate(context, ref, chatPath(id, message: hit?.type == 'message' ? hit!.id : null));
  }

  Future<void> _switchChat(String id) async {
    dismissEditor();
    await showPrismModalSheet<void>(
      context,
      Builder(
        builder: (sheet) {
          final media = MediaQuery.of(sheet);
          return SizedBox(
            height: ((media.size.height - media.viewInsets.bottom) * .78).clamp(220, 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('切换对话', style: PrismTypography.section)),
                    PrismButton(
                      key: const ValueKey('chat-create'),
                      label: '新建对话',
                      leading: PrismIcons.plus,
                      style: PrismButtonStyle.secondary,
                      onPressed: () {
                        Navigator.pop(sheet);
                        unawaited(createChat(context, ref, _open));
                      },
                    ),
                  ],
                ),
                Expanded(
                  child: ConversationList(
                    inSheet: true,
                    selectedId: id,
                    open: (row) {
                      Navigator.pop(sheet);
                      _open(row.id, hit: row.match);
                    },
                    onRemoved: (removed) {
                      if (removed == id) {
                        Navigator.pop(sheet);
                        _back();
                      }
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _back() {
    _match = null;
    ref.invalidate(activeChatProvider);
    navigate(context, ref, '/assistant');
  }

  @override
  Widget build(BuildContext context) {
    final last = ref.watch(activeChatProvider);
    final id = widget.conversationId ?? last ?? PrismConstants.mainConversationId;
    return LayoutBuilder(
      builder: (context, box) {
        final split = box.maxWidth >= 720 && !context.narrow && context.scale <= 1.5;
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
        final content = ConversationPane(
          key: ValueKey((id, widget.messageId)),
          id: id,
          messageId: widget.messageId,
          autofocus: widget.autofocus,
          match: _match,
          switchChat: split ? null : () => _switchChat(id),
          onRemoved: _back,
          create: create,
        );
        if (!split) return content;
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
    this.switchChat,
    this.onRemoved,
    this.create,
    this.contextComposer,
    this.contextSummary,
    this.autofocus = false,
  });
  final String id;
  final bool autofocus;
  final String? messageId;
  final SearchHit? match;
  final VoidCallback? switchChat, onRemoved, create;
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
    final draft = await showPrismModalSheet<String>(
      context,
      TextPrompt('新开续聊', initial: initial, hint: '概括想继续讨论的背景…', lines: 7, action: '创建并带入草稿'),
      desktopWidth: 540,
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

  Future<void> _start(String prompt) async {
    if (_busy) return;
    setState(() => _busy = true);
    await attempt(context, () => sendQuestion(ref, widget.id, prompt));
    if (mounted) setState(() => _busy = false);
  }

  void _toggleSelection() => setState(() {
    _multi = !_multi;
    _selected.clear();
  });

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
    // The main thread is materialized by the first saved message.
    final error = state.error;
    final emptyMain =
        widget.id == PrismConstants.mainConversationId &&
        (state.isLoading || error is WorkerFailure && error.code == FailureCode.stale);
    if (detail == null && !emptyMain) {
      return state.hasError
          ? NoticeView(
              '对话已移除或暂时不可用',
              action: PrismButton(label: '返回', onPressed: widget.onRemoved),
            )
          : const SizedBox.shrink();
    }
    final chat = detail?.conversation;
    final archived = chat?.archived ?? false;
    final messages = detail?.messages ?? const <MessageObject>[];
    final artifacts = detail?.artifacts ?? const <ArtifactObject>[];
    final works = detail?.works ?? const <WorkObject>[];
    final waiting = works.where((w) => w.asksQuestion).singleOrNull;
    final last = messages.lastOrNull;
    // Waiting questions and later answers can share one work id. Show its
    // proposal only once, on the most recent assistant turn for that work.
    final lastAssistant = {
      for (final message in messages)
        if (message.role == 'assistant' && message.workId != null) message.workId!: message.id,
    };
    final plans = [
      for (final item in artifacts)
        if (item.isPlan)
          (
            artifact: item,
            adopted: detail!.adoptedPlans.contains(item.id),
            canUndo: detail.undoablePlans.contains(item.id),
          ),
    ];
    final proposals = artifacts.where((a) => a.isNoteProposal && a.proposalStatus != 'dismissed');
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
      } else if (detail?.offset == 0) {
        trailing.add(proposal);
      }
    }
    final hit = widget.match;
    final latest = (detail?.offset ?? 0) == 0;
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
            horizontal: compact || context.narrow ? 16 : 24,
            vertical: 14,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              if (detail != null && detail.more)
                Align(
                  child: PrismButton(
                    label: '查看更早的消息',
                    style: PrismButtonStyle.quiet,
                    onPressed: () => _page(detail.offset + 60),
                  ),
                ),
              if (!state.isLoading && messages.isEmpty && works.isEmpty && trailing.isEmpty)
                widget.contextSummary ??
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        spacing: 18,
                        children: [
                          const PrismLogo(width: 30),
                          if (!archived)
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final prompt in ['梳理今日安排', '回顾最近笔记', '帮我想一个问题'])
                                  PrismButton(
                                    pill: true,
                                    label: prompt,
                                    style: PrismButtonStyle.secondary,
                                    onPressed: _busy ? null : () => _start(prompt),
                                  ),
                              ],
                            ),
                        ],
                      ),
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
                    activity: detail!.activity,
                    plans: lastAssistant[message.workId] == message.id ? plans : const [],
                    compact: compact,
                    canAsk: !archived,
                    highlight: hit?.id == message.id && hit?.v == message.v ? hit?.passage : null,
                    selected: _multi ? _selected.containsKey(message.id) : null,
                    onSelect: _busy
                        ? null
                        : () => setState(() {
                            _multi = true;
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
                for (final w in works)
                  if (w.asksQuestion)
                    WorkEditor(
                      w,
                      compact: true,
                      hideQuestionTitle:
                          w == works.first &&
                          last != null &&
                          last.role == 'assistant' &&
                          last.workId == w.id &&
                          last.text.trim() == w.question?.trim() &&
                          !targets.containsKey(last.id),
                      onOpen: () => context.go(taskPath(w.id)),
                    )
                  else if (w.status == 'waiting')
                    Align(
                      alignment: Alignment.centerLeft,
                      child: PrismButton(
                        label: '查看等待条件',
                        style: PrismButtonStyle.secondary,
                        onPressed: () => context.go(taskPath(w.id)),
                      ),
                    )
                  else
                    LiveReply(w, key: ValueKey('work:${w.id}')),
                for (final p in plans)
                  if (p.artifact.slots.isNotEmpty && !lastAssistant.containsKey(p.artifact.workId))
                    Proposal(
                      key: ValueKey((p.artifact.id, p.artifact.v)),
                      slots: p.artifact.slots,
                      source: p.artifact.ref,
                      adopted: p.adopted,
                      adoption: p.artifact.adoption,
                      canUndo: p.canUndo,
                    ),
                for (final a in trailing) NoteProposalCard(a, key: ValueKey(a.id)),
              ] else
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    PrismButton(
                      label: '查看较新消息',
                      style: PrismButtonStyle.ghost,
                      onPressed: () => _page(detail!.offset - 60),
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
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 7,
      children: [
        Semantics(label: ready ? '助手在线' : '助手未连接', child: dot(ready ? t.sigOk : t.ink3)),
        Flexible(child: label(chat == null ? '主对话' : conversationTitle(chat), strong: true)),
        if (widget.switchChat != null)
          PrismIcon(PrismIcons.chevronDown, size: PrismIcon.small, color: t.ink3),
      ],
    );
    final header = PaneBar(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      title: widget.switchChat == null
          ? title
          : Align(
              alignment: Alignment.centerLeft,
              child: HoverTile(
                key: const ValueKey('chat-switch'),
                hint: '切换对话',
                touch: true,
                radius: 999,
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
                fill: t.subtle,
                onTap: widget.switchChat,
                child: title,
              ),
            ),
      children: [
        if (_multi)
          PrismButton(
            label: '取消多选',
            style: PrismButtonStyle.ghost,
            onPressed: _busy ? null : _toggleSelection,
          )
        else ...[
          if (widget.switchChat != null && widget.create != null)
            PrismIconButton(icon: PrismIcons.plus, label: '新建对话', onPressed: widget.create),
          if (messages.isNotEmpty ||
              widget.switchChat != null ||
              widget.id != PrismConstants.mainConversationId)
            Builder(
              builder: (button) => PrismIconButton(
                key: ValueKey('chat-more-${widget.id}'),
                icon: PrismIcons.more,
                label: '更多',
                onPressed: _busy
                    ? null
                    : () => conversationMenu(
                        button,
                        ref,
                        chat,
                        onRemoved: widget.onRemoved ?? () {},
                        extra: [
                          if (messages.isNotEmpty) ...[
                            PrismActionItem(
                              label: '多选整理为笔记',
                              icon: PrismIcons.selectAll,
                              onTap: _toggleSelection,
                            ),
                            PrismActionItem(
                              label: '新开续聊',
                              icon: PrismIcons.plus,
                              onTap: () => _continue(messages),
                            ),
                          ],
                          if (widget.switchChat != null)
                            PrismActionItem(
                              label: '历史会话',
                              icon: PrismIcons.history,
                              onTap: () => openHistory(context),
                            ),
                        ],
                      ),
              ),
            ),
        ],
      ],
    );
    final footer = _multi
        ? Wrap(
            spacing: 8,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (compact)
                PrismButton(
                  label: '取消多选',
                  style: PrismButtonStyle.ghost,
                  onPressed: _busy ? null : _toggleSelection,
                ),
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
              if (!archived)
                PrismButton(
                  label: '请 AI 提炼为笔记',
                  style: PrismButtonStyle.secondary,
                  onPressed: _busy || _selected.isEmpty ? null : () => _organize(true),
                ),
            ],
          )
        : archived
        ? Center(
            child: PrismButton(
              label: '恢复对话',
              style: PrismButtonStyle.secondary,
              onPressed: () => attempt(
                context,
                () => ref
                    .read(libraryProvider)
                    .request(UpdateConversation(chat!.id, chat.v, status: 'active')),
              ),
            ),
          )
        : widget.contextComposer ??
              MainComposer(
                key: ValueKey('composer-${widget.id}'),
                conversationId: widget.id,
                waiting:
                    waiting != null &&
                        !detail!.pendingWork.contains(waiting.id) &&
                        waiting.data['pending'] != true
                    ? waiting
                    : null,
                autofocus: widget.autofocus,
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
                  padding: compact ? EdgeInsets.zero : const EdgeInsets.fromLTRB(16, 5, 16, 12),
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
