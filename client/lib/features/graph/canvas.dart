import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/ui.dart';

part 'overview_canvas.dart';

const relationNames = {
  'answers': '回答',
  'supports': '支持',
  'references': '摘录',
  'contradicts': '反例',
  'related_to': '相关',
  'part_of': '属于',
  'derived_from': '来自',
  'precedes': '在前',
  'follows': '后续',
};
String relationName(String? kind) => relationNames[kind] ?? '关联';
Color edgeColor(PrismTokens t, String? kind) => switch (kind) {
  'answers' => t.accent,
  'supports' => t.sigOk,
  'references' => t.sigQuote,
  'contradicts' => t.sigErr,
  _ => t.line2,
};
Color relationInk(PrismTokens t, String? kind) => switch (kind) {
  'answers' => t.accentInk,
  'supports' => t.sigOk,
  'references' => t.sigQuote,
  'contradicts' => t.sigErr,
  _ => t.ink2,
};
String nodeType(PrismObject o) => o.type == 'question'
    ? '? 问题'
    : o.data['quote'] != null
    ? '摘录'
    : objectLabel(o.type);

/// Interleave semantic groups so the first six cards can include a dissenting
/// source even when there are dozens of answers. The list retains all rows.
List<Neighbor> canvasNeighbors(Neighborhood graph, int capacity) {
  final order = {
    'answers',
    'references',
    'contradicts',
    'supports',
    'related_to',
    ...graph.groups.keys,
  };
  final result = <Neighbor>[];
  for (var rank = 0; rank < 6; rank++) {
    for (final key in order) {
      final rows = graph.groups[key];
      if (rows == null || rank >= rows.length) continue;
      result.add(rows[rank]);
      if (result.length >= capacity) return result;
    }
  }
  return result;
}

