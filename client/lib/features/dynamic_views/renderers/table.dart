import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/dynamic_views/renderers/form.dart';
import 'package:prism_client/features/dynamic_views/renderers/list.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/state/session.dart';

typedef _Column = ({String id, String label, FieldSpec? field, int? compute, double base});
typedef CellKey = ({
  String book,
  int bookV,
  String view,
  int viewV,
  String row,
  int rowV,
  String plugin,
  int pluginV,
  int index,
  int schemaV,
});
final cellProvider = FutureProvider.autoDispose.family<String?, CellKey>((ref, key) async {
  final state = ref.watch(collectionProvider((id: key.book, view: key.view)));
  final data = state.valueOrNull;
  final row = data?.rows.where((r) => r.id == key.row && r.version == key.rowV).firstOrNull;
  if (data == null ||
      row == null ||
      data.columns.length <= key.index ||
      data.view.version != key.viewV ||
      data.item.version != key.bookV ||
      data.schema?.version != key.schemaV) {
    return null;
  }
  final col = data.columns[key.index];
  if (col.plugin.id != key.plugin || col.plugin.v != key.pluginV) return null;
  return ref
      .read(libraryProvider)
      .request(ComputeCell(data.version, row.ref, key.index, col.plugin));
});

class RecordTable extends ConsumerStatefulWidget {
  const RecordTable(this.frame, {super.key});
  final ViewFrame frame;
  @override
  ConsumerState<RecordTable> createState() => _RecordTableState();
}

