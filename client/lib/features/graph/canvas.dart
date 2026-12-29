import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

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
  _ => t.ink3,
};
Color relationInk(PrismTokens t, String? kind) => switch (kind) {
  'answers' => t.accentInk,
  'supports' => t.sigOk,
  'references' => t.sigQuote,
  'contradicts' => t.sigErr,
  _ => t.ink2,
};
String nodeType(PrismObject o) => o.type == 'question'
    ? '问题'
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

/// A candidate carries revision-pinned references only. Never substitute the
/// latest owner-visible object if the projected endpoint is gone or stale.
Neighbor? candidateNeighbor(WidgetRef ref, PrismObject center, RelationObject edge) {
  final other = edge.from == center.id ? edge.to : edge.from;
  if (other == null) return null;
  final node = ref.watch(projectedObjectProvider(other)).valueOrNull;
  if (node == null || !edge.evidence.any((r) => r.matches(node))) return null;
  return (node: node, relation: edge);
}

class GraphCanvas extends ConsumerWidget {
  const GraphCanvas({
    super.key,
    required this.graph,
    required this.camera,
    required this.onPick,
    required this.onCenter,
    required this.compact,
    required this.arrival,
    this.onZoom,
  });
  final Neighborhood graph;
  final TransformationController camera;
  final void Function(PrismObject, Offset) onPick;
  final VoidCallback onCenter;
  final bool compact;
  final Offset arrival;
  final ValueChanged<double>? onZoom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final suggestions = [
      for (final edge in graph.candidates.take(6)) ?candidateNeighbor(ref, graph.center!, edge),
    ];
    return ColoredBox(
      color: t.subtle,
      child: LayoutBuilder(
        builder: (context, box) {
          // Leave room for the bottom controls on short handsets without
          // shrinking the gesture surface or clipping the panned scene.
          final inset = compact && onZoom != null
              ? (96 - box.maxHeight * .12).clamp(0.0, 60.0)
              : 0.0;
          final size = Size(box.maxWidth, math.max(0, box.maxHeight - inset));
          final capacity =
              !compact && size.width >= 680 && size.height > 530 && context.scale < 1.16 ? 6 : 4;
          final accepted = canvasNeighbors(graph, suggestions.isEmpty ? capacity : capacity - 1);
          final rows = [...accepted, ...suggestions.take(capacity - accepted.length)];
          final center = size.center(Offset.zero);
          final positions = compact
              ? const [Offset(.24, .17), Offset(.76, .17), Offset(.76, .83), Offset(.24, .83)]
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
            for (final (i, n) in rows.indexed)
              (end: point(i), kind: n.relation.kind!, candidate: !n.relation.accepted),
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
                        CustomPaint(painter: _Connections(t, lines, compact, center)),
                        for (final (i, row) in rows.indexed)
                          place(
                            Offset.lerp(center, point(i), .52)!,
                            IgnorePointer(child: _EdgePill(row.relation.kind!)),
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
              if (onZoom != null)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 10,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: 8,
                    children: [
                      Flexible(child: rows.isEmpty ? const SizedBox.shrink() : _Legend(rows)),
                      _Zoom(
                        zoom: onZoom!,
                        reset: () => camera.value = Matrix4.identity(),
                        label: '回到中心',
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Zoom extends StatelessWidget {
  const _Zoom({required this.zoom, required this.reset, required this.label});
  final ValueChanged<double> zoom;
  final VoidCallback reset;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    decoration: context.surface(
      fill: context.prism.elevated,
      radius: 22,
      shadow: context.prism.paneShadow,
    ),
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PrismIconButton(icon: PrismIcons.minus, label: '缩小', onPressed: () => zoom(1 / 1.2)),
        PrismIconButton(icon: PrismIcons.expand, label: label, onPressed: reset),
        PrismIconButton(icon: PrismIcons.plus, label: '放大', onPressed: () => zoom(1.2)),
      ],
    ),
  );
}

class _Legend extends StatelessWidget {
  const _Legend(this.rows);
  final List<Neighbor> rows;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final kinds = {for (final n in rows) n.relation.kind!};
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: context.surface(fill: t.pane, radius: 18),
      child: SingleChildScrollView(
        primary: false,
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: 8,
          children: [
            if (rows.any((r) => !r.relation.accepted))
              Row(
                spacing: 3,
                children: [
                  for (var i = 0; i < 2; i++)
                    SizedBox(width: 4, height: 1.5, child: ColoredBox(color: t.ink2)),
                  label('AI', size: PrismSize.badge, color: t.ink2),
                ],
              ),
            for (final kind in kinds)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 3,
                children: [
                  dot(edgeColor(t, kind), size: 5),
                  label(relationName(kind), size: PrismSize.badge, color: t.ink2),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Only suggestions use a broken line. Colour always denotes the relation kind.
void _drawEdge(Canvas canvas, Path path, Paint paint, bool candidate) {
  if (!candidate) {
    canvas.drawPath(path, paint);
    return;
  }
  paint.color = paint.color.withValues(alpha: .62);
  paint.strokeWidth *= .8;
  for (final metric in path.computeMetrics()) {
    for (double start = 0; start < metric.length; start += 10) {
      canvas.drawPath(metric.extractPath(start, start + 5), paint);
    }
  }
}

class _NodeStyle {
  _NodeStyle(this.t, PrismObject node)
    : cognition = GraphLayer.cognition.types.contains(node.type),
      theme = node.type == 'question' || node.type == 'topic';

  final PrismTokens t;
  final bool cognition, theme;

  Color get fill =>
      cognition ? Color.alphaBlend(t.accent.withValues(alpha: .035), t.subtle) : t.elevated;
  Color get stroke => theme ? t.sigQuote.withValues(alpha: .5) : t.line;
  Widget? get indicator => cognition
      ? PrismIcon(PrismIcons.sparkles, color: t.accentInk, size: 13)
      : theme
      ? dot(t.sigQuote)
      : null;
  TextStyle title(double size, bool selected) => theme
      ? PrismTypography.serif(size, color: t.ink1)
      : PrismTypography.ui(
          size,
          weight: selected ? FontWeight.w600 : FontWeight.w500,
          color: t.ink1,
          height: 1.36,
        );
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
    final center = kind == null;
    final style = _NodeStyle(t, node);
    final radius = center ? 14.0 : 11.0;
    final date = wall(node.created);
    final subtitle = '${nodeType(node)}${date == null ? '' : ' · ${date.month}月${date.day}日'}';
    final title = objectTitle(node);
    final text = Text(
      title,
      maxLines: compact ? 2 : 3,
      overflow: TextOverflow.ellipsis,
      style: style.title(
        center
            ? PrismSize.cardTitle.sp
            : compact
            ? PrismSize.caption.sp
            : PrismSize.secondary.sp,
        center,
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: PrismPressable(
        radius: radius,
        touchTarget: false,
        onPressed: onTap,
        label: center ? '查看节点详情' : '${relationName(kind)}，$title',
        builder: (context, state) => Container(
          key: ValueKey('graph-face-${node.id}-${kind ?? 'center'}'),
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          padding: compact
              ? EdgeInsets.symmetric(horizontal: center ? 13 : 9, vertical: center ? 10 : 7)
              : EdgeInsets.symmetric(horizontal: center ? 17 : 13, vertical: center ? 13 : 10),
          decoration: context.surface(
            radius: radius,
            fill: style.fill,
            stroke: center || state == PrismInteraction.hovered ? t.accent : style.stroke,
            shadow: [
              if (center) BoxShadow(color: t.accentSoft, spreadRadius: 4),
              ...t.nodeShadow,
            ],
          ),
          child: compact
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    ?style.indicator,
                    Flexible(child: text),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        ?style.indicator,
                        Flexible(
                          child: label(subtitle, size: PrismSize.badge, color: t.ink2),
                        ),
                      ],
                    ),
                    text,
                  ],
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
      child: label(relationName(kind), size: PrismSize.badge, strong: true, color: color),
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

typedef _Line = ({Offset end, String kind, bool candidate});

class _Connections extends CustomPainter {
  const _Connections(this.t, this.lines, this.compact, this.origin);
  final Offset origin;
  final PrismTokens t;
  final List<_Line> lines;
  final bool compact;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final l in lines) {
      final d = l.end - origin;
      final base = edgeColor(t, l.kind);
      paint
        ..strokeWidth = compact ? 1.7 : 2.0
        ..color = base.a < 1 ? base : base.withValues(alpha: .83);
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
      _drawEdge(canvas, path, paint, l.candidate);
    }
  }

  @override
  bool shouldRepaint(_Connections oldDelegate) =>
      oldDelegate.t != t ||
      oldDelegate.lines != lines ||
      oldDelegate.compact != compact ||
      oldDelegate.origin != origin;
}
