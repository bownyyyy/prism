import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/domain/view_definition.dart';
import 'package:prism_client/features/collections/controller.dart';
import 'package:prism_client/features/collections/controls.dart';
import 'package:prism_client/features/collections/editors.dart';
import 'package:prism_client/features/dynamic_views/renderers/form.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/ui.dart';

export 'package:prism_client/domain/view_definition.dart';
export 'package:prism_client/features/collections/controller.dart';
export 'package:prism_client/features/collections/controls.dart';
export 'package:prism_client/shell/ui.dart';

/// A renderer receives safe, typed rows, along with the collection's current
/// binding. It has no access to SQL, HTTP credentials or unfiltered entries.
class ViewFrame {
  const ViewFrame(this.data, this.rows, {required this.compare});
  final CollectionData data;
  final List<ViewRow> rows;
  final ValueChanged<ViewRow> compare;
  List<FieldSpec> get fields => data.visibleFields;
  FieldSpec? field(String? id) => data.fields.where((f) => f.id == id).firstOrNull;
  FieldSpec? first(FieldKind kind) =>
      fields.where((f) => f.kind == kind && !f.multiple).firstOrNull;
  FieldSpec? get dateField {
    final group = field(data.view.group);
    return group != null && group.kind == FieldKind.date && !group.multiple
        ? group
        : first(FieldKind.date);
  }

  String group(ViewRow row, FieldSpec? field) {
    if (field == null) return objectLabel(row.type);
    final value = row.display(field);
    return value.isEmpty ? '未分组' : value;
  }

  DateTime? date(ViewRow row, {String dimension = 'occurred'}) {
    if (dimension == 'created') return wall(row.created);
    if (dimension == 'start') return fieldDate(row.value('start'));
    final dateKey = dateField?.id;
    return fieldDate(row.value('occurred')) ??
        (dateKey == null ? null : fieldDate(row.value(dateKey))) ??
        fieldDate(row.value('date'));
  }

  String? source(ViewRow row) {
    if (row.type != 'entry') return linkedPath(row.type, row.id);
    for (final f in data.fields.where((f) => f.kind == FieldKind.ref)) {
      final value = row.values[f.id];
      final id = value is List<Object?> ? value.firstOrNull : value;
      if (id is String && row.links.containsKey(id)) {
        return linkedPath(row.targetTypes[id] ?? f.target ?? 'record', id);
      }
    }
    for (final ref in row.references) {
      if (row.links.containsKey(ref.id)) {
        return linkedPath(row.targetTypes[ref.id] ?? 'record', ref.id);
      }
    }
    return null;
  }

  Future<void> open(BuildContext context, ViewRow row) async {
    final next = await sheetDialog<String>(context, _Details(data.key, row.id), width: 520);
    if (!context.mounted || next == null) return;
    if (next == 'edit') {
      await showEntryEditor(context, data, row: row);
    } else if (next == 'compare') {
      compare(row);
    } else {
      context.go(next);
    }
  }

  Future<void> add(BuildContext context, WidgetRef ref, {DateTime? date, String? group}) async {
    if (!data.editable) return;
    if (data.schema == null) {
      await includeNote(context, ref, data);
      return;
    }
    final dateKey = dateField;
    await showEntryEditor(
      context,
      data,
      initial: {
        if (date != null && dateKey != null) dateKey.id: isoDate(date),
        if (group != null && (data.view.group ?? first(FieldKind.enumValue)?.id) != null)
          (data.view.group ?? first(FieldKind.enumValue)!.id): group,
      },
    );
  }

  Future<void> change(
    BuildContext context,
    WidgetRef ref,
    ViewRow row,
    FieldSpec f,
    Object? value, {
    VoidCallback? onSaved,
  }) async {
    if (!row.writable(f) || !data.editable || value == row.values[f.id]) return;
    final saved = await attempt(
      context,
      () => ref.read(commandProvider).save(data, row, {f.id: value}),
    );
    if (context.mounted && saved != null) onSaved?.call();
  }
}

