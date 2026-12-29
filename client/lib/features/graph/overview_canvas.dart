part of 'canvas.dart';

/// Place each component independently. Grow an axial grid from its hub and
/// minimize the total length to *already placed neighbours*. Fixed cells
/// reserve room for two lines of text and an edge label without overlaps.
/// The final shelf pass uses the viewport aspect ratio, never a random seed.
class OverviewLayout {
  const OverviewLayout(this.size, this.points);
  final Size size;
  final Map<String, Offset> points;
  static const card = Size(166, 84);

  static OverviewLayout build(GraphOverview graph, double aspect) {
    final adjacent = <String, Set<String>>{};
    for (final edge in graph.edges) {
      (adjacent[edge.from!] ??= {}).add(edge.to!);
      (adjacent[edge.to!] ??= {}).add(edge.from!);
    }
    final components = <OverviewLayout>[];
    int degree(String id) => adjacent[id]?.length ?? 0;
    for (final nodes in graph.clusters) {
      final ids = nodes.map((o) => o.id).toList()
        ..sort((a, b) {
          final rank = degree(b).compareTo(degree(a));
          return rank == 0 ? a.compareTo(b) : rank;
        });
      final points = <String, Offset>{};
      final frontier = <(int, int)>{(0, 0)};
      final occupied = <(int, int)>{};
      final remaining = ids.toSet();
      Offset point((int, int) cell) => Offset((cell.$1 + cell.$2 / 2) * 256, cell.$2 * 152.0);
      while (remaining.isNotEmpty) {
        final id = remaining.firstWhere(
          (id) => adjacent[id]?.any(points.containsKey) ?? false,
          orElse: () => remaining.first,
        );
        remaining.remove(id);
        final links = adjacent[id]?.map((k) => points[k]).nonNulls ?? const <Offset>[];
        double cost((int, int) cell) {
          final at = point(cell);
          return links.fold<double>(at.distance * .22, (value, p) => value + (p - at).distance);
        }

        final best = frontier.reduce((a, b) => cost(a) <= cost(b) ? a : b);
        final (x, y) = best;
        points[id] = point(best);
        occupied.add(best);
        frontier.remove(best);
        for (final cell in [
          (x + 1, y),
          (x - 1, y),
          (x, y - 1),
          (x, y + 1),
          (x - 1, y + 1),
          (x + 1, y - 1),
        ]) {
          if (!occupied.contains(cell)) frontier.add(cell);
        }
      }
      final xs = points.values.map((p) => p.dx), ys = points.values.map((p) => p.dy);
      final origin = Offset(xs.reduce(math.min), ys.reduce(math.min));
      final span = Offset(xs.reduce(math.max), ys.reduce(math.max)) - origin;
      final margin = Offset(card.width / 2 + 28, card.height / 2 + 30);
      components.add(
        OverviewLayout(
          Size(span.dx + margin.dx * 2, span.dy + margin.dy * 2),
          points.map((id, p) => MapEntry(id, p - origin + margin)),
        ),
      );
    }
    final area = components.fold<double>(0, (sum, c) => sum + c.size.width * c.size.height);
    final maxWidth = math.max(
      math.sqrt(area * aspect.clamp(.64, 2.35)),
      components.fold<double>(0, (w, c) => math.max(w, c.size.width)),
    );
    double x = 0, y = 0, width = 0, rowHeight = 0;
    final result = <String, Offset>{};
    for (final c in components) {
      if (x > 0 && x + c.size.width > maxWidth) {
        x = 0;
        y += rowHeight + 18;
        rowHeight = 0;
      }
      for (final entry in c.points.entries) {
        result[entry.key] = entry.value + Offset(x, y);
      }
      x += c.size.width;
      width = math.max(width, x);
      rowHeight = math.max(rowHeight, c.size.height);
      x += 18;
    }
    return OverviewLayout(Size(width, y + rowHeight), result);
  }
}

