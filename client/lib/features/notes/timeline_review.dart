import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/notes/note_card.dart';
import 'package:prism_client/features/notes/view_switch.dart';
import 'package:prism_client/shell/ui.dart';

class TimelineReview extends ConsumerWidget {
  const TimelineReview({super.key});
  static const _dimensions = [
    NoteDimension.expressed,
    NoteDimension.occurred,
    NoteDimension.created,
  ];
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(timelineProvider);
    final t = context.prism;
    final rows = state.rows;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    primary: false,
                    child: Segments(
                      items: const ['记录时间', '发生时间', '创建时间'],
                      index: _dimensions.indexOf(state.dimension),
                      onSelect: (i) => state.changeDimension(_dimensions[i]),
                    ),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    primary: false,
                    child: NoteFilters(filter: state.filter, onChange: state.changeFilter),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SyncList(
                child: ListView.builder(
                  primary: false,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.all(context.narrow ? 16 : 26),
                  itemCount: rows.length + 1,
                  itemBuilder: (context, index) {
                    final i = index + 1;
                    if (i > rows.length) {
                      if (state.error != null) {
                        return PrismButton(label: '重新读取', onPressed: state.reload);
                      }
                      if (state.more) {
                        return PrismButton(
                          label: '查看更多',
                          style: PrismButtonStyle.ghost,
                          onPressed: state.moreRows,
                        );
                      }
                      if (rows.isEmpty && !state.busy) return label('没有匹配的笔记', color: t.ink3);
                      return const SizedBox.shrink();
                    }
                    final row = rows[i - 1];
                    final date = wall(row.date);
                    final last = i == 1 ? null : wall(rows[i - 2].date);
                    return Stack(
                      children: [
                        Positioned(
                          left: 6,
                          top: 0,
                          bottom: 0,
                          child: Container(color: t.line2, width: context.hairline),
                        ),
                        Positioned(left: 2, top: 12, child: dot(t.accent, size: 9)),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 0, 0, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 8,
                            children: [
                              if (date != null &&
                                  (date.year != last?.year || date.month != last?.month))
                                Text(
                                  '${date.year} 年 ${date.month} 月',
                                  style: PrismTypography.section,
                                ),
                              NoteCard(row, key: ValueKey('timeline-${row.id}'), showDate: true),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