class _Details extends ConsumerWidget {
  const _Details(this.binding, this.id);
  final ViewKey binding;
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(collectionProvider(binding)).valueOrNull;
    final row = data?.rows.where((r) => r.id == id).firstOrNull;
    if (data == null || row == null) return const InlineNotice('这条记录暂时无法查看。');
    final t = context.prism;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 13,
      mainAxisSize: MainAxisSize.min,
      children: [
        DialogHeading(row.title),
        label(provenance(row), color: t.ink2, lines: null),
        if (row.text.isNotEmpty)
          SelectableText(row.text, style: PrismTypography.ui(PrismSize.body.sp, height: 1.75)),
        if (row.photo || row.cover != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              height: 175,
              child: ViewCover(row, fallback: ColoredBox(color: t.subtle)),
            ),
          ),
        for (final f in data.fields)
          if (row.values[f.id] != null)
            LabeledField(
              f.label,
              f.kind == FieldKind.ref
                  ? Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final id in _refs(row.values[f.id]))
                          if (row.links[id] != null)
                            PrismButton(
                              label: '${row.links[id]} ›',
                              style: PrismButtonStyle.secondary,
                              onPressed: () => Navigator.pop(
                                context,
                                linkedPath(row.targetTypes[id] ?? f.target ?? 'record', id),
                              ),
                            ),
                      ],
                    )
                  : SelectableText(row.display(f), style: PrismTypography.ui(PrismSize.body.sp)),
            ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 6,
          runSpacing: 6,
          children: [
            if (row.type != 'entry' && linkedPath(row.type, row.id) != null)
              PrismButton(
                label: '打开原文',
                onPressed: () => Navigator.pop(context, linkedPath(row.type, row.id)),
              ),
            if (!data.view.fallback && (row.version > 1 || data.rows.length > 1))
              PrismButton(
                label: '对照',
                style: PrismButtonStyle.secondary,
                onPressed: () => Navigator.pop(context, 'compare'),
              ),
            if (!row.readOnly && data.editable)
              PrismButton(label: '编辑记录', onPressed: () => Navigator.pop(context, 'edit')),
          ],
        ),
      ],
    );
  }

  List<String> _refs(Object? raw) => raw is String ? [raw] : stringList(raw);
}

String provenance(ViewRow row) {
  final date = wall(row.updated);
  return [
    row.author == 'bot'
        ? 'AI 助手整理'
        : row.author == 'system'
        ? '系统记录'
        : '本人原件',
    if (date != null) shortDate(date),
    'v${row.version}',
  ].join(' · ');
}

class RecordTile extends StatelessWidget {
  const RecordTile(
    this.frame,
    this.row, {
    super.key,
    this.trailing,
    this.subtitle,
    this.onTap,
    this.active = false,
    this.compact = false,
  });
  final ViewFrame frame;
  final ViewRow row;
  final Widget? trailing;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool active, compact;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return HoverTile(
      active: active,
      touch: true,
      onTap: onTap ?? () => unawaited(frame.open(context, row)),
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: compact ? 6 : 11),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                label(row.title, medium: true, size: PrismSize.body, lines: compact ? 1 : 2),
                if (!compact)
                  label(
                    subtitle ?? provenance(row),
                    color: t.ink2,
                    lines: 2,
                    size: PrismSize.caption,
                  ),
              ],
            ),
          ),
          trailing ?? PrismIcon(PrismIcons.chevronRight, size: 14, color: t.ink3),
        ],
      ),
    );
  }
}

class ViewCover extends ConsumerWidget {
  const ViewCover(this.row, {super.key, required this.fallback, this.alignment = Alignment.center});
  final ViewRow row;
  final Widget fallback;
  final Alignment alignment;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!row.photo && row.cover == null) return fallback;
    final bytes = ref
        .watch(coverProvider((id: row.id, v: row.version, field: row.photo ? null : row.cover)))
        .valueOrNull;
    if (bytes == null || bytes.isEmpty) return fallback;
    return Image.memory(
      bytes,
      fit: BoxFit.cover,
      alignment: alignment,
      width: double.infinity,
      height: double.infinity,
      cacheWidth: 900,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

EdgeInsets viewInsets(BuildContext c) => c.handset
    ? const EdgeInsets.fromLTRB(14, 12, 14, 14)
    : const EdgeInsets.symmetric(horizontal: 24, vertical: 20);

/// Avoid an unbounded Row when a 200% text scale meets a narrow desktop.
class ViewTools extends StatelessWidget {
  const ViewTools(this.children, {super.key, this.title});
  final String? title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    spacing: 10,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (title != null) Text(title!, style: PrismTypography.section),
      ...children,
    ],
  );
}

class ScrollingStrip extends StatelessWidget {
  const ScrollingStrip(this.child, {super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      SingleChildScrollView(primary: false, scrollDirection: Axis.horizontal, child: child);
}
