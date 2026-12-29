import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';

class BoardView extends ConsumerStatefulWidget {
  const BoardView(this.frame, {super.key});
  final ViewFrame frame;
  @override
  ConsumerState<BoardView> createState() => _BoardViewState();
}

class _BoardViewState extends ConsumerState<BoardView> {
  final _page = PageController(viewportFraction: .94);
  final _scroll = ScrollController();
  int _index = 0;
  bool _dragging = false;
  ViewFrame get frame => widget.frame;
  @override
  void dispose() {
    _page.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = frame.field(frame.data.view.group) ?? frame.first(FieldKind.enumValue);
    final groups = <String, List<ViewRow>>{
      if (field != null)
        for (final option in field.options) option: [],
    };
    for (final row in frame.rows) {
      final name = frame.group(row, field);
      (groups[name] ??= []).add(row);
    }
    if (groups.isEmpty) return const NoticeView('还没有可以分组的记录。');
    final names = groups.keys.toList();
    final targets = field == null ? <String>[] : names.where((s) => s != '未分组').toList();
    final mobile = context.handset;
    final t = context.prism;
    void page(int i) {
      if (_page.hasClients) {
        if (MediaQuery.disableAnimationsOf(context)) {
          _page.jumpToPage(i);
        } else {
          unawaited(
            _page.animateToPage(i, duration: PrismMotion.sidebar, curve: PrismMotion.sidebarCurve),
          );
        }
      }
    }

    return Padding(
      padding: mobile ? const EdgeInsets.only(top: 8, bottom: 4) : viewInsets(context),
      child: LayoutBuilder(
        builder: (c, b) {
          final paged = mobile || b.maxWidth < 535;
          final width = paged
              ? b.maxWidth * .94 - 10
              : math
                    .max(244.0, (b.maxWidth - 14 * (names.length - 1)) / names.length)
                    .clamp(244.0, 390.0);
          Widget column(int index) {
            final group = names[index];
            final rows = groups[group]!;
            final target = field != null && targets.contains(group);
            return DragTarget<ViewRow>(
              key: ValueKey('column-$group'),
              onWillAcceptWithDetails: (d) =>
                  target && d.data.writable(field) && frame.group(d.data, field) != group,
              onAcceptWithDetails: (d) {
                if (target) unawaited(frame.change(context, ref, d.data, field, group));
              },
              builder: (ctx, hover, rejected) => Container(
                width: width,
                padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
                decoration: ctx.surface(
                  fill: t.subtle,
                  radius: 12,
                  stroke: hover.isEmpty ? t.line : t.accent,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        dot(t.ink2, size: 6),
                        Expanded(
                          child: label(group, lines: 2, strong: true, size: PrismSize.secondary),
                        ),
                        label('${rows.length}', color: t.ink2, size: PrismSize.caption),
                        if (frame.data.editable && target)
                          PrismIconButton(
                            icon: PrismIcons.plus,
                            label: '添加到$group',
                            size: 14,
                            onPressed: () => frame.add(context, ref, group: group),
                          ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Expanded(
                      child: rows.isEmpty
                          ? Center(child: label('可移到这里', color: t.ink3, lines: 2))
                          : ListView.separated(
                              primary: false,
                              itemCount: rows.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 9),
                              itemBuilder: (c, i) => _card(rows[i], field, targets, width - 24),
                            ),
                    ),
                  ],
                ),
              ),
            );
          }

          if (paged) {
            final current = math.min(_index, names.length - 1);
            // A single column fills the phone. Keep both neighbouring drop
            // targets reachable without requiring a second finger to page.
            Widget arrow(int direction) {
              final i = current + direction;
              final next = direction > 0;
              final available = i >= 0 && i < names.length;
              final target = available && field != null && targets.contains(names[i]);
              return DragTarget<ViewRow>(
                key: ValueKey(next ? 'board-next' : 'board-previous'),
                onWillAcceptWithDetails: (d) =>
                    target && d.data.writable(field) && frame.group(d.data, field) != names[i],
                onAcceptWithDetails: (d) {
                  if (target) {
                    unawaited(
                      frame.change(context, ref, d.data, field, names[i], onSaved: () => page(i)),
                    );
                  }
                },
                builder: (ctx, hover, _) => DecoratedBox(
                  decoration: BoxDecoration(
                    color: hover.isNotEmpty ? t.accentSoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: _dragging && target
                      ? Container(
                          width: math.min(116.0, b.maxWidth * .29),
                          constraints: const BoxConstraints(minHeight: 44),
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Center(
                            child: label(
                              '移到${names[i]}',
                              strong: true,
                              size: PrismSize.label,
                              color: t.accentInk,
                            ),
                          ),
                        )
                      : PrismIconButton(
                          icon: next ? PrismIcons.arrowRight : PrismIcons.arrowLeft,
                          label: next ? '下一列' : '上一列',
                          onPressed: available ? () => page(i) : null,
                        ),
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  child: Row(
                    children: [
                      arrow(-1),
                      Expanded(
                        child: label(
                          '${names[current]} · ${current + 1} / ${names.length}',
                          medium: true,
                          color: t.ink2,
                          align: TextAlign.center,
                        ),
                      ),
                      arrow(1),
                    ],
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    key: const ValueKey('board-pages'),
                    controller: _page,
                    onPageChanged: (i) => setState(() => _index = i),
                    itemCount: names.length,
                    itemBuilder: (c, i) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: column(i),
                    ),
                  ),
                ),
              ],
            );
          }
          return Scrollbar(
            controller: _scroll,
            thumbVisibility: names.length * width > b.maxWidth,
            child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              itemBuilder: (c, i) => column(i),
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemCount: names.length,
            ),
          );
        },
      ),
    );
  }

  Widget _card(ViewRow row, FieldSpec? field, List<String> targets, double width) {
    final t = context.prism;
    final group = frame.group(row, field);
    final movable =
        field != null &&
        row.writable(field) &&
        frame.data.editable &&
        targets.any((name) => name != group);
    Future<void> move() async {
      if (!movable) return;
      final name = await chooseValue(context, '移动到', {
        for (final key in targets)
          if (key != group) key: key,
      });
      if (mounted && name != null) await frame.change(context, ref, row, field, name);
    }

    final date = frame.date(row);
    final info = frame.fields
        .where(
          (f) =>
              f.id != field?.id &&
              f.kind != FieldKind.media &&
              f.kind != FieldKind.date &&
              row.display(f).isNotEmpty &&
              row.display(f) != row.title,
        )
        .map(row.display)
        .take(2)
        .join(' · ');
    Widget card({bool dragging = false}) => HoverTile(
      key: dragging ? null : ValueKey('board-${row.id}'),
      onTap: () => frame.open(context, row),
      fill: t.elevated,
      stroke: t.line,
      radius: 10,
      padding: const EdgeInsets.fromLTRB(13, 13, 10, 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(
            row.title,
            style: PrismTypography.cardTitle,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          if (row.text.isNotEmpty || info.isNotEmpty)
            label(
              row.text.isEmpty ? info : row.text,
              lines: 3,
              size: PrismSize.secondary,
              color: t.ink2,
              height: 1.6,
            ),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: label(
                  date == null ? 'v${row.version}' : shortDate(date),
                  size: PrismSize.caption,
                  color: t.ink2,
                ),
              ),
              if (movable)
                PrismIconButton(
                  key: ValueKey('move-${row.id}'),
                  label: '移动到其他列',
                  icon: PrismIcons.more,
                  onPressed: move,
                ),
            ],
          ),
        ],
      ),
    );
    if (!movable) return card();
    final feedback = Material(
      type: MaterialType.transparency,
      child: Container(
        width: width,
        decoration: BoxDecoration(boxShadow: t.floatShadow),
        child: card(dragging: true),
      ),
    );
    final placeholder = Opacity(opacity: .35, child: card());
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyM, alt: true): () => unawaited(move()),
      },
      child: context.handset
          ? LongPressDraggable<ViewRow>(
              data: row,
              feedback: feedback,
              onDragStarted: () => setState(() => _dragging = true),
              onDragEnd: (_) {
                if (mounted) setState(() => _dragging = false);
              },
              childWhenDragging: placeholder,
              child: card(),
            )
          : Draggable<ViewRow>(
              data: row,
              feedback: feedback,
              childWhenDragging: placeholder,
              child: card(),
            ),
    );
  }
}
