import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/features/collections/editors.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';

class GalleryView extends StatelessWidget {
  const GalleryView(this.frame, {super.key});
  final ViewFrame frame;
  @override
  Widget build(BuildContext context) {
    final by = frame.field(frame.data.view.group);
    final groups = <String, List<ViewRow>>{};
    for (final row in frame.rows) {
      (groups[by == null ? '' : frame.group(row, by)] ??= []).add(row);
    }
    final insets = viewInsets(context);
    return LayoutBuilder(
      builder: (context, b) {
        final width = (b.maxWidth - insets.horizontal) / context.scale;
        final columns = width >= 790
            ? 4
            : width >= 294
            ? 2
            : 1;
        final scaler = MediaQuery.textScalerOf(context);
        // Cover, two title lines and a timestamp, followed by three lines of
        // description and a footer. Each role may scale at a different rate.
        final poster =
            (36 + scaler.scale(PrismSize.section.sp) * 2.6 + scaler.scale(PrismSize.badge.sp) * 1.4)
                .clamp(context.handset ? 127.0 : 152.0, double.infinity);
        final height =
            poster +
            (context.handset ? 48 : 34) +
            scaler.scale(PrismSize.secondary.sp) * 1.52 * 3 +
            scaler.scale(PrismSize.caption.sp) * 1.4;
        return CustomScrollView(
          primary: false,
          slivers: [
            SliverToBoxAdapter(child: SizedBox(height: insets.top)),
            for (final group in groups.entries) ...[
              if (group.key.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(insets.left, 6, insets.right, 10),
                    child: label('${group.key} · ${group.value.length}', strong: true, lines: 2),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(insets.left, 0, insets.right, 16),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: context.handset ? 10 : 14,
                    mainAxisSpacing: 14,
                    mainAxisExtent: height,
                  ),
                  itemCount: group.value.length,
                  itemBuilder: (c, i) => _Poster(frame, group.value[i], i, poster),
                ),
              ),
            ],
            if (frame.data.schema != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(insets.left, 0, insets.right, insets.bottom),
                  child: Align(alignment: Alignment.bottomCenter, child: _SchemaBar(frame.data)),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster(this.frame, this.row, this.index, this.height);
  final ViewFrame frame;
  final ViewRow row;
  final int index;
  final double height;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final colors = PrismTokens.posterInks[index % PrismTokens.posterInks.length];
    const white = PrismTokens.posterText;
    final day = frame.date(row) ?? wall(row.created);
    final link = frame.source(row);
    final count = frame.fields
        .where(
          (f) =>
              f.kind == FieldKind.number &&
              const {'visits', 'times', 'count', 'watchCount'}.contains(f.id),
        )
        .firstOrNull;
    final n = count == null ? null : row.values[count.id];
    final times = n is num ? '${count!.label == '观影次数' ? '看过' : '共'} $n 次' : null;
    final compare = row.version > 1;
    final caption = row.text.isNotEmpty
        ? row.text
        : frame.fields
                  .where((f) => f.kind == FieldKind.text)
                  .map(row.display)
                  .where((s) => s.isNotEmpty && s != row.title)
                  .firstOrNull ??
              frame.fields
                  .where((f) => f.kind != FieldKind.ref && f.kind != FieldKind.media)
                  .map(row.display)
                  .where((s) => s.isNotEmpty && s != row.title)
                  .take(2)
                  .join(' · ');
    final secondary = compare ? '有过修订' : times ?? (row.author == 'bot' ? '助手整理' : '本人原件');
    final picture = row.photo || row.cover != null;
    return PrismPressable(
      key: ValueKey('poster-${row.id}'),
      touchTarget: false,
      radius: 12,
      onPressed: () => unawaited(frame.open(context, row)),
      builder: (c, state) {
        final hover = state == PrismInteraction.hovered;
        return AnimatedContainer(
          duration: PrismMotion.duration(context, PrismMotion.hover),
          transform: Matrix4.translationValues(0, hover ? -2 : 0, 0),
          decoration: c.surface(radius: 12, stroke: hover ? t.line2 : t.line),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ViewCover(
                      row,
                      fallback: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: const Alignment(-.48, -1),
                            end: const Alignment(.48, 1),
                            colors: [colors.$1, colors.$2],
                          ),
                        ),
                      ),
                    ),
                    if (picture)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              colors.$2.withValues(alpha: .58),
                              colors.$2.withValues(alpha: .06),
                              colors.$2.withValues(alpha: .88),
                            ],
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (compare && times != null)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: white.withValues(alpha: .18),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: label(times, size: PrismSize.badge, color: white),
                              ),
                            )
                          else if (day != null)
                            label(
                              shortDate(day),
                              color: white.withValues(alpha: .74),
                              size: PrismSize.badge,
                            )
                          else
                            const SizedBox.shrink(),
                          Flexible(
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: Text(
                                row.title,
                                maxLines: 2,
                                style: PrismTypography.serif(
                                  PrismSize.section.sp,
                                  height: 1.3,
                                  color: white,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.handset ? 9 : 12,
                    10,
                    context.handset ? 9 : 12,
                    8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: label(
                          caption.isEmpty ? row.title : caption,
                          lines: 3,
                          size: PrismSize.secondary,
                          height: 1.52,
                        ),
                      ),
                      Divider(color: t.line, height: 1, thickness: c.hairline),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        spacing: 4,
                        children: [
                          Flexible(
                            child: label(secondary, color: t.ink2, size: PrismSize.caption),
                          ),
                          Flexible(
                            child: HoverTile(
                              key: ValueKey('gallery-open-${row.id}'),
                              onTap: compare
                                  ? () => frame.compare(row)
                                  : link == null
                                  ? () => frame.open(c, row)
                                  : () => c.go(link),
                              padding: EdgeInsets.symmetric(vertical: c.handset ? 10 : 3),
                              child: label(
                                compare
                                    ? '对照 ›'
                                    : link != null
                                    ? '原笔记 ›'
                                    : '详情 ›',
                                color: t.accentInk,
                                size: PrismSize.caption,
                                medium: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SchemaBar extends StatelessWidget {
  const _SchemaBar(this.data);
  final CollectionData data;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    if (context.handset) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: context.surface(fill: t.subtle, radius: 11),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: label(
                '自定义字段 · ${data.fields.length} 项',
                size: PrismSize.label,
                medium: true,
                color: t.ink2,
                lines: 2,
              ),
            ),
            PrismButton(
              label: '管理字段',
              style: PrismButtonStyle.secondary,
              onPressed: () => manageFields(context, data),
            ),
          ],
        ),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: context.surface(fill: t.subtle, radius: 11),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 7,
            children: [
              label('自定义字段 (v${data.schema!.version})', strong: true),
              for (final f in data.fields.take(8))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: context.surface(fill: t.pane, radius: 6),
                  child: label(
                    '${f.label} · ${f.kind.label}',
                    size: PrismSize.caption,
                    color: t.ink2,
                  ),
                ),
            ],
          ),
          PrismButton(
            label: '管理字段',
            style: PrismButtonStyle.secondary,
            onPressed: () => manageFields(context, data),
          ),
        ],
      ),
    );
  }
}
