import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

/// Read the same projection as the canvas while the sheet is open. Dispatch
/// navigation from the original page, after the overlay has popped.
Future<void> showNodeInspector(
  BuildContext context,
  WidgetRef ref, {
  required Neighborhood? Function(WidgetRef) watch,
  required ValueChanged<PrismObject> onPick,
  required VoidCallback onList,
  VoidCallback? onFocus,
}) async {
  final action = await showPrismModalSheet<VoidCallback>(
    context,
    Consumer(
      builder: (sheet, sheetRef, _) {
        final graph = watch(sheetRef);
        if (graph == null || graph.center == null) return label('该节点已不可用');
        void close(VoidCallback action) => Navigator.pop(sheet, action);
        return NodeInspector(
          graph: graph,
          onPick: (o) => close(() => onPick(o)),
          onList: () => close(onList),
          onFocus: onFocus == null ? null : () => close(onFocus),
          onNavigate: (path) => close(() => navigate(context, ref, path)),
        );
      },
    ),
  );
  if (context.mounted) action?.call();
}

class NodeSummary extends StatelessWidget {
  const NodeSummary({super.key, required this.graph, required this.onTap});
  final Neighborhood graph;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final node = graph.center!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: PrismCard(
        key: const ValueKey('graph-preview'),
        onTap: onTap,
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Text(
                    objectTitle(node),
                    style: PrismTypography.cardTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Row(
                    spacing: 6,
                    children: [
                      Flexible(
                        child: label(
                          '${nodeType(node)} · ${graph.count} 条关联',
                          size: PrismSize.caption,
                          color: t.ink2,
                        ),
                      ),
                      if (graph.candidates.isNotEmpty) ...[
                        PrismIcon(PrismIcons.sparkles, size: 13, color: t.accentInk),
                        Flexible(
                          child: label(
                            'AI 发现 ${graph.candidates.length}',
                            size: PrismSize.caption,
                            color: t.accentInk,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const PrismIcon(PrismIcons.chevronRight),
          ],
        ),
      ),
    );
  }
}

class NodeInspector extends ConsumerWidget {
  const NodeInspector({
    super.key,
    required this.graph,
    required this.onPick,
    required this.onList,
    this.preview = false,
    this.listing = false,
    this.onOpen,
    this.onFocus,
    this.onNavigate,
  });
  final Neighborhood graph;
  final ValueChanged<PrismObject> onPick;
  final VoidCallback onList;
  final bool preview, listing;

  /// A scoped inspector delegates opening to its parent. It cannot mutate
  /// global relationships or choose nodes outside that scope.
  final VoidCallback? onOpen;
  final VoidCallback? onFocus;
  final ValueChanged<String>? onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final center = graph.center!;
    final date = wall(center.created);
    final path = itemPath(center);
    final title = objectTitle(center);
    final open = onNavigate ?? (String path) => navigate(context, ref, path);
    final rows = graph.groups.values.expand((v) => v).take(10).toList();
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            label(
              '${nodeType(center)} · ${graph.count} 条关联',
              size: PrismSize.caption,
              color: t.ink2,
            ),
            if (onFocus != null)
              PrismButton(
                key: const ValueKey('graph-focus'),
                label: '聚焦',
                leading: PrismIcons.graph,
                style: PrismButtonStyle.ghost,
                onPressed: onFocus,
              )
            else if (date != null)
              label(shortDate(date), color: t.ink3, size: PrismSize.caption),
          ],
        ),
        Text(title, style: PrismTypography.section),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (path != null || onOpen != null)
              PrismButton(
                key: const ValueKey('graph-open'),
                label: '打开原文',
                onPressed: onOpen ?? () => open(path!),
              ),
            if (onOpen == null) ...[
              _AskAI(key: ValueKey(center.id), node: center, open: open),
              PrismButton(
                key: const ValueKey('graph-add'),
                label: '添加联系',
                leading: PrismIcons.plus,
                style: PrismButtonStyle.ghost,
                onPressed: () => showPrismModalSheet<void>(context, _LinkEditor(center)),
              ),
            ],
          ],
        ),
        if (onOpen == null && graph.candidates.isNotEmpty) ...[
          Text('AI 发现的关联', style: PrismTypography.cardTitle),
          for (final edge in graph.candidates)
            _Suggestion(key: ValueKey(edge.id), center: center, edge: edge, onPick: onPick),
        ],
        if ((!preview || listing) && center.text.isNotEmpty && title != center.text.trim())
          label(center.text, lines: listing ? null : 7, size: PrismSize.secondary, height: 1.6),
        if (!preview && !listing && rows.isNotEmpty) ...[
          Text('直接关联', style: PrismTypography.cardTitle),
          for (final row in rows) RelationTile(row, onPick: onPick, readOnly: onOpen != null),
        ],
        if (!listing && graph.count > (preview ? 0 : rows.length))
          PrismButton(
            label: '全部关联 · ${graph.count}',
            style: PrismButtonStyle.ghost,
            onPressed: onList,
          ),
      ],
    );
    if (onNavigate != null) return content;
    if (preview) return PrismCard(child: content);
    return SingleChildScrollView(
      primary: false,
      key: ValueKey(center.id),
      padding: const EdgeInsets.all(16),
      child: content,
    );
  }
}

