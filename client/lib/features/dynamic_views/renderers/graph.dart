import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/graph/inspector.dart';
import 'package:prism_client/state/session.dart';

final _graph = StateNotifierProvider.autoDispose
    .family<ProjectionReader<Neighborhood>, AsyncValue<Neighborhood>, (ViewKey, String)>(
      (ref, k) => ProjectionReader(
        ref.watch(libraryProvider),
        () => CollectionGraph(k.$1, k.$2),
        collectionTypes,
      ),
    );

class CollectionGraphView extends ConsumerStatefulWidget {
  const CollectionGraphView(this.frame, {super.key});
  final ViewFrame frame;
  @override
  ConsumerState<CollectionGraphView> createState() => _CollectionGraphViewState();
}

class _CollectionGraphViewState extends ConsumerState<CollectionGraphView> {
  final camera = TransformationController();
  String? selected;
  bool showList = false;
  Offset arrival = Offset.zero;
  @override
  void dispose() {
    camera.dispose();
    super.dispose();
  }

  void change(String id, [Offset move = Offset.zero]) {
    setState(() {
      selected = id;
      arrival = move;
      camera.value = Matrix4.identity();
    });
  }

  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    final visible = {for (final r in frame.rows) r.id: r};
    final center = visible[selected] ?? frame.rows.first;
    Future<void> chooseCenter(BuildContext button) async {
      final id = await chooseValue(button, '选择中心记录', {
        for (final r in frame.rows) r.id: r.title,
      }, selected: center.id);
      if (mounted && id != null) change(id);
    }

    final state = ref.watch(_graph((frame.data.key, center.id)));
    final all = state.valueOrNull;
    if (all == null || all.center == null) {
      return NoticeView(
        state.isLoading ? '正在读取关联…' : '这条记录暂时没有可查看的关联。',
        action: state.isLoading || visible.length < 2
            ? null
            : Builder(
                builder: (button) => PrismButton(
                  key: const ValueKey('choose-center'),
                  label: '选择其他记录',
                  onPressed: () => chooseCenter(button),
                ),
              ),
      );
    }
    final graph = Neighborhood(all.center, {
      for (final e in all.list.entries)
        if (e.value.any((n) => visible.containsKey(n.node.id)))
          e.key: e.value.where((n) => visible.containsKey(n.node.id)).toList(),
    }, includeList: true);
    final t = context.prism;
    void pick(PrismObject o) => change(o.id);
    void open() => unawaited(frame.open(context, center));
    return LayoutBuilder(
      builder: (c, b) {
        final wide = b.maxWidth >= 930 && b.maxHeight >= 490 && context.scale < 1.3;
        final compact = !wide && b.maxWidth < 640;
        final forceList = b.maxWidth < 350 || context.scale >= 1.3;
        final list = showList || forceList;
        final viewer = GraphCanvas(
          graph: graph,
          camera: camera,
          compact: compact,
          onPick: (o, offset) => change(o.id, offset),
          onCenter: open,
          arrival: arrival,
        );
        final inspector = NodeInspector(
          graph: graph,
          onPick: pick,
          onOpen: open,
          preview: list || !wide,
          onList: () => setState(() => showList = true),
          listing: list,
        );
        final tools = Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
          child: Row(
            spacing: 9,
            children: [
              Expanded(
                child: ChoiceButton(
                  center.title,
                  key: const ValueKey('choose-center'),
                  onTap: chooseCenter,
                ),
              ),
              if (!forceList)
                PrismButton(
                  key: const ValueKey('local-graph-mode'),
                  label: list ? '图谱' : '全部关联',
                  style: PrismButtonStyle.secondary,
                  onPressed: () => setState(() => showList = !showList),
                ),
            ],
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            tools,
            Expanded(
              child: wide && !list
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: viewer),
                        SizedBox(width: 296, child: inspector),
                      ],
                    )
                  : ListView(
                      primary: false,
                      padding: const EdgeInsets.all(13),
                      children: [
                        if (!list)
                          Container(
                            height: compact ? 302 : 430,
                            decoration: c.surface(fill: t.subtle, radius: 12),
                            clipBehavior: Clip.antiAlias,
                            child: viewer,
                          ),
                        const SizedBox(height: 10),
                        inspector,
                        if (list) ...[
                          const SizedBox(height: 15),
                          GraphList(graph, onPick: pick, readOnly: true),
                        ],
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}
