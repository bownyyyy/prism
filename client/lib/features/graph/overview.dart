import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/graph/inspector.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

final overviewProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<GraphOverview>, AsyncValue<GraphOverview>, Set<GraphLayer>>(
      (ref, layers) => ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadGraphOverview(layers: layers, includeCandidates: true),
        projectionTypes,
      ),
    );

class GraphHeader extends ConsumerWidget {
  const GraphHeader({
    super.key,
    required this.focused,
    required this.onSwitch,
    required this.list,
    required this.toggle,
    required this.find,
    required this.create,
    this.back,
  });
  final bool focused, list;
  final VoidCallback onSwitch, toggle, find, create;
  final VoidCallback? back;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mobile = context.handset;
    final modes = Segments(
      items: const ['全景', '聚焦'],
      expand: mobile,
      index: focused ? 1 : 0,
      onSelect: (i) {
        if (focused != (i == 1)) onSwitch();
      },
    );
    final key = ValueKey(focused ? 'graph-list-toggle' : 'overview-list-toggle');
    final icon = list ? PrismIcons.graph : PrismIcons.list;
    final toggleLabel = list ? '图谱' : '列表';
    return PrismPageHeader(
      window: true,
      leading: back == null
          ? null
          : PrismIconButton(icon: PrismIcons.arrowLeft, label: '返回上个节点', onPressed: back),
      title: mobile ? '图谱' : '知识图谱',
      subBar: mobile ? modes : null,
      actions: [
        if (mobile) ...[
          PrismIconButton(key: key, icon: icon, label: toggleLabel, onPressed: toggle),
          PrismIconButton(icon: PrismIcons.search, label: '搜索', onPressed: find),
          PrismIconButton(icon: PrismIcons.plus, label: '新建', onPressed: create),
          PrismIconButton(
            icon: PrismIcons.settings,
            label: '设置',
            onPressed: () => navigate(context, ref, '/settings'),
          ),
        ] else ...[
          modes,
          PrismButton(
            key: key,
            label: toggleLabel,
            leading: icon,
            style: PrismButtonStyle.ghost,
            onPressed: toggle,
          ),
          PrismButton(
            label: '搜索',
            leading: PrismIcons.search,
            style: PrismButtonStyle.ghost,
            onPressed: find,
          ),
          PrismButton(
            label: '新建',
            leading: PrismIcons.plus,
            style: PrismButtonStyle.secondary,
            onPressed: create,
          ),
        ],
      ],
    );
  }
}

class GraphExploration extends ConsumerWidget {
  const GraphExploration({
    super.key,
    required this.layers,
    required this.changeLayers,
    required this.selected,
    required this.onSelect,
    required this.focus,
    required this.create,
    required this.find,
    required this.list,
    required this.toggle,
  });
  final Set<GraphLayer> layers;
  final ValueChanged<Set<GraphLayer>> changeLayers;
  final String? selected;
  final ValueChanged<String> onSelect;
  final void Function(String id, {bool list}) focus;
  final VoidCallback create, find, toggle;
  final bool list;

  static const _names = {
    GraphLayer.notes: '个人笔记',
    GraphLayer.cognition: 'AI 认知',
    GraphLayer.themes: '问题与主题',
  };

