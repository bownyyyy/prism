import 'package:flutter/material.dart';
import 'package:prism_client/features/dynamic_views/renderers/board.dart';
import 'package:prism_client/features/dynamic_views/renderers/calendar.dart';
import 'package:prism_client/features/dynamic_views/renderers/chart.dart';
import 'package:prism_client/features/dynamic_views/renderers/compare.dart';
import 'package:prism_client/features/dynamic_views/renderers/document.dart';
import 'package:prism_client/features/dynamic_views/renderers/form.dart';
import 'package:prism_client/features/dynamic_views/renderers/gallery.dart';
import 'package:prism_client/features/dynamic_views/renderers/graph.dart';
import 'package:prism_client/features/dynamic_views/renderers/list.dart';
import 'package:prism_client/features/dynamic_views/renderers/map.dart';
import 'package:prism_client/features/dynamic_views/renderers/table.dart';
import 'package:prism_client/features/dynamic_views/renderers/timeline.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';

export 'package:prism_client/domain/view_definition.dart';
export 'package:prism_client/features/collections/controller.dart'
    show CommandDispatcher, collectionProvider;

/// The typed parser and initial query live in the data worker. This final
/// step only sorts or narrows already-projected values. Selection of a
/// renderer is exhaustive, with no reflection or dynamic dispatch by name.
abstract final class ViewRegistry {
  static const parse = ViewDefinition.parse;
  static const parseField = FieldSpec.parse;

  static List<ViewRow> query(
    CollectionData data, {
    String text = '',
    String? sort,
    bool desc = false,
  }) {
    final q = text.trim().toLowerCase();
    final rows = data.rows
        .where(
          (row) =>
              q.isEmpty ||
              row.title.toLowerCase().contains(q) ||
              row.text.toLowerCase().contains(q) ||
              data.visibleFields.any((f) => row.display(f).toLowerCase().contains(q)),
        )
        .toList();
    if (sort != null) {
      rows.sort((a, b) {
        final c = compareValues(a.value(sort), b.value(sort));
        return c == 0
            ? a.id.compareTo(b.id)
            : desc
            ? -c
            : c;
      });
    }
    return rows;
  }

  static Widget render(ViewFrame frame) => switch (frame.data.view.kind) {
    ViewKind.list => RecordList(frame),
    ViewKind.table => RecordTable(frame),
    ViewKind.gallery => GalleryView(frame),
    ViewKind.document => DocumentWall(frame),
    ViewKind.form => FormView(frame),
    ViewKind.timeline => TimelineView(frame),
    ViewKind.calendar => CalendarView(frame),
    ViewKind.board => BoardView(frame),
    ViewKind.compare => CompareView(frame),
    ViewKind.graph => CollectionGraphView(frame),
    ViewKind.chart => ChartView(frame),
    ViewKind.map => PlaceView(frame),
  };
}

class DynamicViewRenderer extends StatefulWidget {
  const DynamicViewRenderer(this.data, {super.key, this.text = '', this.sort, this.desc = false});
  final CollectionData data;
  final String text;
  final String? sort;
  final bool desc;
  @override
  State<DynamicViewRenderer> createState() => _DynamicViewRendererState();
}

class _DynamicViewRendererState extends State<DynamicViewRenderer> {
  String? comparison;
  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final rows = ViewRegistry.query(data, text: widget.text, sort: widget.sort, desc: widget.desc);
    final frame = ViewFrame(data, rows, compare: (row) => setState(() => comparison = row.id));
    final focus = rows.where((r) => r.id == comparison).firstOrNull;
    if (focus != null && !data.view.fallback) {
      return CompareView(frame, first: focus.id, close: () => setState(() => comparison = null));
    }
    final empty =
        rows.isEmpty &&
        !const {
          ViewKind.form,
          ViewKind.calendar,
          ViewKind.document,
          ViewKind.board,
        }.contains(data.view.kind);
    final content = empty
        ? NoticeView(
            widget.text.trim().isEmpty ? '还没有记录' : '没有符合条件的记录',
            detail: data.editable ? '可以添加一条记录，或换个条件再看。' : null,
          )
        : ViewRegistry.render(frame);
    return KeyedSubtree(
      key: ValueKey('renderer-${data.view.kind.name}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (data.view.fallback || data.filterUnavailable)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: InlineNotice(data.view.fallback ? '暂时无法使用这个视图，先用只读列表查看。' : '部分筛选条件暂不可用。'),
            ),
          Expanded(child: content),
        ],
      ),
    );
  }
}
