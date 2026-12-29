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
        () => LoadGraph(key.id, includeList: key.list),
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
  final _preview = GlobalKey();
  Offset _arrival = Offset.zero;
  Size _size = Size.zero;
  bool _list = false, _overviewList = false;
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
    final item = await chooseObject(context);
    if (mounted && item != null) pick(item.ref.id);
  }

  Future<void> _new(ValueChanged<String> pick) async {
    final item = await sheetDialog<PrismObject>(context, const NewKnowledge());
    if (mounted && item != null) pick(item.id);
  }

  @override
  Widget build(BuildContext context) {
    final uri = GoRouterState.of(context).uri;
    if (!uri.queryParameters.containsKey('id')) {
      void focus(String id) {
        _selected = id;
        _list = false;
        _go(graphPath(id));
      }

      return GraphExploration(
        layers: _layers,
        changeLayers: (layers) => setState(() => _layers = layers),
        selected: _selected,
        onSelect: (id) => setState(() => _selected = id),
        focus: focus,
        create: () => _new(focus),
        find: () => _find(focus),
        list: _overviewList,
        toggle: () => setState(() => _overviewList = !_overviewList),
      );
    }
    final trail = uri.graphTrail;
    final mobile = context.handset;
    final t = context.prism;
    return LayoutBuilder(
      builder: (context, box) {
        final split =
            !context.narrow && box.maxWidth >= 870 && context.scale < 1.65 && box.maxHeight >= 460;
        final forceList =
            context.scale >= 1.3 ||
            (mobile ? box.maxWidth < 350 : box.maxWidth < 650 || box.maxHeight < 500);
        final list = _list || forceList;
        final current = ref.watch(graphProvider((id: uri.queryParameters['id'], list: list)));
        final graph = current.valueOrNull;
        final center = graph?.center;
        final previous = trail.isEmpty
            ? null
            : ref.watch(graphProvider((id: trail.last, list: false))).valueOrNull?.center;
        void back() {
          if (trail.isNotEmpty) {
            _go(uri.previousGraph);
            return;
          }
          if (_list) {
            setState(() => _list = false);
            return;
          }
          _go('/graph');
        }

        void home() {
          if (trail.isEmpty) {
            _reset();
            return;
          }
          _go(graphPath(trail.first));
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

        void showList() {
          setState(() => _list = true);
          _reset();
        }

        void change(PrismObject o) => pick(o.id);
        void inspect() {
          if (!split && !mobile && !list && graph != null) {
            unawaited(
              sheetDialog<void>(
                context,
                Builder(
                  builder: (sheet) => NodeInspector(
                    graph: graph,
                    preview: true,
                    onPick: change,
                    onList: () {
                      Navigator.pop(sheet);
                      showList();
                    },
                  ),
                ),
              ),
            );
          }
          final c = _preview.currentContext;
          if (c != null) {
            unawaited(
              Scrollable.ensureVisible(
                c,
                duration: PrismMotion.duration(context, PrismMotion.sidebar),
                alignment: .2,
              ),
            );
          }
          _reset();
        }

        final commands = Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 2,
          children: [
            if (!forceList && center != null) ...[
              if (!mobile)
                _Command('图谱', active: !list, action: () => setState(() => _list = false)),
              _Command(
                mobile && list ? '图谱' : '列表',
                key: const ValueKey('graph-list-toggle'),
                active: list,
                action: () => setState(() => _list = !list),
              ),
            ],
            if (mobile)
              _Command('搜索', action: () => unawaited(_find(pick)))
            else
              PrismIconButton(
                icon: PrismIcons.search,
                label: '搜索节点',
                size: 14,
                onPressed: () => _find(pick),
              ),
            if (mobile || box.maxWidth < 700 || context.scale >= 1.3)
              PrismIconButton(
                icon: PrismIcons.plus,
                label: '新建问题 / Wiki',
                onPressed: () => _new(pick),
              )
            else
              _Command('+ 新建问题 / Wiki', active: true, action: () => unawaited(_new(pick))),
          ],
        );
        final title = GraphModes(focused: true, onSwitch: () => _go('/graph'));
        final header = PaneBar(
          window: !split || center == null,
          divider: !mobile,
          leading: trail.isEmpty
              ? null
              : PrismIconButton(icon: PrismIcons.arrowLeft, label: '返回上个节点', onPressed: back),
          title: title,
          children: [commands],
        );
        Widget content;
        if (graph == null || center == null) {
          content = WorkspacePane(
            header: header,
            child: current.isLoading
                ? const SizedBox.shrink()
                : NoticeView(
                    current.hasError
                        ? failureText(current.error!)
                        : uri.queryParameters['id'] != null
                        ? '该节点已不可用'
                        : '还没有可展示的资料',
                    detail: '从一篇笔记或一个问题开始。',
                    icon: const PrismIcon(PrismIcons.graph, size: 28),
                    action: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        PrismButton(
                          label: '搜索',
                          style: PrismButtonStyle.secondary,
                          onPressed: () => _find(pick),
                        ),
                        PrismButton(label: '新建问题 / Wiki', onPressed: () => _new(pick)),
                      ],
                    ),
                  ),
          );
        } else {
          final details = NodeInspector(
            graph: graph,
            onPick: change,
            onList: showList,
            preview: !split,
            listing: list,
          );
          final viewer = LayoutBuilder(
            builder: (context, b) {
              _size = b.biggest;
              return GraphCanvas(
                graph: graph,
                camera: _camera,
                compact: mobile,
                arrival: _arrival,
                onCenter: inspect,
                onPick: (o, offset) => pick(o.id, offset),
              );
            },
          );
          Widget main;
          if (list || mobile) {
            main = WorkspacePane(
              header: header,
              child: SingleChildScrollView(
                primary: false,
                key: ValueKey(('graph-scroll', center.id, list)),
                padding: EdgeInsets.fromLTRB(
                  mobile ? 12 : 18,
                  mobile ? 2 : 16,
                  mobile ? 12 : 18,
                  18,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    if (!list)
                      Container(
                        height: 286 * context.scale.clamp(1.0, 1.3),
                        clipBehavior: Clip.antiAlias,
                        decoration: context.surface(fill: t.subtle, radius: 16),
                        child: mobile ? RepaintBoundary(child: viewer) : viewer,
                      ),
                    if (!split) KeyedSubtree(key: _preview, child: details),
                    if (list) GraphList(graph, onPick: change),
                  ],
                ),
              ),
            );
          } else {
            final backTitle = previous == null ? '上个节点' : objectTitle(previous);
            final canvasWidth = box.maxWidth - (split ? 303 : 0);
            final short = canvasWidth < 680 || context.scale > 1.12;
            main = WorkspacePane(
              header: header,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  viewer,
                  Positioned(
                    top: 14,
                    left: 14,
                    right: 14,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 10,
                      children: [
                        Flexible(
                          child: _Float(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 4,
                              children: [
                                if (trail.isNotEmpty) ...[
                                  Flexible(
                                    child: HoverTile(
                                      hint: '返回上个节点',
                                      onTap: back,
                                      padding: const EdgeInsets.symmetric(vertical: 5),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        spacing: 4,
                                        children: [
                                          PrismIcon(PrismIcons.arrowLeft, size: 13, color: t.ink2),
                                          Flexible(child: label(backTitle, color: t.ink2)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  label('/', color: t.ink3),
                                ] else
                                  PrismIcon(PrismIcons.graph, size: 14, color: t.ink2),
                                Flexible(flex: 2, child: label(objectTitle(center), strong: true)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 14,
                    bottom: 14,
                    right: 14,
                    child: Row(
                      spacing: 8,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: _Float(
                            child: Wrap(
                              spacing: 10,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final k in const [
                                  'answers',
                                  'supports',
                                  'references',
                                  'contradicts',
                                ])
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 4,
                                    children: [
                                      _Swatch(k),
                                      label(
                                        relationName(k),
                                        size: PrismSize.caption,
                                        color: t.ink2,
                                      ),
                                    ],
                                  ),
                                if (!short)
                                  label('· 仅展示已核查关联', size: PrismSize.badge, color: t.ink2),
                                if (graph.count >
                                    canvasNeighbors(
                                      graph,
                                      !short && box.maxHeight > 530 ? 6 : 4,
                                    ).length)
                                  _Command('全部关联 · ${graph.count}', action: showList, active: true),
                              ],
                            ),
                          ),
                        ),
                        _Float(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PrismIconButton(
                                icon: PrismIcons.minus,
                                label: '缩小',
                                size: 14,
                                onPressed: () => _zoom(1 / 1.2),
                              ),
                              ValueListenableBuilder<Matrix4>(
                                valueListenable: _camera,
                                builder: (context, value, _) => HoverTile(
                                  hint: '恢复为 100%',
                                  onTap: _reset,
                                  child: label(
                                    '${(value.getMaxScaleOnAxis() * 100).round()}%',
                                    size: PrismSize.caption,
                                  ),
                                ),
                              ),
                              PrismIconButton(
                                icon: PrismIcons.plus,
                                label: '放大',
                                size: 14,
                                onPressed: () => _zoom(1.2),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!split)
                    Positioned(
                      bottom: 68,
                      left: 32,
                      right: 32,
                      child: Align(
                        alignment: Alignment.center,
                        child: PrismButton(
                          label: '节点详情',
                          style: PrismButtonStyle.secondary,
                          onPressed: inspect,
                        ),
                      ),
                    ),
                ],
              ),
            );
          }
          content = split
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: main),
                    const SizedBox(width: 7),
                    SizedBox(key: _preview, width: 296, child: details),
                  ],
                )
              : main;
        }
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
      },
    );
  }
}

class _Command extends StatelessWidget {
  const _Command(this.text, {super.key, required this.action, this.active = false});
  final String text;
  final VoidCallback action;
  final bool active;
  @override
  Widget build(BuildContext context) => HoverTile(
    onTap: action,
    padding: EdgeInsets.symmetric(vertical: context.handset ? 9 : 5, horizontal: 5),
    child: label(
      text,
      color: active ? context.prism.ink1 : context.prism.ink2,
      medium: !active,
      strong: active,
    ),
  );
}

class _Float extends StatelessWidget {
  const _Float({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: context.topLight(10, elevated: true),
    child: Container(
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: context.surface(
        fill: context.prism.pane,
        stroke: context.prism.line2,
        shadow: context.prism.nodeShadow,
      ),
      child: Align(widthFactor: 1, heightFactor: 1, child: child),
    ),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.kind);
  final String kind;
  @override
  Widget build(BuildContext context) {
    final c = edgeColor(context.prism, kind);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        for (var i = 0; i < (kind == 'contradicts' ? 3 : 1); i++)
          SizedBox(
            width: kind == 'contradicts' ? 3 : 13,
            height: 2,
            child: ColoredBox(color: c),
          ),
      ],
    );
  }
}