  Neighborhood? _neighborhood(GraphOverview? graph, String id) {
    if (graph == null) return null;
    final groups = <String, List<Neighbor>>{};
    final byId = {for (final item in graph.nodes) item.id: item};
    final center = byId[id];
    if (center == null) return null;
    for (final edge in graph.edges) {
      if (edge.from != id && edge.to != id) continue;
      final other = byId[edge.from == id ? edge.to : edge.from]!;
      (groups[edge.kind!] ??= []).add((relation: edge, node: other));
    }
    return Neighborhood(
      center,
      groups,
      includeList: true,
      candidates: graph.candidates.where((edge) => edge.from == id || edge.to == id),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(overviewProvider(layers));
    final graph = state.valueOrNull;
    final degrees = <String, int>{};
    if (graph != null) {
      for (final edge in graph.edges) {
        for (final id in [edge.from!, edge.to!]) {
          degrees[id] = (degrees[id] ?? 0) + 1;
        }
      }
    }
    final nodes = graph?.nodes ?? const <PrismObject>[];
    final node =
        nodes.where((o) => o.id == selected).firstOrNull ??
        (nodes.isEmpty
            ? null
            : nodes.reduce((a, b) => (degrees[a.id] ?? 0) >= (degrees[b.id] ?? 0) ? a : b));
    final t = context.prism;
    void drill() => node == null ? find() : focus(node.id);
    return WorkspacePane(
      header: GraphHeader(
        focused: false,
        onSwitch: drill,
        list: list,
        toggle: toggle,
        find: find,
        create: create,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            primary: false,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              spacing: 6,
              children: [
                for (final layer in GraphLayer.values)
                  PrismFilterChip(
                    key: ValueKey('layer-${layer.name}'),
                    label: _names[layer]!,
                    selected: layers.contains(layer),
                    onSelected: (value) {
                      final next = {...layers};
                      if (value) {
                        next.add(layer);
                      } else {
                        next.remove(layer);
                      }
                      changeLayers(Set.unmodifiable(next));
                    },
                  ),
                if (graph != null && !context.narrow)
                  label(
                    '${nodes.length} 个节点 · ${graph.edges.length} 条联系',
                    color: t.ink3,
                    size: PrismSize.caption,
                  ),
              ],
            ),
          ),
          Expanded(
            child: graph == null || node == null
                ? state.isLoading
                      ? const SizedBox.shrink()
                      : NoticeView(
                          state.hasError
                              ? failureText(state.error!)
                              : layers.isEmpty
                              ? '选择要查看的图层'
                              : '还没有可展示的资料',
                          icon: const PrismIcon(PrismIcons.graph, size: 26),
                          action: PrismButton(
                            label: '新建',
                            leading: PrismIcons.plus,
                            onPressed: create,
                          ),
                        )
                : LayoutBuilder(
                    builder: (context, box) {
                      final split =
                          !context.narrow &&
                          box.maxWidth >= 860 &&
                          context.scale <= 1.4 &&
                          box.maxHeight >= 380;
                      final neighborhood = _neighborhood(graph, node.id)!;
                      void select(PrismObject item) {
                        if (nodes.any((o) => o.id == item.id)) {
                          onSelect(item.id);
                        } else {
                          focus(item.id);
                        }
                      }

                      void inspect(String id) => showNodeInspector(
                        context,
                        ref,
                        watch: (ref) =>
                            _neighborhood(ref.watch(overviewProvider(layers)).valueOrNull, id),
                        onPick: select,
                        onFocus: () => focus(id),
                        onList: () => focus(id, list: true),
                      );

                      final main = list
                          ? ListView(
                              primary: false,
                              padding: const EdgeInsets.all(16),
                              children: [
                                for (final cluster in graph.clusters) ...[
                                  if (cluster.length > 1)
                                    label(
                                      '${cluster.length} 个相连节点',
                                      color: t.ink3,
                                      size: PrismSize.caption,
                                    ),
                                  for (final item in cluster)
                                    HoverTile(
                                      active: item.id == node.id,
                                      key: ValueKey('overview-list-${item.id}'),
                                      onTap: () {
                                        select(item);
                                        if (!split) inspect(item.id);
                                      },
                                      touch: true,
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        spacing: 5,
                                        children: [
                                          label(
                                            nodeType(item),
                                            color: t.ink2,
                                            size: PrismSize.caption,
                                          ),
                                          label(objectTitle(item), lines: 3, medium: true),
                                        ],
                                      ),
                                    ),
                                ],
                              ],
                            )
                          : GraphOverviewCanvas(graph: graph, selected: node.id, onPick: select);
                      if (split) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: main),
                            SizedBox(
                              width: 320,
                              child: NodeInspector(
                                graph: neighborhood,
                                onPick: select,
                                onFocus: drill,
                                onList: () => focus(node.id, list: true),
                              ),
                            ),
                          ],
                        );
                      }
                      if (list) return main;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: main),
                          NodeSummary(graph: neighborhood, onTap: () => inspect(node.id)),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
