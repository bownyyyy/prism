import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/graph/inspector.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

final overviewProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<GraphOverview>, AsyncValue<GraphOverview>, Set<GraphLayer>>(
      (ref, layers) => ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadGraphOverview(layers: layers),
        projectionTypes,
      ),
    );

class GraphModes extends StatelessWidget {
  const GraphModes({super.key, required this.focused, required this.onSwitch});
  final bool focused;
  final VoidCallback onSwitch;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    primary: false,
    scrollDirection: Axis.horizontal,
    child: Segments(
      items: const ['全景漫游', '聚焦邻域'],
      fontSize: PrismSize.caption,
      index: focused ? 1 : 0,
      onSelect: (i) {
        if (focused != (i == 1)) onSwitch();
      },
    ),
  );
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
  final ValueChanged<String> onSelect, focus;
  final VoidCallback create, find, toggle;
  final bool list;

  static const _names = {
    GraphLayer.notes: '个人笔记',
    GraphLayer.cognition: 'AI 认知',
    GraphLayer.themes: '问题与主题',
  };

  /// Only include edges in the currently visible layers, including when
  /// the inspected node also has links outside this bounded overview.
  Neighborhood _neighborhood(GraphOverview graph, PrismObject center) {
    final groups = <String, List<Neighbor>>{};
    final byId = {for (final item in graph.nodes) item.id: item};
    for (final edge in graph.edges) {
      if (edge.from != center.id && edge.to != center.id) continue;
      final other = byId[edge.from == center.id ? edge.to : edge.from]!;
      (groups[edge.kind!] ??= []).add((relation: edge, node: other));
    }
    return Neighborhood(center, groups, includeList: true);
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
    return LayoutBuilder(
      builder: (context, box) {
        final split = box.maxWidth >= 860 && context.scale <= 1.4 && box.maxHeight >= 490;
        final compact = box.maxWidth < 660 || context.scale > 1.3;
        final showList = list || context.scale > 1.6;
        void select(PrismObject item) => onSelect(item.id);
        void drill() {
          if (node == null) {
            find();
          } else {
            focus(node.id);
          }
        }

        final header = PaneBar(
          window: true,
          title: GraphModes(focused: false, onSwitch: drill),
          children: [
            if (context.scale <= 1.6)
              PrismButton(
                key: const ValueKey('overview-list-toggle'),
                label: list ? '图谱' : '列表',
                style: PrismButtonStyle.ghost,
                onPressed: toggle,
              ),
            PrismIconButton(icon: PrismIcons.search, label: '搜索节点', onPressed: find),
            if (compact)
              PrismIconButton(icon: PrismIcons.plus, label: '新建问题 / Wiki', onPressed: create)
            else
              PrismButton(
                label: '新建问题 / Wiki',
                leading: PrismIcons.plus,
                onPressed: create,
                style: PrismButtonStyle.ghost,
              ),
          ],
        );
        final filters = SingleChildScrollView(
          primary: false,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
              if (graph != null)
                label(
                  '${graph.nodes.length} 个节点 · ${graph.edges.length} 条联系',
                  color: t.ink3,
                  size: PrismSize.caption,
                ),
            ],
          ),
        );
        Widget body;
        if (graph == null || node == null) {
          body = state.isLoading
              ? const SizedBox.shrink()
              : NoticeView(
                  state.hasError
                      ? failureText(state.error!)
                      : layers.isEmpty
                      ? '选择要查看的图层'
                      : '还没有可展示的资料',
                  detail: '从一篇笔记或一个问题开始。',
                  icon: const PrismIcon(PrismIcons.graph, size: 26),
                  action: Wrap(
                    spacing: 6,
                    children: [
                      PrismButton(label: '搜索', style: PrismButtonStyle.secondary, onPressed: find),
                      PrismButton(label: '新建问题 / Wiki', onPressed: create),
                    ],
                  ),
                );
        } else {
          final neighborhood = _neighborhood(graph, node);
          final details = NodeInspector(
            graph: neighborhood,
            onPick: select,
            preview: !split,
            listing: showList,
            onFocus: drill,
            onList: drill,
          );
          final canvas = GraphOverviewCanvas(graph: graph, selected: node.id, onPick: select);
          final clusters = graph.clusters;
          final items = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              for (final cluster in clusters) ...[
                if (cluster.length > 1)
                  label('${cluster.length} 个相连节点', color: t.ink3, size: PrismSize.caption),
                for (final item in cluster)
                  HoverTile(
                    active: item.id == node.id,
                    key: ValueKey('overview-list-${item.id}'),
                    onTap: () => select(item),
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 5,
                      children: [
                        label(nodeType(item), color: t.ink2, size: PrismSize.caption),
                        label(objectTitle(item), lines: 3, medium: true),
                        if (!split && item.id == node.id) details,
                      ],
                    ),
                  ),
              ],
            ],
          );
          if (split) {
            body = Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: showList
                      ? SingleChildScrollView(
                          primary: false,
                          padding: const EdgeInsets.all(16),
                          child: items,
                        )
                      : canvas,
                ),
                SizedBox(width: 310, child: details),
              ],
            );
          } else {
            body = SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              child: showList
                  ? items
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        SizedBox(
                          height: (box.maxHeight * .48).clamp(236, 480),
                          child: ClipRRect(borderRadius: BorderRadius.circular(14), child: canvas),
                        ),
                        details,
                      ],
                    ),
            );
          }
        }
        return WorkspacePane(
          header: header,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              filters,
              Expanded(child: body),
            ],
          ),
        );
      },
    );
  }
}
