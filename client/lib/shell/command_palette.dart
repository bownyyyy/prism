import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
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

typedef _Choice = ({String title, String meta, String path, PrismIcons? icon});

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
    for (final (i, item) in [...destinations, settingsDestination].indexed)
      if (item.label.toLowerCase().contains(_input.text.trim().toLowerCase()))
        (
          title: item.label,
          meta: i == 4 ? 'Ctrl ,' : 'Ctrl ${i + 1}',
          icon: item.icon,
          path: item.path,
        ),
    if ('写笔记'.contains(_input.text.trim()))
      (title: '写笔记', meta: 'Ctrl N', icon: PrismIcons.edit, path: '/notes/write'),
    if ('集合与主题'.contains(_input.text.trim()))
      (title: '集合与主题', meta: '笔记库', icon: PrismIcons.notes, path: '/collections'),
    if ('扩展管理'.contains(_input.text.trim()))
      (title: '扩展管理', meta: '集合', icon: PrismIcons.settings, path: '/extensions'),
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
      if (!mounted || _serial != token) return;
      setState(() {
        _results = [
          for (final item in catalog)
            (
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
          for (final matches in groups)
            for (final h in matches)
              (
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

  void _move(int step) {
    final count = _choices.length;
    if (count == 0) return;
    setState(() => _selected = (_selected + step) % count);
    if (!_scroll.hasClients) return;
    final itemHeight = _extent;
    final y = itemHeight * _selected;
    final view = _scroll.position;
    if (y < view.pixels) _scroll.jumpTo(y);
    if (y + itemHeight > view.pixels + view.viewportDimension) {
      _scroll.jumpTo((y + itemHeight - view.viewportDimension).clamp(0, view.maxScrollExtent));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final choices = _choices;
    final size = MediaQuery.sizeOf(context);
    final extent = _extent;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true, includeRepeats: false): () =>
            Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
      },
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            context.ime ? 12 : size.height * _topFraction,
            16,
            16 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: Container(
              key: const ValueKey('palette'),
              constraints: const BoxConstraints(maxWidth: 526, maxHeight: 415),
              padding: const EdgeInsets.all(10),
              decoration: context.surface(radius: 15, shadow: t.floatShadow),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Field(
                    controller: _input,
                    hint: _stacked ? '搜索或跳转…' : '搜索本机笔记、日程、集合或跳转…',
                    autofocus: true,
                    leading: const PrismIcon(PrismIcons.search),
                    onChanged: (q) => unawaited(_search(q)),
                    onSubmitted: (_) {
                      if (choices.isNotEmpty) Navigator.pop(context, choices[_selected].path);
                    },
                  ),
                  const SizedBox(height: 8),
                  if (choices.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: label(_loading ? '正在查找…' : '没有匹配的本机内容', color: t.ink2),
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
                                tween: Tween(end: _selected * extent),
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
                          itemExtent: extent,
                          itemBuilder: (context, i) {
                            final item = choices[i];
                            return HoverTile(
                              active: i == _selected,
                              fill: Colors.transparent,
                              stroke: Colors.transparent,
                              onTap: () => Navigator.pop(context, item.path),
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
