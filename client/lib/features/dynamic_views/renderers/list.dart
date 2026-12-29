import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';

class RecordList extends ConsumerStatefulWidget {
  const RecordList(this.frame, {super.key});
  final ViewFrame frame;
  @override
  ConsumerState<RecordList> createState() => _RecordListState();
}

class _RecordListState extends ConsumerState<RecordList> {
  bool _compact = false;
  String? _selected;
  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    final t = context.prism;
    final items = frame.rows;
    final done = frame.first(FieldKind.boolean);
    final active = items.where((r) => r.id == _selected).firstOrNull ?? items.firstOrNull;
    return LayoutBuilder(
      builder: (context, b) {
        final split = b.maxWidth >= 745 * context.scale && active != null;
        final list = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 12, 15, 10),
              child: ViewTools(title: '${items.length} 条记录', [
                ScrollingStrip(
                  Segments(
                    key: const ValueKey('list-density'),
                    items: const ['标准', '紧凑'],
                    index: _compact ? 1 : 0,
                    onSelect: (i) => setState(() => _compact = i == 1),
                  ),
                ),
              ]),
            ),
            Expanded(
              child: ListView.separated(
                primary: false,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                itemCount: items.length,
                separatorBuilder: (_, _) => Divider(color: t.line, height: 1),
                itemBuilder: (c, i) {
                  final row = items[i];
                  return RecordTile(
                    frame,
                    row,
                    key: ValueKey('record-${row.id}'),
                    compact: _compact,
                    active: split && active.id == row.id,
                    subtitle: row.text.isEmpty ? provenance(row) : row.text,
                    onTap: () {
                      if (split && active.id != row.id) {
                        setState(() => _selected = row.id);
                      } else {
                        unawaited(frame.open(context, row));
                      }
                    },
                    trailing: done == null || row.hidden.contains(done.id)
                        ? null
                        : EntryCheck(frame, row, done),
                  );
                },
              ),
            ),
          ],
        );
        if (!split) return list;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 6, child: list),
            Expanded(
              flex: 5,
              child: Container(
                decoration: BoxDecoration(
                  border: Border(left: context.edge),
                  color: t.subtle,
                ),
                child: ListView(
                  key: ValueKey('preview-${active.id}'),
                  primary: false,
                  padding: const EdgeInsets.all(24),
                  children: [
                    label(provenance(active), color: t.ink2, size: PrismSize.caption, lines: null),
                    const SizedBox(height: 11),
                    Text(active.title, style: PrismTypography.heading),
                    const SizedBox(height: 15),
                    if (active.text.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 18),
                        child: Text(
                          active.text,
                          style: PrismTypography.ui(PrismSize.body.sp, height: 1.8),
                        ),
                      ),
                    for (final f in frame.fields)
                      if (active.values[f.id] != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: LabeledField(
                            f.label,
                            label(active.display(f), size: PrismSize.secondary, lines: 4),
                          ),
                        ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: PrismButton(
                        label: '查看详情',
                        style: PrismButtonStyle.secondary,
                        onPressed: () => frame.open(context, active),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class EntryCheck extends ConsumerWidget {
  const EntryCheck(this.frame, this.row, this.field, {super.key});
  final ViewFrame frame;
  final ViewRow row;
  final FieldSpec field;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checked = row.values[field.id] == true;
    final t = context.prism;
    return PrismPressable(
      key: ValueKey('check-${row.id}-${field.id}'),
      label: '${field.label} · ${row.title}',
      toggled: checked,
      onPressed: row.writable(field) && frame.data.editable
          ? () => unawaited(frame.change(context, ref, row, field, !checked))
          : null,
      builder: (c, state) => Padding(
        padding: const EdgeInsets.all(5),
        child: Container(
          width: 16,
          height: 16,
          decoration: c.surface(
            radius: 5,
            fill: checked ? t.primary : t.pane,
            stroke: checked ? t.primary : t.line2,
          ),
          alignment: Alignment.center,
          child: checked ? PrismIcon(PrismIcons.check, size: 13, color: t.onPrimary) : null,
        ),
      ),
    );
  }
}