class GraphCanvas extends StatelessWidget {
  const GraphCanvas({
    super.key,
    required this.graph,
    required this.camera,
    required this.onPick,
    required this.onCenter,
    required this.compact,
    required this.arrival,
  });
  final Neighborhood graph;
  final TransformationController camera;
  final void Function(PrismObject, Offset) onPick;
  final VoidCallback onCenter;
  final bool compact;
  final Offset arrival;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return ColoredBox(
      color: t.subtle,
      child: LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          final capacity =
              !compact && size.width >= 680 && size.height > 530 && context.scale < 1.16 ? 6 : 4;
          final rows = canvasNeighbors(graph, capacity);
          final center = size.center(Offset.zero);
          final positions = compact
              ? const [Offset(.24, .22), Offset(.76, .22), Offset(.76, .78), Offset(.24, .78)]
              : rows.length > 4
              ? const [
                  Offset(.185, .25),
                  Offset(.815, .25),
                  Offset(.815, .75),
                  Offset(.185, .75),
                  Offset(.5, .19),
                  Offset(.5, .81),
                ]
              : const [Offset(.25, .23), Offset(.75, .24), Offset(.75, .75), Offset(.25, .74)];
          Offset point(int i) =>
              Offset(positions[i].dx * size.width, positions[i].dy * size.height);
          Widget place(Offset at, Widget child) => Positioned(
            left: at.dx,
            top: at.dy,
            child: FractionalTranslation(translation: const Offset(-.5, -.5), child: child),
          );
          // Keep desktop fractional-DPI output on its original paint layer.
          // Mobile camera gestures transform a static display list.
          Widget retain(Widget child) => compact ? RepaintBoundary(child: child) : child;
          final lines = [
            for (final (i, n) in rows.indexed) (end: point(i), kind: n.relation.kind!),
          ];
          return Stack(
            fit: StackFit.expand,
            children: [
              if (!compact) RepaintBoundary(child: CustomPaint(painter: _Dots(t.line2))),
              InteractiveViewer(
                key: const ValueKey('graph-viewer'),
                transformationController: camera,
                boundaryMargin: const EdgeInsets.all(double.infinity),
                minScale: .48,
                maxScale: 3.2,
                scaleFactor: 310,
                child: TweenAnimationBuilder<Offset>(
                  key: ValueKey(graph.center!.id),
                  tween: Tween(begin: arrival, end: Offset.zero),
                  curve: PrismMotion.sidebarCurve,
                  duration: PrismMotion.duration(context, PrismMotion.sidebar),
                  builder: (context, shift, child) =>
                      Transform.translate(offset: shift, child: child),
                  child: retain(
                    Stack(
                      clipBehavior: Clip.none,
                      fit: StackFit.expand,
                      children: [
                        CustomPaint(painter: _Connections(t, lines, compact)),
                        if (!compact)
                          for (final (i, row) in rows.indexed)
                            place(
                              Offset.lerp(center, point(i), .52)!,
                              _EdgePill(row.relation.kind!),
                            ),
                        for (final (i, row) in rows.indexed)
                          place(
                            point(i),
                            GraphNode(
                              key: ValueKey('node-${row.relation.id}'),
                              node: row.node,
                              kind: row.relation.kind,
                              compact: compact,
                              maxWidth: compact
                                  ? math.min(120, size.width * .38)
                                  : math.min(184, size.width * .315),
                              onTap: () => onPick(
                                row.node,
                                MatrixUtils.transformPoint(camera.value, point(i)) - center,
                              ),
                            ),
                          ),
                        place(
                          center,
                          GraphNode(
                            key: const ValueKey('graph-center'),
                            node: graph.center!,
                            compact: compact,
                            maxWidth: compact ? size.width * .68 : 204,
                            onTap: onCenter,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class GraphNode extends StatelessWidget {
  const GraphNode({
    super.key,
    required this.node,
    required this.compact,
    required this.maxWidth,
    required this.onTap,
    this.kind,
  });
  final PrismObject node;
  final bool compact;
  final String? kind;
  final double maxWidth;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final center = kind == null, contrary = kind == 'contradicts';
    final quote = !center && !contrary && (kind == 'references' || node.data['quote'] != null);
    final base = center
        ? t.primary
        : contrary
        ? t.sigErrBg
        : quote
        ? t.warm
        : t.elevated;
    final edge = center
        ? Colors.transparent
        : contrary
        ? t.sigErrBd
        : quote
        ? t.sigQuote.withValues(alpha: .32)
        : t.line2;
    final fg = center
        ? t.onPrimary
        : compact && contrary
        ? t.sigErr
        : t.ink1;
    final radius = compact
        ? (center ? 12.0 : 9.0)
        : center
        ? 15.0
        : 13.0;
    final date = wall(node.created);
    final subtitle = center
        ? '${nodeType(node)} · 当前中心'
        : quote
        ? '摘录${node.data['source'] is String ? ' · ${node.data['source']}' : ''}'
        : '${nodeType(node)}${date == null ? '' : ' · ${date.month}月${date.day}日'}';
    final title = objectTitle(node);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: PrismPressable(
        radius: radius,
        touchTarget: false,
        onPressed: onTap,
        label: center ? '查看节点详情' : '切换中心，${relationName(kind)}，$title',
        builder: (context, state) => CustomPaint(
          foregroundPainter: center ? null : context.topLight(radius, node: true),
          // No opacity animation on nodes. The edge ends at the centre of
          // this face, including during pan/zoom and focus changes.
          child: Container(
            key: ValueKey('graph-face-${node.id}-${kind ?? 'center'}'),
            padding: compact
                ? EdgeInsets.symmetric(horizontal: center ? 13 : 9, vertical: center ? 9 : 6)
                : EdgeInsets.symmetric(horizontal: center ? 17 : 13, vertical: center ? 13 : 10),
            decoration: context.surface(
              radius: radius,
              fill: base,
              stroke: state == PrismInteraction.hovered ? t.accent : edge,
              shadow: [
                if (center && !compact) BoxShadow(color: t.accentSoft, spreadRadius: 6),
                if (!compact) ...t.nodeShadow,
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                if (!compact)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      if (quote)
                        SizedBox(width: 2, height: 12, child: ColoredBox(color: t.sigQuote)),
                      Flexible(
                        child: label(
                          subtitle,
                          size: PrismSize.badge,
                          color: center
                              ? t.onPrimary.withValues(alpha: .75)
                              : contrary
                              ? t.sigErr
                              : quote
                              ? t.sigQuote
                              : t.ink2,
                        ),
                      ),
                    ],
                  ),
                Text(
                  title,
                  maxLines: compact ? 2 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: compact && !center
                      ? PrismTypography.ui(
                          PrismSize.caption.sp,
                          weight: FontWeight.w500,
                          color: fg,
                          height: 1.38,
                        )
                      : PrismTypography.serif(
                          center ? PrismSize.cardTitle.sp : PrismSize.secondary.sp,
                          color: fg,
                          height: 1.38,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EdgePill extends StatelessWidget {
  const _EdgePill(this.kind);
  final String kind;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final color = relationInk(t, kind);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
      decoration: context.surface(
        radius: 999,
        fill: t.pane,
        stroke: color.withValues(alpha: .28),
        shadow: t.paneShadow,
      ),
      child: label(
        switch (kind) {
          'answers' => '新回答',
          'references' => '摘录启发',
          'supports' => '支持经历',
          _ => relationName(kind),
        },
        size: PrismSize.badge,
        strong: true,
        color: color,
      ),
    );
  }
}

class _Dots extends CustomPainter {
  const _Dots(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (double y = 10; y < size.height; y += 20) {
      for (double x = 10; x < size.width; x += 20) {
        canvas.drawCircle(Offset(x, y), 1, p);
      }
    }
  }

  @override
  bool shouldRepaint(_Dots oldDelegate) => oldDelegate.color != color;
}

typedef _Line = ({Offset end, String kind});

class _Connections extends CustomPainter {
  const _Connections(this.t, this.lines, this.compact);
  final PrismTokens t;
  final List<_Line> lines;
  final bool compact;
  @override
  void paint(Canvas canvas, Size size) {
    final origin = size.center(Offset.zero);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = compact ? 1.7 : 2.35;
    for (final l in lines) {
      final d = l.end - origin;
      final base = edgeColor(t, l.kind);
      paint.color = base.a < 1 ? base : base.withValues(alpha: .83);
      final path = Path()
        ..moveTo(origin.dx, origin.dy)
        ..cubicTo(
          origin.dx + d.dx * .28,
          origin.dy + d.dy * .4,
          origin.dx + d.dx * .72,
          origin.dy + d.dy * .6,
          l.end.dx,
          l.end.dy,
        );
      if (l.kind == 'contradicts') {
        final stride = compact ? 8.0 : 14.0;
        for (final m in path.computeMetrics()) {
          for (double pos = 0; pos < m.length; pos += stride) {
            canvas.drawPath(m.extractPath(pos, pos + stride * .5), paint);
          }
        }
      } else {
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Connections oldDelegate) =>
      oldDelegate.t != t || oldDelegate.lines != lines || oldDelegate.compact != compact;
}
