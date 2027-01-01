import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/shared/text_prompt.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

String conversationTitle(ConversationObject conversation, {String? openingLine}) =>
    conversation.id == PrismConstants.mainConversationId
    ? '主对话'
    : conversation.title.trim().isEmpty
    ? openingLine ?? '新对话'
    : conversation.title;

Future<void> createChat(BuildContext context, WidgetRef ref, ValueChanged<String> open) async {
  final created = await attempt(
    context,
    () => ref.read(libraryProvider).request(const CreateConversation()),
  );
  if (context.mounted && created != null) open(created.id);
}

Future<void> conversationMenu(
  BuildContext context,
  WidgetRef ref,
  ConversationObject? chat, {
  required VoidCallback onRemoved,
  List<PrismActionItem> extra = const [],
  Offset? at,
}) async {
  if (chat == null || chat.id == PrismConstants.mainConversationId) {
    return showPrismActionSheet(context, actions: extra, anchor: at);
  }
  final library = ref.read(libraryProvider);
  Future<void> update({String? title, String? status, bool? pinned}) async {
    final saved = await attempt(
      context,
      () => library.request(
        UpdateConversation(chat.id, chat.v, title: title, status: status, pinned: pinned),
      ),
    );
    if (context.mounted && saved != null && status != null) onRemoved();
  }

  await showPrismActionSheet(
    context,
    anchor: at,
    actions: [
      ...extra,
      PrismActionItem(
        label: '重命名',
        icon: PrismIcons.edit,
        onTap: () async {
          final title = await showPrismModalSheet<String>(
            context,
            TextPrompt('重命名', initial: chat.title, hint: '对话标题'),
          );
          if (context.mounted && title != null) await update(title: title);
        },
      ),
      PrismActionItem(
        label: chat.pinned ? '取消置顶' : '置顶',
        icon: PrismIcons.pin,
        onTap: () => update(pinned: !chat.pinned),
      ),
      PrismActionItem(
        label: chat.archived ? '恢复' : '归档',
        icon: chat.archived ? PrismIcons.restore : PrismIcons.archive,
        onTap: () => update(status: chat.archived ? 'active' : 'archived'),
      ),
      PrismActionItem(
        label: '彻底删除',
        icon: PrismIcons.trash,
        destructive: true,
        onTap: () async {
          if (!await confirmChoice(
                context,
                '彻底删除这段对话？',
                '“${conversationTitle(chat)}”的消息和关联任务将一并删除，无法恢复。已存入的笔记会保留。',
                '彻底删除',
              ) ||
              !context.mounted) {
            return;
          }
          try {
            await library.request(Erase(chat.id, expected: chat.v));
            if (context.mounted) onRemoved();
          } catch (e) {
            if (context.mounted) notice(context, failureText(e));
          }
        },
      ),
    ],
  );
}

class ConversationActions extends ConsumerWidget {
  const ConversationActions(this.chat, {super.key, required this.onRemoved});
  final ConversationObject chat;
  final VoidCallback onRemoved;
  @override
  Widget build(BuildContext context, WidgetRef ref) => chat.id == PrismConstants.mainConversationId
      ? const SizedBox.shrink()
      : PrismIconButton(
          key: ValueKey('chat-actions-${chat.id}'),
          icon: PrismIcons.more,
          label: '对话操作',
          onPressed: () => conversationMenu(context, ref, chat, onRemoved: onRemoved),
        );
}

/// Shared by the history drawer and the assistant workspace. Only the chat
/// index participates, including when the query is just one CJK character.
class ConversationList extends ConsumerStatefulWidget {
  const ConversationList({
    super.key,
    required this.open,
    this.selectedId,
    this.onRemoved,
    this.inSheet = false,
    this.sidebar,
  });
  final ValueChanged<ConversationSummary> open;
  final String? selectedId;
  final ValueChanged<String>? onRemoved;
  final bool inSheet;
  final ({ValueChanged<String> open, VoidCallback history})? sidebar;