/// One vertical list owns both the pinned cells and the scrollable columns.
/// The same horizontal offset drives all rows and the separate sticky header.
class _RecordTableState extends ConsumerState<RecordTable> {
  final _sizes = <String, double>{};
  final _x = ScrollController(keepScrollOffset: false);
  final _computedHeader = GlobalKey();
  final _offset = ValueNotifier<double>(0);
  bool cards = false, desc = false;
  String? _sort;
  String _aggregate = 'avg';
  String? _metric;
  final _verified = <String>{};
  ({String row, int version, String field})? _editing;
  ViewFrame get frame => widget.frame;
  @override
  void didUpdateWidget(RecordTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.frame.data, current = frame.data;
    if (old.policyVersion != current.policyVersion ||
        old.view.version != current.view.version ||
        old.schema?.version != current.schema?.version ||
        old.item.version != current.item.version) {
      _editing = null;
      _verified.clear();
    }
    final edit = _editing;
    if (edit != null && !frame.rows.any((r) => r.id == edit.row && r.version == edit.version)) {
      _editing = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _x.addListener(() => _offset.value = _x.offset);
  }

  @override
  void dispose() {
    _x.dispose();
    _offset.dispose();
    super.dispose();
  }

  List<_Column> _columns() {
    final result = <_Column>[];
    final fields = frame.fields;
    if (!fields.any((f) => f.kind == FieldKind.text && !f.multiple)) {
      result.add((id: '@title', label: '名称', field: null, compute: null, base: 185));
    }
    for (final f in fields) {
      final maxText = frame.rows
          .take(32)
          .map((r) => r.display(f).runes.length)
          .fold<int>(0, math.max);
      final base = switch (f.kind) {
        FieldKind.date => context.handset ? 68.0 : 83.0,
        FieldKind.boolean => 88.0,
        FieldKind.number =>
          context.handset ? 70.0 : 64.0 + (f.unit?.length ?? 1) * 9.0 + (maxText > 5 ? 12 : 0),
        FieldKind.text =>
          context.handset
              ? (maxText > 12 ? 205.0 : 165.0)
              : maxText > 12
              ? 276.0
              : 213.0,
        _ => 134.0,
      };
      result.add((
        id: f.id,
        label: f.label,
        field: f,
        compute: null,
        base: math.max(base, 38 + f.label.runes.length * 11.0),
      ));
    }
    for (final (i, c) in frame.data.columns.indexed) {
      final at = result.indexWhere((f) => f.id == c.after);
      result.insert(at < 0 ? result.length : at + 1, (
        id: '@compute$i',
        label: '${c.label}（自动计算）',
        field: null,
        compute: i,
        base: context.handset ? 142 : 179,
      ));
    }
    return result;
  }

  List<ViewRow> _rows() {
    final list = [...frame.rows];
    final sort = _sort;
    if (sort != null) {
      list.sort((a, b) {
        final d = compareValues(a.value(sort), b.value(sort));
        return d == 0
            ? a.id.compareTo(b.id)
            : desc
            ? -d
            : d;
      });
    }
    return list;
  }

  Widget _heading(_Column c, double width) {
    final t = context.prism;
    final current = _sort == (c.id == '@title' ? 'title' : c.id);
    return SizedBox(
      width: width,
      child: Stack(
        fit: StackFit.expand,
        children: [
          HoverTile(
            key: ValueKey('sort-${c.id}'),
            radius: 0,
            onTap: c.compute != null || c.field?.kind == FieldKind.media
                ? null
                : () => setState(() {
                    desc = current && !desc;
                    _sort = c.id == '@title' ? 'title' : c.id;
                  }),
            padding: EdgeInsets.symmetric(horizontal: context.handset ? 8 : 12),
            child: Row(
              spacing: 4,
              children: [
                Expanded(
                  child: label(
                    c.label,
                    strong: true,
                    color: current ? t.ink1 : t.ink2,
                    size: PrismSize.caption,
                  ),
                ),
                if (current)
                  PrismIcon(
                    desc ? PrismIcons.chevronDown : PrismIcons.arrowUp,
                    color: t.ink1,
                    size: 12,
                  ),
              ],
            ),
          ),
          if (!context.handset)
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: 10,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  key: ValueKey('resize-${c.id}'),
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (d) => setState(() {
                    _sizes[c.id] = ((_sizes[c.id] ?? width) + d.delta.dx).clamp(64.0, 560.0);
                  }),
                  onDoubleTap: () => setState(() => _sizes.remove(c.id)),
                  child: Center(
                    child: Container(width: context.hairline, height: 13, color: t.line),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _payload(_Column c, ViewRow row, double width) {
    final field = c.field;
    final day = field?.kind == FieldKind.date ? fieldDate(row.values[field!.id]) : null;
    final value = field == null
        ? row.title
        : day != null
        ? '${two(day.month)}.${two(day.day)}'
        : row.display(field);
    final editable = field != null && row.writable(field) && frame.data.editable;
    final inline =
        editable &&
        !context.handset &&
        !field.multiple &&
        const {FieldKind.text, FieldKind.number, FieldKind.date}.contains(field.kind);
    final edit = (row: row.id, version: row.version, field: c.id);
    if (inline && _editing == edit) {
      return SizedBox(
        width: width,
        child: Center(
          child: _InlineValue(
            key: ValueKey(edit),
            field: field,
            row: row,
            data: frame.data,
            close: () {
              if (mounted && _editing == edit) setState(() => _editing = null);
            },
          ),
        ),
      );
    }
    final strong = field == frame.first(FieldKind.text) || c.id == '@title';
    final cell = c.compute != null
        ? _computed(row, c.compute!)
        : field?.kind == FieldKind.boolean && !field!.multiple && !row.hidden.contains(field.id)
        ? EntryCheck(frame, row, field)
        : label(
            value.isEmpty ? '—' : value,
            strong: strong,
            size: PrismSize.secondary,
            color: value.isEmpty ? context.prism.ink3 : context.prism.ink1,
          );
    return SizedBox(
      width: width,
      child: HoverTile(
        key: ValueKey('cell-${row.id}-${c.id}'),
        radius: 0,
        onTap: () {
          if (inline) {
            setState(() => _editing = edit);
          } else if (editable) {
            unawaited(showEntryEditor(context, frame.data, row: row, only: field));
          } else {
            unawaited(frame.open(context, row));
          }
        },
        padding: EdgeInsets.symmetric(horizontal: context.handset ? 8 : 12),
        child: Align(alignment: Alignment.centerLeft, child: cell),
      ),
    );
  }

  Widget _computed(ViewRow row, int i) {
    final data = frame.data;
    final col = data.columns[i];
    final key = (
      book: data.item.id,
      bookV: data.item.version,
      view: data.view.id,
      viewV: data.view.version,
      row: row.id,
      rowV: row.version,
      plugin: col.plugin.id,
      pluginV: col.plugin.v!,
      index: i,
      schemaV: data.schema?.version ?? 0,
    );
    return Consumer(
      builder: (context, ref, _) {
        final result = ref.watch(cellProvider(key));
        final t = context.prism;
        final value = result.hasError ? null : result.valueOrNull;
        if (result.isLoading) return label('计算中…', color: t.ink2, size: PrismSize.caption);
        if (value == null) {
          return HoverTile(
            onTap: () => ref.invalidate(cellProvider(key)),
            hint: '计算暂不可用，点击重试',
            child: label('重试计算', color: t.ink2, size: PrismSize.caption),
          );
        }
        final tag = '${col.plugin.id}:${col.plugin.v}';
        if (!_verified.contains(tag)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                data.policyVersion == frame.data.policyVersion &&
                !_verified.contains(tag)) {
              setState(() => _verified.add(tag));
            }
          });
        }
        return Container(
          key: ValueKey('result-${row.id}-$i'),
          decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(6)),
          padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
          child: label(value, color: t.accentInk, strong: true, size: PrismSize.label),
        );
      },
    );
  }

  Widget _banner(ComputedColumn c) {
    final t = context.prism;
    final verified = _verified.contains('${c.plugin.id}:${c.plugin.v}');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: context.surface(fill: t.subtle, radius: 10),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        runSpacing: 5,
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text.rich(
            TextSpan(
              style: PrismTypography.ui(PrismSize.label.sp, color: t.ink2),
              children: [
                const TextSpan(
                  text: '计算插件  ',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                TextSpan(
                  text: '${c.plugin.id}@${c.release}',
                  style: PrismTypography.metric(PrismSize.caption.sp),
                ),
                const TextSpan(text: '  （纯函数沙箱，无联网与系统权限）'),
                TextSpan(text: '自动计算${c.label}。'),
              ],
            ),
          ),
          if (verified)
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                PrismIcon(PrismIcons.check, size: 13.5, color: t.sigOk),
                label('已验证', color: t.sigOk, strong: true),
              ],
            )
          else
            label('仅在个人服务器计算', size: PrismSize.caption, color: t.ink2),
        ],
      ),
    );
  }

  Widget _grid(List<ViewRow> rows, BoxConstraints b) {
    final t = context.prism;
    final mobile = context.handset;
    final columns = _columns();
    final scale = context.scale;
    final minimum = columns.fold<double>(0, (sum, c) => sum + c.base);
    final inner = b.maxWidth - 2 * context.hairline;
    // Keep a complete row visible in the stock 1210dp Windows workspace.
    // At smaller sizes switch to scrolling before numbers lose their units.
    final factor = math.max(scale * (mobile ? 1 : .87), inner / minimum);
    final widths = [
      for (final col in columns)
        _editing?.field == col.id
            ? math.max(
                _sizes[col.id] ?? col.base * factor,
                scale * (col.field?.kind == FieldKind.date ? 138.0 : 96.0),
              )
            : _sizes[col.id] ??
                  (col == columns.first && mobile
                      ? (col.base * scale).clamp(64.0, inner * .42)
                      : col.base * factor),
    ];
    final total = widths.fold<double>(0, (a, b) => a + b);
    if (total < inner) widths.last += inner - total;
    final pin = mobile && columns.length > 1;
    final scrollWidth = math.max(inner, total) - (pin ? widths.first : 0);
    final scaler = MediaQuery.textScalerOf(context);
    final rowHeight = math.max(44.0, 20 + scaler.scale(PrismSize.input.sp) * 1.5);
    final headHeight = math.max(35.0, 14 + scaler.scale(PrismSize.label.sp) * 1.4);
    final scroll = total > inner + 0.5;
    final bodyHeight = math.min(
      b.maxHeight,
      headHeight + rowHeight * rows.length + 2 * context.hairline + (scroll ? 10 : 0),
    );
    Widget strip(ViewRow? row) {
      final header = row == null;
      Widget item(int i) {
        if (!header) return _payload(columns[i], row, widths[i]);
        final child = _heading(columns[i], widths[i]);
        if (columns[i].compute == 0 && mobile) {
          return KeyedSubtree(key: _computedHeader, child: child);
        }
        return child;
      }

      final moving = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [for (int i = pin ? 1 : 0; i < columns.length; i++) item(i)],
      );
      final color = header ? t.subtle : t.pane;
      return Container(
        height: header ? headHeight : rowHeight,
        decoration: BoxDecoration(
          color: color,
          border: Border(bottom: context.edge),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pin)
              DecoratedBox(
                key: ValueKey('frozen-${row?.id ?? 'header'}'),
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(border: Border(right: context.edge)),
                child: item(0),
              ),
            Expanded(
              child: header
                  ? SingleChildScrollView(
                      controller: _x,
                      scrollDirection: Axis.horizontal,
                      physics: const ClampingScrollPhysics(),
                      child: SizedBox(width: scrollWidth, child: moving),
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragUpdate: scroll
                          ? (event) {
                              if (_x.hasClients) {
                                _x.jumpTo(
                                  (_x.offset - event.delta.dx).clamp(
                                    0,
                                    _x.position.maxScrollExtent,
                                  ),
                                );
                              }
                            }
                          : null,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.centerLeft,
                          minWidth: scrollWidth,
                          maxWidth: scrollWidth,
                          child: ValueListenableBuilder<double>(
                            valueListenable: _offset,
                            child: moving,
                            builder: (_, x, child) =>
                                Transform.translate(offset: Offset(-x, 0), child: child),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      );
    }

    return Align(
      alignment: Alignment.topLeft,
      child: Container(
        key: const ValueKey('data-table'),
        height: bodyHeight,
        clipBehavior: Clip.antiAlias,
        decoration: context.surface(fill: t.pane, radius: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            strip(null),
            Expanded(
              child: ListView.builder(
                primary: false,
                itemExtent: rowHeight,
                itemCount: rows.length,
                itemBuilder: (c, i) => strip(rows[i]),
              ),
            ),
            if (scroll)
              SizedBox(
                key: const ValueKey('table-scrollbar'),
                height: 10,
                child: LayoutBuilder(
                  builder: (c, box) {
                    final bar = box.maxWidth * inner / total;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (d) => _x.jumpTo(
                        (_x.offset + d.delta.dx * total / inner).clamp(
                          0,
                          _x.position.maxScrollExtent,
                        ),
                      ),
                      child: ValueListenableBuilder<double>(
                        valueListenable: _offset,
                        builder: (c, x, _) => Stack(
                          children: [
                            Positioned(
                              top: 3,
                              left: (x * inner / total).clamp(0, box.maxWidth - bar),
                              width: bar,
                              height: 4,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: t.line2,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pluginInfo({bool source = false}) async {
    final before = frame.data;
    final plugins = before.columns;
    if (plugins.isEmpty) return;
    final index = plugins.length == 1
        ? 0
        : await chooseValue(context, '选择计算列', {for (final (i, p) in plugins.indexed) i: p.label});
    if (!mounted || !identical(frame.data, before) || index == null) return;
    final plugin = plugins[index];
    if (source) {
      context.go(extensionPath(plugin.plugin.id));
    } else {
      await sheetDialog<void>(context, _banner(plugin));
    }
  }

  Future<void> _revealCalculation() async {
    final header = _computedHeader.currentContext;
    if (header == null || !_x.hasClients) return;
    final duration = PrismMotion.duration(context, PrismMotion.sidebar);
    await Scrollable.ensureVisible(
      header,
      alignment: 1,
      duration: duration,
      curve: PrismMotion.sidebarCurve,
    );
  }

  Widget _summary(List<ViewRow> rows) {
    final t = context.prism;
    final numbers = frame.fields
        .where(
          (f) =>
              f.kind == FieldKind.number &&
              !f.multiple &&
              rows.any((row) => row.values[f.id] is num),
        )
        .toList();
    final metric = numbers.where((f) => f.id == _metric).firstOrNull ?? numbers.firstOrNull;
    final values = rows.map((r) => r.values[metric?.id]).whereType<num>().toList();
    final sum = values.fold<num>(0, (a, b) => a + b);
    final total = _aggregate == 'sum'
        ? sum.toString()
        : (values.isEmpty ? '—' : (sum / values.length).toStringAsFixed(2));
    final plugin = frame.data.columns.firstOrNull;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: context.handset ? 10 : 16,
        vertical: context.handset ? 6 : 13,
      ),
      decoration: context.surface(fill: t.subtle, radius: 11),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        runSpacing: 6,
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 5,
            children: [
              label('共 ${rows.length} 条', color: t.ink2, medium: true),
              if (metric != null) ...[
                HoverTile(
                  key: const ValueKey('metric'),
                  onTap: () async {
                    final key = await chooseValue(context, '统计字段', {
                      for (final f in numbers) f.id: f.label,
                    }, selected: metric.id);
                    if (mounted && key != null) setState(() => _metric = key);
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Flexible(child: label(metric.label, color: t.ink2)),
                      const PrismIcon(PrismIcons.chevronDown, size: 12),
                    ],
                  ),
                ),
                ScrollingStrip(
                  Segments(
                    items: const ['平均', '合计', '计数'],
                    index: const ['avg', 'sum', 'count'].indexOf(_aggregate),
                    onSelect: (i) => setState(() => _aggregate = const ['avg', 'sum', 'count'][i]),
                    fontSize: PrismSize.caption,
                  ),
                ),
                label(
                  _aggregate == 'count'
                      ? '${values.length} 条'
                      : '$total${metric.unit == null ? '' : ' ${metric.unit}'}',
                  strong: true,
                ),
              ],
            ],
          ),
          if (plugin != null)
            PrismButton(
              label: '查看插件源码',
              style: PrismButtonStyle.secondary,
              onPressed: () => _pluginInfo(source: true),
            ),
        ],
      ),
    );
  }

  Widget _cards(List<ViewRow> rows) => ListView.separated(
    primary: false,
    itemCount: rows.length,
    separatorBuilder: (_, _) => const SizedBox(height: 10),
    itemBuilder: (c, i) {
      final row = rows[i];
      return HoverTile(
        onTap: () => frame.open(context, row),
        fill: c.prism.elevated,
        stroke: c.prism.line,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text(row.title, style: PrismTypography.cardTitle),
            for (final f in frame.fields)
              if (row.values[f.id] != null && row.display(f) != row.title)
                label('${f.label}  ·  ${row.display(f)}', lines: 3, color: c.prism.ink2),
            for (final (i, _) in frame.data.columns.indexed)
              Align(alignment: Alignment.centerLeft, child: _computed(row, i)),
          ],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    final mobile = context.handset;
    final plugins = frame.data.columns;
    return Padding(
      padding: viewInsets(context),
      child: LayoutBuilder(
        builder: (context, b) {
          final compact = b.maxHeight < 480 || context.scale > 1.4;
          final tools = Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              if (mobile)
                ScrollingStrip(
                  Segments(
                    items: const ['表格', '卡片'],
                    index: cards ? 1 : 0,
                    onSelect: (i) {
                      if (_x.hasClients) _x.jumpTo(0);
                      _offset.value = 0;
                      setState(() => cards = i == 1);
                    },
                  ),
                ),
              if (mobile && !cards && !compact && plugins.length == 1)
                PrismButton(
                  key: const ValueKey('show-calculation'),
                  label: '查看计算列',
                  trailing: PrismIcons.arrowRight,
                  style: PrismButtonStyle.ghost,
                  onPressed: _revealCalculation,
                ),
              if (compact && plugins.isNotEmpty || plugins.length > 1)
                PrismButton(
                  label: '计算插件',
                  style: PrismButtonStyle.secondary,
                  onPressed: _pluginInfo,
                ),
              if (compact)
                PrismButton(
                  label: '统计',
                  style: PrismButtonStyle.ghost,
                  onPressed: () => sheetDialog<void>(context, _summary(rows)),
                ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: mobile ? 10 : 18,
            children: [
              if (mobile || compact || plugins.length > 1) tools,
              if (plugins.length == 1 && !compact) _banner(plugins.first),
              Expanded(
                child: cards && mobile
                    ? _cards(rows)
                    : LayoutBuilder(builder: (c, box) => _grid(rows, box)),
              ),
              if (!compact) _summary(rows),
            ],
          );
        },
      ),
    );
  }
}

/// Keep the editing session in the cell. Tapping away or pressing Escape
/// always discards the draft. Only Enter and the check mark can submit.
class _InlineValue extends ConsumerStatefulWidget {
  const _InlineValue({
    super.key,
    required this.field,
    required this.row,
    required this.data,
    required this.close,
  });
  final FieldSpec field;
  final ViewRow row;
  final CollectionData data;
  final VoidCallback close;
  @override
  ConsumerState<_InlineValue> createState() => _InlineValueState();
}

class _InlineValueState extends ConsumerState<_InlineValue> {
  late final original = widget.row.values[widget.field.id];
  late final controller = TextEditingController(text: original?.toString() ?? '');
  final focus = FocusNode();
  bool busy = false;
  @override
  void initState() {
    super.initState();
    controller.selection = TextSelection(baseOffset: 0, extentOffset: controller.text.length);
  }

  @override
  void dispose() {
    controller.dispose();
    focus.dispose();
    super.dispose();
  }

  bool get composing =>
      controller.value.isComposingRangeValid && !controller.value.composing.isCollapsed;

  Future<void> _save() async {
    if (busy || composing) return;
    final field = widget.field;
    final text = controller.text.trim();
    final value = text.isEmpty
        ? null
        : field.kind == FieldKind.number
        ? num.tryParse(text) ?? text
        : text;
    if (!field.accepts(value)) {
      notice(context, switch (field.kind) {
        FieldKind.number => '请填写有效数字。',
        FieldKind.date => '请填写有效日期，例如 2026-12-28。',
        _ => '请填写「${field.label}」。',
      });
      focusEditor(focus);
      return;
    }
    if (value == original) return widget.close();
    setState(() => busy = true);
    try {
      await ref.read(commandProvider).save(widget.data, widget.row, {field.id: value});
      if (mounted) widget.close();
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      notice(context, failureText(e));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !busy) focusEditor(focus);
      });
    }
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    onTapOutside: (_) {
      if (!busy) widget.close();
    },
    child: Focus(
      canRequestFocus: false,
      onKeyEvent: (node, e) {
        if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape || composing) {
          return KeyEventResult.ignored;
        }
        if (!busy) widget.close();
        return KeyEventResult.handled;
      },
      child: Field(
        key: ValueKey('input-${widget.field.id}-0'),
        controller: controller,
        focus: focus,
        autofocus: true,
        active: !busy,
        embedded: true,
        style: PrismTypography.ui(PrismSize.secondary.sp, color: context.prism.ink1),
        action: TextInputAction.done,
        onSubmitted: (_) => unawaited(_save()),
        end: PrismIconButton(
          key: const ValueKey('entry-save'),
          icon: PrismIcons.check,
          label: '保存修改',
          onPressed: busy ? null : _save,
        ),
      ),
    ),
  );
}