class _AskAI extends ConsumerStatefulWidget {
  const _AskAI({super.key, required this.node, required this.open});
  final PrismObject node;
  final ValueChanged<String> open;

  @override
  ConsumerState<_AskAI> createState() => _AskAIState();
}

class _AskAIState extends ConsumerState<_AskAI> {
  bool _busy = false;

  Future<void> _ask() async {
    if (_busy) return;
    final node = widget.node;
    if (node.type == 'record' || node.type == 'topic') {
      final path = node.type == 'record' ? notePath(node.id) : topicPath(node.id);
      widget.open('$path?ask=1');
      return;
    }
    final title = objectTitle(node);
    setState(() => _busy = true);
    final chat = await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .request(CreateConversation(title: title, draft: '关于「$title」，帮我梳理相关笔记与思路：')),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (chat != null) widget.open(chatPath(chat.id));
  }

  @override
  Widget build(BuildContext context) => PrismButton(
    label: '问 AI',
    leading: PrismIcons.sparkles,
    style: PrismButtonStyle.capsule,
    onPressed: _busy ? null : _ask,
  );
}

class _Suggestion extends ConsumerStatefulWidget {
  const _Suggestion({super.key, required this.center, required this.edge, required this.onPick});
  final PrismObject center;
  final RelationObject edge;
  final ValueChanged<PrismObject> onPick;

  @override
  ConsumerState<_Suggestion> createState() => _SuggestionState();
}

class _SuggestionState extends ConsumerState<_Suggestion> {
  bool _busy = false;