  @override
  ConsumerState<ConversationList> createState() => _ConversationListState();
}

class _ConversationListState extends ConsumerState<ConversationList> {
  final _search = TextEditingController();
  String _query = '';
  bool _archived = false;
  bool _expanded = true;
  String? _hovered;
  String? _focused;
  int _limit = 60;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _change(String query) => setState(() {
    _query = query.trim();
    _limit = 60;
  });

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final filter = (query: _query, archived: _archived, limit: _limit);
    final result = ref.watch(conversationsProvider(filter));
    final page = result.valueOrNull ?? const <ConversationSummary>[];
    final sidebar = widget.sidebar;
    final compact = sidebar != null && !_archived && _query.isEmpty;
    const main = PrismConstants.mainConversationId;
    final rows = compact ? page.where((row) => row.id != main).toList() : page;
    final listInset = widget.inSheet
        ? 0.0
        : compact
        ? 12.0
        : 6.0;
    final search = PrismSearchBar(
      key: const ValueKey('chat-search'),
      controller: _search,
      hint: sidebar == null ? '搜索对话与消息' : '搜索',
      onChanged: _change,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final tools = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            if (sidebar != null) ...[
              Row(
                spacing: 4,
                children: [
                  Expanded(child: search),
                  Builder(
                    builder: (button) => PrismIconButton(
                      key: const ValueKey('chat-menu'),
                      icon: PrismIcons.more,
                      label: '对话菜单',
                      onPressed: () => showPrismActionSheet(
                        button,
                        actions: [
                          PrismActionItem(
                            label: '历史会话',
                            icon: PrismIcons.history,
                            onTap: sidebar.history,
                          ),
                          PrismActionItem(
                            label: '已归档',
                            icon: PrismIcons.archive,
                            onTap: () => setState(() {
                              _archived = true;
                              _limit = 60;
                            }),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              if (_archived)
                Row(
                  children: [
                    PrismIconButton(
                      icon: PrismIcons.arrowLeft,
                      label: '返回活跃对话',
                      onPressed: () => setState(() {
                        _archived = false;
                        _limit = 60;
                      }),
                    ),
                    label('已归档', color: t.ink2),
                  ],
                ),
              if (compact) ...[
                HoverTile(
                  key: const ValueKey('conversation-$main'),
                  active: widget.selectedId == main,
                  onTap: () => sidebar.open(main),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  child: label('主对话'),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        expanded: _expanded,
                        child: HoverTile(
                          onTap: () => setState(() => _expanded = !_expanded),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Row(
                            spacing: 5,
                            children: [
                              label('旁聊', color: t.ink3, size: PrismSize.secondary),
                              PrismIcon(
                                _expanded ? PrismIcons.chevronDown : PrismIcons.chevronRight,
                                size: 14,
                                color: t.ink3,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    PrismIconButton(
                      key: const ValueKey('chat-create'),
                      icon: PrismIcons.plus,
                      label: '新建对话',
                      onPressed: () {
                        setState(() => _expanded = true);
                        unawaited(createChat(context, ref, sidebar.open));
                      },
                    ),
                  ],
                ),
              ],
            ] else ...[
              search,
              Segments(
                items: const ['活跃', '已归档'],
                expand: true,
                index: _archived ? 1 : 0,
                onSelect: (i) => setState(() {
                  _archived = i == 1;
                  _limit = 60;
                }),
              ),
            ],
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * .52),
              child: SingleChildScrollView(
                primary: false,
                padding: EdgeInsets.symmetric(
                  horizontal: widget.inSheet
                      ? 0
                      : sidebar != null
                      ? 12
                      : 16,
                  vertical: 10,
                ),
                child: tools,
              ),
            ),
            Expanded(
              child: compact && !_expanded
                  ? const SizedBox.shrink()
                  : result.hasError
                  ? NoticeView(
                      '暂时无法读取对话',
                      action: PrismButton(
                        label: '重试',
                        onPressed: ref.read(conversationsProvider(filter).notifier).refresh,
                      ),
                    )
                  : rows.isEmpty
                  ? compact || result.isLoading
                        ? const SizedBox.shrink()
                        : NoticeView(
                            _query.isNotEmpty
                                ? '没有匹配的对话'
                                : _archived
                                ? '还没有归档的对话'
                                : '还没有对话',
                          )
                  : ListView.builder(
                      key: ValueKey((_query, _archived)),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.fromLTRB(listInset, 0, listInset, 18),
                      itemCount: rows.length + (page.length == _limit && _limit < 1000 ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index == rows.length) {
                          return PrismButton(
                            label: '查看更多',
                            style: PrismButtonStyle.ghost,
                            onPressed: () => setState(() => _limit = (_limit + 60).clamp(1, 1000)),
                          );
                        }
                        final row = rows[index];
                        final chat = row.conversation;
                        final match = row.match;
                        final preview = row.snippet ?? row.preview;
                        void removed() => widget.onRemoved?.call(row.id);
                        void menu(Offset p) => unawaited(
                          conversationMenu(context, ref, chat, onRemoved: removed, at: p),
                        );
                        final title = Row(
                          spacing: 5,
                          children: [
                            if (row.pinned)
                              PrismIcon(
                                PrismIcons.pin,
                                size: PrismIcon.small,
                                color: compact ? t.ink3 : t.accentInk,
                                semanticLabel: '已置顶',
                              ),
                            Expanded(
                              child: label(
                                conversationTitle(
                                  chat,
                                  openingLine: compact ? row.openingLine : null,
                                ),
                                strong: !compact,
                              ),
                            ),
                            Visibility(
                              visible: !compact || _hovered == row.id || _focused == row.id,
                              // The open menu still needs the button's context after mouse exit.
                              maintainState: true,
                              child: ConversationActions(chat, onRemoved: removed),
                            ),
                          ],
                        );
                        final tile = GestureDetector(
                          onSecondaryTapDown: (e) => menu(e.globalPosition),
                          onLongPressStart: (e) => menu(e.globalPosition),
                          child: HoverTile(
                            key: ValueKey('conversation-${row.id}'),
                            active: widget.selectedId == row.id,
                            onTap: () => widget.open(row),
                            padding: compact
                                ? const EdgeInsets.fromLTRB(10, 4, 0, 4)
                                : const EdgeInsets.fromLTRB(10, 9, 5, 9),
                            child: compact
                                ? ConstrainedBox(
                                    constraints: const BoxConstraints(minHeight: 36),
                                    child: title,
                                  )
                                : Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    spacing: 4,
                                    children: [
                                      title,
                                      if (preview.isNotEmpty)
                                        IgnorePointer(
                                          child: PrismMarkdown(
                                            text: preview,
                                            mode: PrismMarkdownMode.compact,
                                            previewLines: match == null ? 2 : 3,
                                            selectable: false,
                                            highlight: match == null
                                                ? null
                                                : Passage(
                                                    match.passage.start - match.snippetStart,
                                                    match.passage.end - match.snippetStart,
                                                  ),
                                          ),
                                        ),
                                      label(
                                        '${row.messageCount} 条消息${row.activeWorkCount == 0 ? '' : ' · ${row.activeWorkCount} 项任务'}',
                                        color: t.ink3,
                                        size: PrismSize.caption,
                                      ),
                                    ],
                                  ),
                          ),
                        );
                        if (!compact) return tile;
                        return MouseRegion(
                          key: ValueKey(row.id),
                          onEnter: (_) => setState(() => _hovered = row.id),
                          onExit: (_) => setState(() => _hovered = null),
                          child: Focus(
                            canRequestFocus: false,
                            onFocusChange: (focused) {
                              if (focused || _focused == row.id) {
                                setState(() => _focused = focused ? row.id : null);
                              }
                            },
                            child: tile,
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}
