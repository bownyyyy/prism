import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';

typedef ChartPoint = ({String name, num value, ViewRow? row});

enum _ChartKind { bar, line, distribution }

class ChartView extends StatefulWidget {
  const ChartView(this.frame, {super.key});
  final ViewFrame frame;
  @override
  State<ChartView> createState() => _ChartViewState();
}

class _ChartViewState extends State<ChartView> {
  _ChartKind mode = _ChartKind.bar;
  String? metric;
  int? selected;
  List<ChartPoint> _series(FieldSpec? f) {
    final rows = widget.frame.rows;
    final group = widget.frame.field(widget.frame.data.view.group);
    if (f == null || mode == _ChartKind.distribution) {
      final bins = <String, int>{};
      for (final row in rows) {
        final key = group ?? f;
        if (key != null && row.values[key.id] == null) continue;
        final name = widget.frame.group(row, key);
        bins[name] = (bins[name] ?? 0) + 1;
      }
      return [for (final entry in bins.entries) (name: entry.key, value: entry.value, row: null)];
    }
    return [
      for (final r in rows)
        if (r.values[f.id] case final num v when v.isFinite) (name: r.title, value: v, row: r),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    final fields = frame.fields.where((f) => f.kind == FieldKind.number && !f.multiple).toList();
    final f = fields.where((f) => f.id == metric).firstOrNull ?? fields.firstOrNull;
    final points = _series(f);
    final count = mode == _ChartKind.distribution || f == null;
    final unit = count ? '条' : f.unit ?? '';
    final title = count
        ? '按${frame.field(frame.data.view.group)?.label ?? f?.label ?? '类型'}分布'
        : f.label;
    final t = context.prism;
    final focus = selected != null && selected! < points.length && selected! >= 0 ? selected : null;
    final inset = viewInsets(context);
    String number(num n) => '$n${unit.isEmpty ? '' : ' $unit'}';
    return CustomScrollView(
      primary: false,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: inset,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 18,
              children: [
                ViewTools(title: title, [
                  ScrollingStrip(
                    Segments(
                      key: const ValueKey('chart-kind'),
                      items: const ['柱状', '折线', '分布'],
                      index: mode.index,
                      onSelect: (i) => setState(() {
                        mode = _ChartKind.values[i];
                        selected = null;
                      }),
                    ),
                  ),
                  if (fields.length > 1)
                    PrismButton(
                      label: '选择指标',
                      trailing: PrismIcons.chevronDown,
                      style: PrismButtonStyle.secondary,
                      onPressed: () async {
                        final id = await chooseValue(context, '选择指标', {
                          for (final field in fields) field.id: field.label,
                        }, selected: f?.id);
                        if (mounted && id != null) {
                          setState(() {
                            metric = id;
                            selected = null;
                          });
                        }
                      },
                    ),
                ]),
                if (points.isEmpty)
                  const InlineNotice('暂时没有可以绘制的数值。')
                else
                  Container(
                    decoration: context.surface(radius: 12, fill: t.subtle),
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: label(
                            focus == null
                                ? '点按图形查看数值'
                                : '${points[focus].name}  ·  ${number(points[focus].value)}',
                            key: const ValueKey('chart-value'),
                            medium: true,
                            size: PrismSize.secondary,
                            color: focus == null ? t.ink2 : t.ink1,
                            lines: 2,
                          ),
                        ),
                        LayoutBuilder(
                          builder: (c, b) {
                            void locate(Offset p) {
                              final i = (p.dx / b.maxWidth * points.length).floor().clamp(
                                0,
                                points.length - 1,
                              );
                              if (i != selected) setState(() => selected = i);
                            }

                            return MouseRegion(
                              onHover: (e) => locate(e.localPosition),
                              cursor: SystemMouseCursors.precise,
                              child: GestureDetector(
                                key: const ValueKey('chart-plot'),
                                behavior: HitTestBehavior.opaque,
                                onTapDown: (d) => locate(d.localPosition),
                                onHorizontalDragUpdate: (d) => locate(d.localPosition),
                                child: CustomPaint(
                                  painter: _Plot(t, points, mode, focus),
                                  size: Size(b.maxWidth, context.handset ? 172 : 244),
                                ),
                              ),
                            );
                          },
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: label(
                                points.first.name,
                                color: t.ink2,
                                size: PrismSize.caption,
                              ),
                            ),
                            if (points.length > 1)
                              Flexible(
                                child: label(
                                  points.last.name,
                                  color: t.ink2,
                                  size: PrismSize.caption,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                Row(
                  spacing: 12,
                  children: [
                    Expanded(child: label('数值明细', strong: true, size: PrismSize.secondary)),
                    label('${points.length} 项', color: t.ink2, size: PrismSize.caption),
                  ],
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: inset.copyWith(top: 0),
          sliver: SliverList.builder(
            itemCount: points.length,
            itemBuilder: (c, i) {
              final p = points[i];
              return Semantics(
                container: true,
                label: '${p.name}，${number(p.value)}',
                child: HoverTile(
                  key: ValueKey('value-$i'),
                  active: focus == i,
                  touch: true,
                  onTap: () {
                    if (selected == i && p.row != null) {
                      unawaited(frame.open(context, p.row!));
                      return;
                    }
                    setState(() => selected = i);
                  },
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  child: Row(
                    spacing: 14,
                    children: [
                      label(two(i + 1), size: PrismSize.caption, color: t.ink3),
                      Expanded(flex: 3, child: label(p.name, lines: 2, size: PrismSize.secondary)),
                      Expanded(
                        flex: 2,
                        child: label(
                          number(p.value),
                          strong: true,
                          size: PrismSize.secondary,
                          lines: 2,
                          align: TextAlign.right,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Plot extends CustomPainter {
  const _Plot(this.t, this.points, this.mode, this.selected);
  final PrismTokens t;
  final List<ChartPoint> points;
  final _ChartKind mode;
  final int? selected;
  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty || size.isEmpty) return;
    final numbers = points.map((p) => p.value.toDouble());
    final high = numbers.fold<double>(0, math.max), low = numbers.fold<double>(0, math.min);
    final range = math.max(1e-9, math.max(high.abs(), low.abs()));
    final upper = high / range, lower = low / range;
    final step = size.width / points.length;
    double y(num n) =>
        size.height -
        5 -
        (size.height - 10) * (n / range - lower) / (upper == lower ? 1 : upper - lower);
    final zero = y(0);
    Offset point(int i) => Offset((i + .5) * step, y(points[i].value));
    final pen = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i <= 4; i++) {
      final v = 5 + (size.height - 10) * i / 4;
      canvas.drawLine(
        Offset(0, v),
        Offset(size.width, v),
        pen
          ..color = t.line
          ..strokeWidth = 1,
      );
    }
    canvas.drawLine(Offset(0, zero), Offset(size.width, zero), pen..color = t.line2);
    if (mode == _ChartKind.line) {
      final line = Path()..moveTo(point(0).dx, point(0).dy);
      for (var i = 1; i < points.length; i++) {
        line.lineTo(point(i).dx, point(i).dy);
      }
      canvas.drawPath(
        line,
        pen
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = t.ink2,
      );
      pen.style = PaintingStyle.fill;
    }
    for (var i = 0; i < points.length; i++) {
      final p = point(i);
      final active = i == selected;
      if (active) {
        canvas.drawLine(
          Offset(p.dx, 0),
          Offset(p.dx, size.height),
          pen
            ..strokeWidth = 1
            ..color = t.line2,
        );
      }
      pen.color = active ? t.accent : t.ink2;
      if (mode == _ChartKind.line) {
        if (active || step > 6) canvas.drawCircle(p, active ? 4 : 3, pen);
      } else {
        final half = math.min(25.0, step * (mode == _ChartKind.distribution ? .455 : .265));
        final rect = Rect.fromLTRB(
          p.dx - half,
          math.min(p.dy, zero),
          p.dx + half,
          math.max(p.dy, zero),
        );
        canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(math.min(5, half))), pen);
      }
    }
  }

  @override
  bool shouldRepaint(_Plot old) =>
      old.points != points || old.mode != mode || old.t != t || old.selected != selected;
}