  Future<void> _review(bool accept) async {
    if (_busy) return;
    setState(() => _busy = true);
    final edge = widget.edge;
    // The worker checks both endpoints again before saving the versioned edit.
    final saved = await attempt(
      context,
      () =>
          ref.read(libraryProvider).request(ReviewGraphCandidate(edge.id, edge.v, accept: accept)),
    );
    if (mounted && saved == null) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final edge = widget.edge;
    final row = candidateNeighbor(ref, widget.center, edge);
    if (row == null) return const SizedBox.shrink();
    final t = context.prism;
    return PrismCard(
      subtle: true,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          HoverTile(
            touch: true,
            onTap: () => widget.onPick(row.node),
            child: Align(
              alignment: Alignment.centerLeft,
              child: label(
                '${relationName(edge.kind)} · ${objectTitle(row.node)}',
                medium: true,
                lines: 3,
              ),
            ),
          ),
          if (edge.reason?.trim().isNotEmpty == true)
            label(edge.reason!, lines: null, size: PrismSize.caption, color: t.ink2),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              PrismButton(
                label: '忽略',
                style: PrismButtonStyle.ghost,
                onPressed: _busy ? null : () => _review(false),
              ),
              PrismButton(
                label: '确认',
                style: PrismButtonStyle.secondary,
                onPressed: _busy ? null : () => _review(true),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class RelationTile extends ConsumerWidget {
  const RelationTile(
    this.row, {
    super.key,
    required this.onPick,
    this.full = false,
    this.readOnly = false,
  });
  final bool readOnly;
  final Neighbor row;
  final ValueChanged<PrismObject> onPick;
  final bool full;

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final edge = row.relation;
    final confirmed = await confirmChoice(
      context,
      '移除联系？',
      '与「${objectTitle(row.node)}」的这条联系将无法恢复。两边的原文都会保留。',
      '确认移除',
    );
    if (!confirmed || !context.mounted) return;
    await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .save(Edit('relation', {'status': 'rejected'}, id: edge.id, expected: edge.v)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final o = row.node;
    final edge = row.relation;
    void menu([Offset? at]) {
      unawaited(
        showPrismActionSheet(
          context,
          title: objectTitle(o),
          anchor: at,
          actions: [
            PrismActionItem(label: '聚焦', icon: PrismIcons.graph, onTap: () => onPick(o)),
            PrismActionItem(
              label: '移除联系',
              icon: PrismIcons.minus,
              destructive: true,
              onTap: () => _remove(context, ref),
            ),
          ],
        ),
      );
    }

    final title = label(
      objectTitle(o),
      size: full ? PrismSize.body : PrismSize.secondary,
      lines: full || context.scale >= 1.3 ? null : 2,
      medium: full,
    );
    final tag = label(
      relationName(edge.kind),
      color: relationInk(t, edge.kind),
      medium: true,
      size: PrismSize.caption,
      lines: null,
    );
    return GestureDetector(
      onLongPress: readOnly ? null : menu,
      onSecondaryTapUp: readOnly ? null : (event) => menu(event.globalPosition),
      child: HoverTile(
        key: ValueKey('${full ? 'list' : 'inspect'}-${edge.id}'),
        onTap: () => onPick(o),
        touch: true,
        fill: full ? t.elevated : t.subtle,
        stroke: t.line,
        padding: EdgeInsets.all(full ? 12 : 10),
        child: full || context.scale >= 1.3
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 5,
                children: [
                  title,
                  if (full)
                    label(
                      '${nodeType(o)}${edge.reason?.isNotEmpty == true ? ' · ${edge.reason}' : ''}',
                      color: t.ink2,
                      lines: null,
                      size: PrismSize.label,
                    )
                  else
                    tag,
                ],
              )
            : Row(
                spacing: 6,
                children: [
                  Expanded(child: title),
                  tag,
                ],
              ),
      ),
    );
  }
}

class GraphList extends StatelessWidget {
  const GraphList(this.graph, {super.key, required this.onPick, this.readOnly = false});
  final bool readOnly;
  final Neighborhood graph;
  final ValueChanged<PrismObject> onPick;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text('全部关联 · ${graph.count}', style: PrismTypography.section),
        if (graph.list.isEmpty) label('暂无关联', color: t.ink2, lines: null),
        for (final group in graph.list.entries) ...[
          const SizedBox(height: 2),
          label(
            '${relationName(group.key)} · ${group.value.length}',
            size: PrismSize.label,
            strong: true,
            color: relationInk(t, group.key),
            lines: null,
          ),
          for (final row in group.value)
            RelationTile(row, onPick: onPick, full: true, readOnly: readOnly),
        ],
      ],
    );
  }
}

final _search = StateNotifierProvider.autoDispose
    .family<
      ProjectionReader<List<ObjectChoice>>,
      AsyncValue<List<ObjectChoice>>,
      ({String query, String? exclude, int limit})
    >(
      (ref, key) => ProjectionReader(
        ref.watch(libraryProvider),
        () => FindChoices(key.query, exclude: key.exclude, limit: key.limit),
        projectionTypes,
      ),
    );

class GraphSearch extends ConsumerStatefulWidget {
  const GraphSearch({super.key, this.exclude});
  final String? exclude;
  @override
  ConsumerState<GraphSearch> createState() => _GraphSearchState();
}