class GraphOverviewCanvas extends StatelessWidget {
  const GraphOverviewCanvas({
    super.key,
    required this.graph,
    required this.selected,
    required this.onPick,
  });
  final GraphOverview graph;
  final String selected;
  final ValueChanged<PrismObject> onPick;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (graph.nodes.isEmpty || box.biggest.isEmpty) return const SizedBox.shrink();
      final layout = OverviewLayout.build(graph, box.maxWidth / box.maxHeight);
      final t = context.prism;
      Widget place(Offset at, Widget child) => Positioned(
        left: at.dx,
        top: at.dy,
        child: FractionalTranslation(translation: const Offset(-.5, -.5), child: child),
      );
      final occupied = [
        for (final p in layout.points.values)
          Rect.fromCenter(
            center: p,
            width: OverviewLayout.card.width + 10,
            height: OverviewLayout.card.height + 10,
          ),
      ];
      final lines = <_Arc>[];
      final labels = <Widget>[];
      final pairs = <(String, String), int>{};
      for (final edge in [...graph.edges, ...graph.candidates]) {
        // Candidate endpoints can fall outside the bounded set of nodes.
        if (!layout.points.containsKey(edge.from) || !layout.points.containsKey(edge.to)) continue;
        final a = layout.points[edge.from]!, b = layout.points[edge.to]!;
        final forward = edge.from!.compareTo(edge.to!) < 0;
        final pair = forward ? (edge.from!, edge.to!) : (edge.to!, edge.from!);
        final rank = pairs.update(pair, (i) => i + 1, ifAbsent: () => 0);
        final direction = b - a;
        final normal = Offset(-direction.dy, direction.dx) / direction.distance;
        final bend = (rank.isEven ? 1 : -1) * (20.0 + rank * 32) * (forward ? 1 : -1);
        final knee = (a + b) * .5 + normal * bend;
        final selectedEdge = selected == edge.from || selected == edge.to;
        lines.add((
          from: a,
          to: b,
          control: knee,
          kind: edge.kind!,
          selected: selectedEdge,
          candidate: !edge.accepted,
        ));
        // Greedily place labels along the true curve. Dense crossings keep
        // their colour and remain fully described in the inspector and list.
        for (final u in [.5, .38, .62, .26, .74]) {
          final p = a * ((1 - u) * (1 - u)) + knee * (2 * u * (1 - u)) + b * (u * u);
          final rect = Rect.fromCenter(center: p, width: 60, height: 26);
          if (occupied.any((r) => r.overlaps(rect))) continue;
          occupied.add(rect);
          labels.add(
            place(
              p,
              IgnorePointer(
                child: Container(
                  key: ValueKey('overview-edge-${edge.id}'),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: context.surface(fill: t.pane, radius: 9),
                  child: label(
                    relationName(edge.kind),
                    size: PrismSize.badge,
                    color: relationInk(t, edge.kind),
                  ),
                ),
              ),
            ),
          );
          break;
        }
      }
      return _Panorama(
        key: ValueKey(layout.points.keys.join('|')),
        viewport: box.biggest,
        scene: layout.size,
        initial: layout.points[selected]!,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _OverviewEdges(t, lines)),
            ...labels,
            for (final node in graph.nodes)
              place(
                layout.points[node.id]!,
                _OverviewNode(node, selected: node.id == selected, onTap: () => onPick(node)),
              ),
          ],
        ),
      );
    },
  );
}

typedef _Arc = ({
  Offset from,
  Offset to,
  Offset control,
  String kind,
  bool selected,
  bool candidate,
});

class _OverviewEdges extends CustomPainter {
  const _OverviewEdges(this.tokens, this.lines);
  final PrismTokens tokens;
  final List<_Arc> lines;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final line in lines) {
      paint
        ..color = edgeColor(tokens, line.kind)
        ..strokeWidth = line.selected ? 2.4 : 1.6;
      final path = Path()
        ..moveTo(line.from.dx, line.from.dy)
        ..quadraticBezierTo(line.control.dx, line.control.dy, line.to.dx, line.to.dy);
      _drawEdge(canvas, path, paint, line.candidate);
    }
  }

  @override
  bool shouldRepaint(_OverviewEdges old) => old.lines != lines || old.tokens != tokens;
}

