import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';
import 'package:prism_client/features/shared/linked_objects.dart';

class DocumentWall extends StatelessWidget {
  const DocumentWall(this.frame, {super.key});
  final ViewFrame frame;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final notes = frame.rows.where((r) => r.author != 'bot').toList();
    final sections = [...frame.data.sections, ...frame.rows.where((r) => r.author == 'bot')];
    final insets = viewInsets(context);
    return LayoutBuilder(
      builder: (c, b) {
        final width = b.maxWidth / context.scale;
        final n = width >= 760
            ? 3
            : width >= 540
            ? 2
            : 1;
        return CustomScrollView(
          primary: false,
          slivers: [
            SliverPadding(
              padding: insets.copyWith(bottom: 0),
              sliver: SliverList.builder(
                itemCount: (notes.length / n).ceil(),
                itemBuilder: (c, index) {
                  final group = notes.skip(index * n).take(n).toList();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 14,
                        children: [
                          for (var i = 0; i < n; i++)
                            Expanded(
                              flex: n == 3 && i == 0 ? 5 : 4,
                              child: i >= group.length
                                  ? const SizedBox.shrink()
                                  : _Original(frame, group[i]),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (notes.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: insets,
                  child: label('还没有收录笔记。', color: t.ink2),
                ),
              ),
            if (sections.isNotEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: insets,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        for (final item in sections) _Synthesis(item, twoColumns: width >= 690),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Original extends StatelessWidget {
  const _Original(this.frame, this.row);
  final ViewFrame frame;
  final ViewRow row;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final day = frame.date(row) ?? wall(row.created);
    final credit = [
      if (row.source != null) row.source!,
      if (day != null) shortDate(day),
    ].join(' · ');
    final hasPhoto = row.photo || row.cover != null;
    final path = frame.source(row);
    final quote = row.quote;
    final words = row.text.isEmpty ? row.title : row.text;
    final photo = SizedBox(
      height: context.handset
          ? 146
          : context.narrow
          ? 200
          : 146,
      child: ViewCover(
        row,
        alignment: context.narrow ? const Alignment(0, -.35) : Alignment.center,
        fallback: ColoredBox(
          color: t.subtle,
          child: Center(child: PrismIcon(PrismIcons.file, color: t.ink3)),
        ),
      ),
    );
    return PrismPressable(
      key: ValueKey('original-${row.id}'),
      radius: 12,
      touchTarget: false,
      onPressed: () => path == null ? unawaited(frame.open(context, row)) : context.go(path),
      builder: (c, state) => Container(
        constraints: BoxConstraints(
          minHeight: hasPhoto
              ? 0
              : context.narrow
              ? 118
              : 204,
        ),
        clipBehavior: Clip.antiAlias,
        decoration: c.surface(
          radius: 12,
          fill: quote ? t.warm : t.elevated,
          stroke: state == PrismInteraction.hovered
              ? t.line2
              : quote
              ? t.sigQuote.withValues(alpha: .24)
              : t.line,
        ),
        child: hasPhoto
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  photo,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 3,
                      children: [
                        label(row.title, size: PrismSize.secondary, medium: true, lines: 2),
                        label(
                          credit.isEmpty ? '本人原件' : '本人原件 · $credit',
                          size: PrismSize.caption,
                          color: t.ink2,
                          lines: 2,
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  spacing: 12,
                  children: [
                    if (quote)
                      Container(
                        padding: const EdgeInsets.only(left: 12),
                        decoration: BoxDecoration(
                          border: Border(left: BorderSide(color: t.sigQuote, width: 2)),
                        ),
                        child: Text(
                          words,
                          style: PrismTypography.serif(
                            PrismSize.cardTitle.sp,
                            height: 1.75,
                            weight: FontWeight.w500,
                          ),
                          maxLines: 6,
                          overflow: TextOverflow.ellipsis,
                        ),
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: [
                          if (words != row.title)
                            Text(
                              row.title,
                              style: PrismTypography.cardTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          label(words, lines: 6, size: PrismSize.body, height: 1.78),
                        ],
                      ),
                    label(
                      credit.isEmpty ? '本人原件' : credit,
                      color: t.ink2,
                      size: PrismSize.caption,
                      lines: 2,
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Synthesis extends StatelessWidget {
  const _Synthesis(this.section, {required this.twoColumns});
  final ViewRow section;
  final bool twoColumns;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final refs = section.references
        .map((r) => r.id)
        .toSet()
        .where(section.links.containsKey)
        .toList();
    final bot = section.author == 'bot';
    final side = section.exception?.isNotEmpty == true;
    final summary = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Row(
          spacing: 6,
          children: [
            if (bot) const PrismLogo(width: 13),
            Expanded(
              child: label(
                bot ? 'AI 助手整理（基于 ${refs.length} 篇原件）' : '本人原件',
                strong: true,
                lines: null,
              ),
            ),
          ],
        ),
        label(
          section.text.isEmpty ? section.title : section.text,
          color: t.ink2,
          lines: null,
          size: PrismSize.secondary,
          height: 1.72,
        ),
        if (refs.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final (i, id) in refs.indexed)
                HoverTile(
                  key: ValueKey('cite-$id'),
                  onTap: () {
                    final route = linkedPath(section.targetTypes[id] ?? 'record', id);
                    if (route != null) context.go(route);
                  },
                  hint: section.links[id],
                  touch: true,
                  padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 7),
                  stroke: t.line,
                  fill: t.pane,
                  radius: 6,
                  child: label(
                    '原件 ${i + 1} ›',
                    size: PrismSize.caption,
                    color: t.ink2,
                    medium: true,
                  ),
                ),
            ],
          ),
      ],
    );
    final exception = Container(
      decoration: BoxDecoration(
        border: twoColumns ? Border(left: context.edge) : Border(top: context.edge),
      ),
      padding: twoColumns ? const EdgeInsets.only(left: 16) : const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          label('也有例外（反例）', color: t.sigQuote, strong: true, lines: null),
          label(
            section.exception ?? '',
            lines: null,
            color: t.ink2,
            size: PrismSize.secondary,
            height: 1.72,
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 18),
      decoration: context.surface(fill: t.subtle, radius: 12),
      child: !side
          ? summary
          : twoColumns
          ? IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  Expanded(child: summary),
                  Expanded(child: exception),
                ],
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [summary, exception],
            ),
    );
  }
}
