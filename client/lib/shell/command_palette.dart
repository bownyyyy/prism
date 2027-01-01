import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/assistant/conversation_list.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

const _topFraction = .14;

Future<void> openPalette(BuildContext context) async {
  final result = await showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭搜索',
    barrierColor: context.prism.ink1.withValues(alpha: .14),
    transitionDuration: PrismMotion.duration(context, PrismMotion.dialog),
    transitionBuilder: (context, animation, _, child) => PrismMotion.dialogTransition(
      context,
      animation,
      child,
      scale: .975,
      drop: 6,
      alignment: const Alignment(0, 2 * _topFraction - 1),
    ),
    pageBuilder: (_, _, _) => const CommandPalette(),
  );
  if (context.mounted && result != null) context.go(result);
}

typedef _Choice = ({String group, String title, String meta, String path, PrismIcons? icon});
const _quick = '导航与快捷操作', _notes = '个人笔记', _workspace = '日程与集合', _chats = 'AI 历史会话';

class CommandPalette extends ConsumerStatefulWidget {
  const CommandPalette({super.key});
  @override
  ConsumerState<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends ConsumerState<CommandPalette> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  int _selected = 0, _serial = 0;
  List<_Choice> _results = [];
  bool _loading = false;
  List<_Choice> get _choices => [
    for (final (i, item) in [...desktopDestinations, settingsDestination].indexed)
      if (item.label.toLowerCase().contains(_input.text.trim().toLowerCase()))
        (
          group: _quick,
          title: item.label,
          meta: i == 4 ? 'Ctrl ,' : 'Ctrl ${i + 1}',
          icon: item.icon,
          path: item.path,
        ),
    if ('写笔记'.contains(_input.text.trim()))
      (group: _quick, title: '写笔记', meta: 'Ctrl N', icon: PrismIcons.edit, path: '/notes/write'),
    if ('集合与主题'.contains(_input.text.trim()) || booksDestination.label.contains(_input.text.trim()))
      (
        group: _quick,
        title: context.handset ? booksDestination.label : '集合与主题',
        meta: context.handset ? '集合与主题' : '笔记库',
        icon: booksDestination.icon,
        path: booksDestination.path,
      ),
    if ('扩展管理'.contains(_input.text.trim()))
      (group: _quick, title: '扩展管理', meta: '集合', icon: PrismIcons.settings, path: '/extensions'),
    if ('新建对话'.contains(_input.text.trim()))
      (group: _quick, title: '新建对话', meta: 'AI 助手', path: 'newChat', icon: PrismIcons.plus),
    ..._results,
  ];
  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _search(String raw) async {
    final token = ++_serial;
    final query = raw.trim();
    setState(() {
      _selected = 0;
      _results = [];
      _loading = query.isNotEmpty;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (query.isEmpty) return;
    final library = ref.read(libraryProvider);
    try {
      final groups = await Future.wait([
        for (final type in ['record', 'action'])
          library.request(FindLocal(query, type: type, limit: 12)),
      ]);
      final catalog = await library.request(FindCollections(query));
      final chats = await library.request(
        LoadConversations(query: query, includeArchived: true, limit: 8),
      );
      if (!mounted || _serial != token) return;
      setState(() {
        _results = [
          for (final matches in groups)
            for (final h in matches)
              (
                group: h.type == 'record' ? _notes : _workspace,
                title: h.snippet.replaceAll('\n', ' '),
                meta: switch (h.type) {
                  'record' => '笔记',
                  _ => '日程',
                },
                icon: switch (h.type) {
                  'record' => PrismIcons.notes,
                  _ => PrismIcons.calendar,
                },
                path: switch (h.type) {
                  'record' => notePath(h.id),
                  _ => '/today?item=${Uri.encodeComponent(h.id)}',
                },
              ),
          for (final item in catalog)
            (
              group: _workspace,
              title: item.title,
              meta: switch (item.type) {
                'topic' => '主题',
                'view' => '视图',
                _ => '集合',
              },
              icon: PrismIcons.file,
              path: switch (item.type) {
                'topic' => topicPath(item.id),
                'view' => collectionPath(item.parent!, view: item.id),
                _ => collectionPath(item.id),
              },
            ),
          for (final row in chats)
            (
              group: _chats,
              title: row.matchedMessageId == null
                  ? conversationTitle(row.conversation)
                  : '${conversationTitle(row.conversation)} · ${row.snippet!.replaceAll('\n', ' ')}',
              meta: row.archived ? '已归档' : '对话',
              path: chatPath(row.id, message: row.matchedMessageId),
              icon: PrismIcons.history,
            ),
        ];
        _loading = false;
      });
    } catch (e) {
      if (mounted && _serial == token) {
        setState(() => _loading = false);
        notice(context, failureText(e));
      }
    }
  }

  // Keyboard scrolling, selection paint and the list must use the same
  // extent. Show metadata below the title when the row becomes narrow.
  bool get _stacked => context.screenWidth < 470 * context.scale || context.scale > 1.35;
  double get _extent {
    final scaler = MediaQuery.textScalerOf(context);
    final title = scaler.scale(PrismSize.secondary.sp) * 1.4;
    final meta = _stacked ? scaler.scale(PrismSize.caption.sp) * 1.4 + 2 : 0;
    return (title + meta + 16).ceilToDouble().clamp(context.handset ? 48 : 40, double.infinity);
  }

  double get _heading => MediaQuery.textScalerOf(context).scale(PrismSize.caption.sp) * 1.5 + 12;
  bool _first(List<_Choice> choices, int i) => i == 0 || choices[i - 1].group != choices[i].group;
  double _top(List<_Choice> choices, int index) {
    var y = _extent * index;
    for (var i = 0; i <= index && i < choices.length; i++) {
      if (_first(choices, i)) y += _heading;
    }
    return y;
  }

  void _submit() {
    final value = _input.value;
    if (value.isComposingRangeValid && !value.composing.isCollapsed) return;
    final choices = _choices;
    if (_selected < choices.length) unawaited(_choose(choices[_selected]));
  }

  bool _creating = false;

  // Keep Enter bound to local results. Only an explicit action sends a search.
  Future<void> _ask() async {
    final value = _input.value;
    final query = value.text.trim();
    if (_creating || query.isEmpty || value.isComposingRangeValid && !value.composing.isCollapsed) {
      return;
    }
    setState(() => _creating = true);
    try {
      const id = PrismConstants.mainConversationId;
      await sendQuestion(ref, id, query);
      if (mounted && ModalRoute.isCurrentOf(context) == true) Navigator.pop(context, chatPath(id));
    } catch (e) {
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _choose(_Choice item) async {
    if (_creating) return;
    if (item.path != 'newChat') {
      Navigator.pop(context, item.path);
      return;
    }
    _creating = true;
    try {
      await createChat(context, ref, (id) => Navigator.pop(context, chatPath(id)));
    } finally {
      _creating = false;
    }
  }

  void _move(int step) {
    final count = _choices.length;
    if (count == 0) return;
    setState(() => _selected = (_selected + step) % count);
    if (!_scroll.hasClients) return;
    final itemHeight = _extent;
    final y = _top(_choices, _selected);
    final start = _first(_choices, _selected) ? y - _heading : y;
    final view = _scroll.position;
    if (start < view.pixels) _scroll.jumpTo(start);
    if (y + itemHeight > view.pixels + view.viewportDimension) {
      _scroll.jumpTo((y + itemHeight - view.viewportDimension).clamp(0, view.maxScrollExtent));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final choices = _choices;
    final size = MediaQuery.sizeOf(context);
    final mobile = context.handset;
    final query = _input.text.trim();
    final extent = _extent;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true, includeRepeats: false): () =>
            Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _submit,
        const SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): _submit,
      },
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            mobile
                ? MediaQuery.paddingOf(context).top + 16
                : context.ime
                ? 12
                : size.height * _topFraction,
            16,
            16 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: Container(
              key: const ValueKey('palette'),
              constraints: BoxConstraints(
                maxWidth: mobile ? double.infinity : 526,
                maxHeight: mobile ? size.height : 415,
              ),
              padding: const EdgeInsets.all(10),
              decoration: context.surface(radius: 15, shadow: t.floatShadow),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PrismSearchBar(
                    controller: _input,
                    hint: _stacked ? '搜索或跳转…' : '搜索笔记、日程、集合或 AI 对话…',
                    autofocus: true,
                    onChanged: (q) => unawaited(_search(q)),
                    onSubmitted: (_) => _submit(),
                  ),
                  const SizedBox(height: 8),
                  if (query.isNotEmpty)
                    HoverTile(
                      key: const ValueKey('palette-ask'),
                      touch: true,
                      onTap: _creating ? null : _ask,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      child: Row(
                        spacing: 10,
                        children: [
                          PrismIcon(PrismIcons.sparkles, color: t.accentInk),
                          Expanded(child: label('问 AI：「$query」', medium: true, color: t.accentInk)),
                          PrismIcon(PrismIcons.arrowRight, color: t.ink3),
                        ],
                      ),
                    ),
                  if (_loading && choices.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: label('正在查找…', color: t.ink2),
                    ),
                  Flexible(
                    child: Stack(
                      children: [
                        if (choices.isNotEmpty)
                          Positioned.fill(
                            child: ClipRect(
                              child: TweenAnimationBuilder<double>(
                                duration: PrismMotion.duration(context, PrismMotion.hover),
                                curve: PrismMotion.ease,
                                tween: Tween(end: _top(choices, _selected)),
                                builder: (context, y, child) => AnimatedBuilder(
                                  animation: _scroll,
                                  builder: (context, child) => Transform.translate(
                                    offset: Offset(
                                      0,
                                      y - (_scroll.hasClients ? _scroll.offset : 0),
                                    ),
                                    child: child,
                                  ),
                                  child: child,
                                ),
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: Container(
                                    key: const ValueKey('palette-selection'),
                                    height: extent,
                                    decoration: context.surface(fill: t.subtle, radius: 9),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ListView.builder(
                          controller: _scroll,
                          itemCount: choices.length,
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          itemExtentBuilder: (i, _) => i >= choices.length
                              ? null
                              : extent + (_first(choices, i) ? _heading : 0),
                          itemBuilder: (context, i) {
                            final item = choices[i];
                            final tile = HoverTile(
                              active: i == _selected,
                              fill: t.subtle.withValues(alpha: 0),
                              stroke: t.subtle.withValues(alpha: 0),
                              onTap: () => _choose(item),
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Row(
                                spacing: 10,
                                children: [
                                  item.icon == null ? const PrismLogo() : PrismIcon(item.icon!),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      spacing: 2,
                                      children: [
                                        label(item.title, size: PrismSize.secondary, medium: true),
                                        if (_stacked)
                                          label(item.meta, size: PrismSize.caption, color: t.ink3),
                                      ],
                                    ),
                                  ),
                                  if (!_stacked)
                                    label(item.meta, size: PrismSize.caption, color: t.ink3),
                                ],
                              ),
                            );
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_first(choices, i))
                                  SizedBox(
                                    height: _heading,
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: Padding(
                                        padding: const EdgeInsets.only(left: 10),
                                        child: label(
                                          item.group,
                                          color: t.ink3,
                                          size: PrismSize.caption,
                                          medium: true,
                                        ),
                                      ),
                                    ),
                                  ),
                                Expanded(child: tile),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