class _OverviewNode extends StatelessWidget {
  const _OverviewNode(this.node, {required this.selected, required this.onTap});
  final PrismObject node;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final style = _NodeStyle(t, node);
    return SizedBox.fromSize(
      size: OverviewLayout.card,
      child: PrismPressable(
        key: ValueKey('overview-node-${node.id}'),
        label: '查看${nodeType(node)}，${objectTitle(node)}',
        selected: selected,
        onPressed: onTap,
        radius: 12,
        touchTarget: false,
        builder: (context, state) => Container(
          key: ValueKey('overview-face-${node.id}'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: context.surface(
            fill: style.fill,
            radius: 12,
            stroke: selected || state == PrismInteraction.hovered ? t.accent : style.stroke,
            shadow: [
              if (selected) BoxShadow(color: t.accentSoft, spreadRadius: 4),
              ...t.nodeShadow,
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Row(
                spacing: 5,
                children: [
                  ?style.indicator,
                  Flexible(
                    child: label(nodeType(node), size: PrismSize.badge, color: t.ink2),
                  ),
                ],
              ),
              Flexible(
                child: Text(
                  objectTitle(node),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style.title(PrismSize.secondary.sp, selected),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Panorama extends StatefulWidget {
  const _Panorama({
    super.key,
    required this.viewport,
    required this.scene,
    required this.initial,
    required this.child,
  });
  final Size viewport, scene;
  final Offset initial;
  final Widget child;
  @override
  State<_Panorama> createState() => _PanoramaState();
}

class _PanoramaState extends State<_Panorama> {
  late final _camera = TransformationController(_initial());
  @override
  void didUpdateWidget(_Panorama oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.viewport == oldWidget.viewport && widget.scene == oldWidget.scene) return;
    // Keep the same scene point under the viewport centre through resizes.
    final delta = widget.viewport.center(Offset.zero) - oldWidget.viewport.center(Offset.zero);
    _camera.value = Matrix4.translationValues(delta.dx, delta.dy, 0)..multiply(_camera.value);
  }

  Matrix4 _initial() {
    final fit = _fit();
    if (fit.getMaxScaleOnAxis() >= .72) return fit;
    const zoom = .72;
    double start(double bound, double length, double center) {
      if (bound >= length * zoom) return (bound - length * zoom) / 2;
      return (bound / 2 - center * zoom).clamp(bound - length * zoom, 0);
    }

    return Matrix4.translationValues(
      start(widget.viewport.width, widget.scene.width, widget.initial.dx),
      start(widget.viewport.height, widget.scene.height, widget.initial.dy),
      0,
    )..scaleByDouble(zoom, zoom, zoom, 1);
  }

  Matrix4 _fit() {
    final b = widget.viewport, s = widget.scene;
    final scale = math.min(1.0, math.min(b.width / s.width, b.height / s.height));
    return Matrix4.translationValues(
      (b.width - s.width * scale) / 2,
      (b.height - s.height * scale) / 2,
      0,
    )..scaleByDouble(scale, scale, scale, 1);
  }

  void _zoom(double factor) {
    final current = _camera.value.getMaxScaleOnAxis();
    final ratio = (current * factor).clamp(.08, 4.0) / current;
    final p = widget.viewport.center(Offset.zero);
    _camera.value = Matrix4.translationValues(p.dx * (1 - ratio), p.dy * (1 - ratio), 0)
      ..scaleByDouble(ratio, ratio, ratio, 1)
      ..multiply(_camera.value);
  }

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return ColoredBox(
      color: t.subtle,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: CustomPaint(painter: _Dots(t.line2))),
          InteractiveViewer(
            key: const ValueKey('overview-viewer'),
            transformationController: _camera,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            constrained: false,
            minScale: .06,
            maxScale: 4,
            scaleFactor: 310,
            child: RepaintBoundary(
              child: SizedBox.fromSize(size: widget.scene, child: widget.child),
            ),
          ),
          Positioned(
            right: 16,
            bottom: 10,
            child: _Zoom(zoom: _zoom, reset: () => _camera.value = _fit(), label: '显示全部节点'),
          ),
        ],
      ),
    );
  }
}