class _GraphSearchState extends ConsumerState<GraphSearch> {
  String _query = '';
  int _limit = 40;

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(_search((query: _query, exclude: widget.exclude, limit: _limit)));
    final items = result.valueOrNull ?? [];
    final t = context.prism;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        PrismSearchBar(
          key: const ValueKey('object-search'),
          hint: '搜索节点',
          autofocus: true,
          onChanged: (s) => setState(() {
            _query = s;
            _limit = 40;
          }),
        ),
        if (result.hasError)
          label(failureText(result.error!), lines: null)
        else if (items.isEmpty && !result.isLoading)
          label('没有找到相关节点', color: t.ink2)
        else
          SizedBox(
            height: (MediaQuery.sizeOf(context).height * .4).clamp(150, 360),
            child: ListView.builder(
              primary: false,
              itemCount: items.length + (items.length == _limit ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == items.length) {
                  return PrismButton(
                    label: '查看更多',
                    style: PrismButtonStyle.ghost,
                    onPressed: () => setState(() => _limit += 40),
                  );
                }
                final o = items[i];
                return HoverTile(
                  key: ValueKey('pick-${o.ref.id}'),
                  touch: true,
                  padding: const EdgeInsets.all(10),
                  onTap: () => Navigator.pop(context, o),
                  child: Row(
                    spacing: 10,
                    children: [
                      Flexible(
                        child: label(objectLabel(o.type), color: t.ink2, size: PrismSize.caption),
                      ),
                      Expanded(flex: 3, child: label(o.title, size: PrismSize.secondary, lines: 2)),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _LinkEditor extends ConsumerStatefulWidget {
  const _LinkEditor(this.center);
  final PrismObject center;
  @override
  ConsumerState<_LinkEditor> createState() => _LinkEditorState();
}

class _LinkEditorState extends ConsumerState<_LinkEditor> {
  ObjectChoice? _choice;
  String _kind = 'related_to', _reason = '';
  String? _error;
  bool _busy = false;
  Future<void> _pick() async {
    final choice = await showPrismModalSheet<ObjectChoice>(
      context,
      GraphSearch(exclude: widget.center.id),
    );
    if (mounted && choice != null) {
      setState(() {
        _choice = choice;
        _error = null;
      });
    }
  }

  Future<void> _save() async {
    if (_busy || _choice == null) return;
    setState(() => _busy = true);
    try {
      final other = _choice!.ref;
      final center = widget.center.ref;
      final incoming = const {'answers', 'supports', 'contradicts'}.contains(_kind);
      await ref
          .read(libraryProvider)
          .request(
            LinkObjects(
              incoming ? other : center,
              incoming ? center : other,
              _kind,
              reason: _reason,
            ),
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is WorkerFailure && e.code == FailureCode.denied
              ? '这条联系已存在或已被拒绝。'
              : failureText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text('添加联系', style: PrismTypography.section),
        label(objectTitle(widget.center), color: t.ink2, lines: 3),
        HoverTile(
          key: const ValueKey('choose-link'),
          touch: true,
          fill: t.subtle,
          padding: const EdgeInsets.all(10),
          onTap: _busy ? null : _pick,
          child: label(_choice?.title ?? '选择另一页…', size: PrismSize.secondary, lines: 3),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 5,
          children: [
            for (final kind in const [
              'related_to',
              'answers',
              'supports',
              'references',
              'contradicts',
            ])
              PrismFilterChip(
                label: relationName(kind),
                selected: _kind == kind,
                onSelected: _busy
                    ? null
                    : (_) => setState(() {
                        _kind = kind;
                        _error = null;
                      }),
              ),
          ],
        ),
        Field(hint: '写下关联的依据（选填）', lines: 4, onChanged: (s) => _reason = s),
        if (_error != null) label(_error!, lines: null, color: t.sigErr),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            PrismButton(
              label: '取消',
              style: PrismButtonStyle.ghost,
              onPressed: () => Navigator.pop(context),
            ),
            PrismButton(label: '确认添加', onPressed: _choice == null || _busy ? null : _save),
          ],
        ),
      ],
    );
  }
}

class NewKnowledge extends ConsumerStatefulWidget {
  const NewKnowledge({super.key});
  @override
  ConsumerState<NewKnowledge> createState() => _NewKnowledgeState();
}

class _NewKnowledgeState extends ConsumerState<NewKnowledge> {
  int _index = 0;
  String _title = '', _text = '';
  bool _busy = false;
  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    final saved = await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .save(
            Edit(_index == 0 ? 'question' : 'wiki', {
              'title': _title.trim(),
              'text': _text.trim().isEmpty ? _title.trim() : _text,
            }),
          ),
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() => _busy = false);
      return;
    }
    Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      Text('新建', style: PrismTypography.section),
      Segments(
        items: const ['问题', 'Wiki'],
        index: _index,
        expand: true,
        onSelect: (i) => setState(() => _index = i),
      ),
      Field(
        key: const ValueKey('knowledge-title'),
        autofocus: true,
        hint: _index == 0 ? '想问什么？' : '标题',
        onChanged: (v) => setState(() => _title = v),
      ),
      Field(hint: '正文（选填）', minLines: 3, lines: 8, onChanged: (v) => _text = v),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: [
          PrismButton(
            label: '取消',
            style: PrismButtonStyle.ghost,
            onPressed: () => Navigator.pop(context),
          ),
          PrismButton(label: '创建', onPressed: _title.trim().isEmpty || _busy ? null : _save),
        ],
      ),
    ],
  );
}
