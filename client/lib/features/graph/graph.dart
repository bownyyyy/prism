import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/graph/inspector.dart';
import 'package:prism_client/features/graph/overview.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

final graphProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<Neighborhood>, AsyncValue<Neighborhood>, ({String? id, bool list})>(
      (ref, key) => ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadGraph(key.id, includeList: key.list, includeCandidates: true),
        projectionTypes,
      ),
    );

class GraphScreen extends ConsumerStatefulWidget {
  const GraphScreen({super.key});
  @override
  ConsumerState<GraphScreen> createState() => _GraphScreenState();
}

class _GraphScreenState extends ConsumerState<GraphScreen> {
  final _camera = TransformationController();
  final _focus = FocusNode();
  Offset _arrival = Offset.zero;
  Size _size = Size.zero;
  bool? _list, _overviewList;
  String? _selected;
  Set<GraphLayer> _layers = GraphLayer.all;
  @override
  void dispose() {
    _camera.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _reset() => _camera.value = Matrix4.identity();
  void _pan(double dx, double dy) {
    _camera.value = Matrix4.translationValues(dx, dy, 0)..multiply(_camera.value);
  }

  void _zoom(double step) {
    final z = _camera.value.getMaxScaleOnAxis();
    final ratio = (z * step).clamp(.48, 3.2) / z;
    final p = _size.center(Offset.zero);
    _camera.value = Matrix4.translationValues(p.dx * (1 - ratio), p.dy * (1 - ratio), 0)
      ..scaleByDouble(ratio, ratio, ratio, 1)
      ..multiply(_camera.value);
  }

  void _go(String path, {Offset shift = Offset.zero}) {
    _arrival = shift;
    _reset();
    context.go(path);
    _focus.requestFocus();
  }

  Future<void> _find(ValueChanged<String> pick) async {
    final item = await showPrismModalSheet<ObjectChoice>(context, const GraphSearch());
    if (mounted && item != null) pick(item.ref.id);
  }

  Future<void> _new(ValueChanged<String> pick) async {
    final item = await showPrismModalSheet<PrismObject>(context, const NewKnowledge());
    if (mounted && item != null) pick(item.id);
  }

  @override
  Widget build(BuildContext context) {
    final uri = GoRouterState.of(context).uri;
    if (!uri.queryParameters.containsKey('id')) {
      void focus(String id, {bool list = false}) {
        _selected = id;
        _list = list ? true : null;
        _go(graphPath(id));
      }

      final list = _overviewList ?? context.scale > 1.6;
      return GraphExploration(
        layers: _layers,
        changeLayers: (layers) => setState(() => _layers = layers),
        selected: _selected,
        onSelect: (id) => setState(() => _selected = id),
        focus: focus,
        create: () => _new(focus),
        find: () => _find(focus),
        list: list,
        toggle: () => setState(() => _overviewList = !list),
      );
    }
    final trail = uri.graphTrail;
    final list = _list ?? context.scale >= 1.3;
    final provider = graphProvider((id: uri.queryParameters['id'], list: list));
    final current = ref.watch(provider);
    final graph = current.valueOrNull;
    final center = graph?.center;
    final previous = trail.isEmpty || context.handset
        ? null
        : ref.watch(graphProvider((id: trail.last, list: false))).valueOrNull?.center;
    void back() {
      if (trail.isNotEmpty) {
        _go(uri.previousGraph);
      } else if (list) {
        setState(() => _list = false);
      } else {
        _go('/graph');
      }
    }

    void home() {
      if (trail.isEmpty) {
        _reset();
      } else {
        _go(graphPath(trail.first));
      }
    }

    void pick(String id, [Offset shift = Offset.zero]) {
      if (id == center?.id) {
        _reset();
        return;
      }
      final stack = [...trail, if (center != null) center.id];
      _go(
        Uri(
          path: '/graph',
          queryParameters: {'id': id, if (stack.isNotEmpty) 'trail': stack.join(',')},
        ).toString(),
        shift: shift,
      );
    }

    void showList() => setState(() => _list = true);
    void change(PrismObject o) => pick(o.id);

    final header = GraphHeader(
      focused: true,
      onSwitch: () {
        _selected = center?.id;
        _go('/graph');
      },
      list: list,
      toggle: () => setState(() => _list = !list),
      find: () => _find(pick),
      create: () => _new(pick),
      back: trail.isNotEmpty && (context.handset || list) ? back : null,
    );
    final content = WorkspacePane(
      header: header,
      child: graph == null || center == null
          ? current.isLoading
                ? const SizedBox.shrink()
                : NoticeView(
                    current.hasError ? failureText(current.error!) : '该节点已不可用',
                    icon: const PrismIcon(PrismIcons.graph, size: 28),
                    action: PrismButton(
                      label: '搜索',
                      leading: PrismIcons.search,
                      onPressed: () => _find(pick),
                    ),
                  )
          : LayoutBuilder(
              builder: (context, box) {
                final split =
                    !context.narrow &&
                    box.maxWidth >= 870 &&
                    context.scale < 1.65 &&
                    box.maxHeight >= 410;
                final details = NodeInspector(
                  graph: graph,
                  onPick: change,
                  onList: showList,
                  preview: !split,
                  listing: list,
                );
                void inspect() {
                  if (split) {
                    _reset();
                    return;
                  }
                  unawaited(
                    showNodeInspector(
                      context,
                      ref,
                      watch: (ref) => ref.watch(provider).valueOrNull,
                      onPick: change,
                      onList: showList,
                    ),
                  );
                }

                final main = list
                    ? ListView(
                        primary: false,
                        key: ValueKey(('graph-scroll', center.id)),
                        padding: const EdgeInsets.all(16),
                        children: [
                          if (!split) ...[details, const SizedBox(height: 16)],
                          GraphList(graph, onPick: change),
                        ],
                      )
                    : LayoutBuilder(
                        builder: (context, bounds) {
                          _size = bounds.biggest;
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              GraphCanvas(
                                graph: graph,
                                camera: _camera,
                                compact: context.narrow || bounds.maxWidth < 600,
                                arrival: _arrival,
                                onCenter: inspect,
                                onPick: (o, offset) => pick(o.id, offset),
                                onZoom: _zoom,
                              ),
                              if (!context.handset)
                                Positioned(
                                  left: 16,
                                  right: 16,
                                  top: 12,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: _Breadcrumb(
                                      title: objectTitle(center),
                                      previous: trail.isEmpty
                                          ? null
                                          : previous == null
                                          ? '上个节点'
                                          : objectTitle(previous),
                                      back: back,
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      );
                if (split) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: main),
                      SizedBox(width: 320, child: details),
                    ],
                  );
                }
                if (list) return main;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: main),
                    NodeSummary(graph: graph, onTap: inspect),
                  ],
                );
              },
            ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _pan(-36, 0),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _pan(36, 0),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _pan(0, -36),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _pan(0, 36),
        for (final k in [
          LogicalKeyboardKey.equal,
          LogicalKeyboardKey.add,
          LogicalKeyboardKey.numpadAdd,
        ])
          SingleActivator(k): () => _zoom(1.2),
        const SingleActivator(LogicalKeyboardKey.equal, shift: true): () => _zoom(1.2),
        const SingleActivator(LogicalKeyboardKey.minus): () => _zoom(1 / 1.2),
        const SingleActivator(LogicalKeyboardKey.numpadSubtract): () => _zoom(1 / 1.2),
        const SingleActivator(LogicalKeyboardKey.home): home,
        const SingleActivator(LogicalKeyboardKey.escape): back,
      },
      child: Focus(focusNode: _focus, autofocus: true, child: content),
    );
  }
}

class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({required this.title, required this.previous, required this.back});
  final String title;
  final String? previous;
  final VoidCallback back;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: context.surface(fill: t.pane),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (previous != null) ...[
            Flexible(
              child: HoverTile(
                hint: '返回上个节点',
                onTap: back,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    const PrismIcon(PrismIcons.arrowLeft, size: 14),
                    Flexible(child: label(previous!, color: t.ink2)),
                  ],
                ),
              ),
            ),
            label('/', color: t.ink3),
          ] else
            const PrismIcon(PrismIcons.graph, size: 14),
          Flexible(flex: 2, child: label(title, strong: true)),
        ],
      ),
    );
  }
}
