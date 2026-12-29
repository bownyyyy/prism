import 'package:flutter/material.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';

class TimelineView extends StatefulWidget {
  const TimelineView(this.frame, {super.key});
  final ViewFrame frame;
  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView> {
  static const dimensions = {'occurred': '发生时间', 'created': '记录时间', 'start': '开始时间'};
  int selected = 0;
  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    final dimension = dimensions.keys.elementAt(selected);
    final t = context.prism;
    final items = [for (final o in frame.rows) (o, frame.date(o, dimension: dimension))];
    items.sort((a, b) {
      if (a.$2 == null) return b.$2 == null ? a.$1.id.compareTo(b.$1.id) : 1;
      if (b.$2 == null) return -1;
      return b.$2!.compareTo(a.$2!);
    });
    final narrow = context.handset || context.scale > 1.3;
    final pad = viewInsets(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 865),
        child: CustomScrollView(
          primary: false,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: pad,
                child: ViewTools(title: '时间线', [
                  ScrollingStrip(
                    Segments(
                      key: const ValueKey('timeline-dimension'),
                      items: dimensions.values.toList(),
                      index: selected,
                      onSelect: (i) => setState(() => selected = i),
                    ),
                  ),
                ]),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad.left, 6, pad.right, 24),
              sliver: SliverList.builder(
                itemCount: items.length,
                itemBuilder: (c, i) {
                  final (row, date) = items[i];
                  final previous = i > 0 ? items[i - 1].$2 : null;
                  final stamp = date == null ? '时间待定' : shortDate(date);
                  final month = date == null
                      ? '未填写${dimensions[dimension]}'
                      : '${date.year} 年 ${date.month} 月';
                  final start =
                      i == 0 || date?.month != previous?.month || date?.year != previous?.year;
                  final body = RecordTile(
                    frame,
                    row,
                    key: ValueKey('time-${row.id}'),
                    subtitle: [
                      if (narrow) stamp,
                      if (row.text.isNotEmpty) row.text else provenance(row),
                    ].join(' · '),
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (start)
                        Padding(
                          padding: EdgeInsets.fromLTRB(0, i == 0 ? 2 : 23, 0, 10),
                          child: Text(month, style: PrismTypography.serif(16)),
                        ),
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: narrow ? 7 : 18,
                          children: [
                            if (!narrow)
                              SizedBox(
                                width: 118,
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: label(stamp, color: t.ink2),
                                ),
                              ),
                            SizedBox(
                              width: 12,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Positioned(
                                    top: 0,
                                    bottom: 0,
                                    width: c.hairline,
                                    child: ColoredBox(color: t.line2),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: BoxDecoration(
                                      color: t.pane,
                                      shape: BoxShape.circle,
                                    ),
                                    child: dot(t.ink2, size: 6),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(child: body),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
