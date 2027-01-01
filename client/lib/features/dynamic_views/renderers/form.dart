import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';
import 'package:prism_client/features/dynamic_views/renderers/calendar.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

Future<void> showEntryEditor(
  BuildContext context,
  CollectionData data, {
  ViewRow? row,
  Json initial = const {},
  FieldSpec? only,
}) => sheetDialog<void>(
  context,
  EntryEditor(data, row: row, initial: initial, only: only),
  width: only == null ? 570 : 410,
);

class FormView extends StatefulWidget {
  const FormView(this.frame, {super.key});
  final ViewFrame frame;
  @override
  State<FormView> createState() => _FormViewState();
}

class _FormViewState extends State<FormView> {
  String? selected;
  int fresh = 0;
  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    final row = frame.rows.where((o) => o.id == selected).firstOrNull;
    final data = frame.data;
    if (!data.editable) return const NoticeView('这个表单目前仅供查看。');
    return SingleChildScrollView(
      primary: false,
      padding: viewInsets(context),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 614),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              ViewTools(title: data.schema?.title ?? data.item.title, [
                if (frame.rows.any((o) => !o.readOnly))
                  Builder(
                    builder: (button) => PrismButton(
                      label: row == null ? '编辑已有记录' : '改填新记录',
                      style: PrismButtonStyle.secondary,
                      key: const ValueKey('form-choose'),
                      onPressed: () async {
                        if (row != null) {
                          setState(() => selected = null);
                          return;
                        }
                        final id = await chooseValue(button, '编辑已有记录', {
                          for (final r in frame.rows)
                            if (!r.readOnly) r.id: r.title,
                        });
                        if (mounted && id != null) setState(() => selected = id);
                      },
                    ),
                  ),
              ]),
              Container(
                decoration: context.surface(fill: context.prism.pane, radius: 12),
                padding: EdgeInsets.all(context.handset ? 14 : 22),
                child: EntryEditor(
                  data,
                  row: row,
                  key: ValueKey((row?.id, fresh)),
                  submitted: () {
                    setState(() {
                      selected = null;
                      fresh++;
                    });
                    notice(context, '记录已保存');
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EntryEditor extends ConsumerStatefulWidget {
  const EntryEditor(
    this.data, {
    super.key,
    this.row,
    this.only,
    this.initial = const {},
    this.submitted,
  });
  final CollectionData data;
  final ViewRow? row;
  final FieldSpec? only;
  final Json initial;
  final VoidCallback? submitted;
  @override
  ConsumerState<EntryEditor> createState() => _EntryEditorState();
}

class _Slot {
  _Slot(this.raw) : text = TextEditingController(text: raw is String || raw is num ? '$raw' : '');
  Object? raw;
  String? caption;
  final TextEditingController text;
  void dispose() => text.dispose();
}

class _EntryEditorState extends ConsumerState<EntryEditor> {
  late final CollectionData before = widget.data;
  late final ViewRow? row = widget.row;
  late final _title = TextEditingController(text: row?.title);
  final _slots = <String, List<_Slot>>{};
  final _changed = <String>{};
  String? error;
  bool busy = false;
  bool _addTitle = false;
  List<FieldSpec> get fields => widget.only == null ? before.fields : [widget.only!];

  @override
  void initState() {
    super.initState();
    for (final f in fields) {
      final raw = widget.initial[f.id] ?? row?.values[f.id];
      _slots[f.id] = f.multiple
          ? [
              if (raw is List<Object?>)
                for (final v in raw) _Slot(v)
              else if (raw != null)
                _Slot(raw),
            ]
          : [_Slot(raw)];
    }
  }

  @override
  void dispose() {
    _title.dispose();
    for (final slot in _slots.values.expand((a) => a)) {
      slot.dispose();
    }
    super.dispose();
  }

  void _set(FieldSpec f, _Slot slot, Object? value, {String? caption}) {
    setState(() {
      slot.raw = value;
      slot.caption = caption;
      _changed.add(f.id);
      error = null;
    });
  }

  Object? _read(FieldSpec f, _Slot slot) {
    final text = slot.text.text.trim();
    return switch (f.kind) {
      FieldKind.text || FieldKind.date => text.isEmpty ? null : text,
      FieldKind.number => text.isEmpty ? null : num.tryParse(text) ?? text,
      _ => slot.raw,
    };
  }

  Future<void> _save() async {
    if (busy ||
        [
          _title,
          ..._slots.values.expand((a) => a.map((s) => s.text)),
        ].any((c) => c.value.isComposingRangeValid && !c.value.composing.isCollapsed)) {
      return;
    }
    final values = <String, Object?>{};
    for (final f in fields) {
      if (f.readOnly || row != null && (!row!.writable(f) || !_changed.contains(f.id))) continue;
      final items = _slots[f.id]!.map((s) => _read(f, s)).nonNulls.toList();
      final raw = f.multiple ? items : items.firstOrNull;
      if (f.kind == FieldKind.media ? f.required && items.isEmpty : !f.accepts(raw)) {
        setState(
          () => error = switch (f.kind) {
            FieldKind.date => '请为「${f.label}」填写有效日期，例如 2026-12-28。',
            FieldKind.number => '请为「${f.label}」填写有效数字。',
            _ => '请填写「${f.label}」。',
          },
        );
        return;
      }
      if (row != null || raw != null) values[f.id] = raw;
    }
    final title = widget.only == null && _title.text.trim() != (row?.title ?? '')
        ? _title.text.trim()
        : null;
    if (title == null && values.isEmpty && row != null) {
      if (widget.submitted == null) Navigator.pop(context);
      return;
    }
    if (row == null &&
        title == null &&
        values.values.every((v) => v == null || v is List<Object?> && v.isEmpty)) {
      setState(() => error = '先写一点内容。');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref.read(commandProvider).save(before, row, values, title: title);
      if (!mounted) return;
      if (widget.submitted == null) {
        Navigator.pop(context);
      } else {
        widget.submitted!();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = failureText(e);
        });
      }
    }
  }

  Future<void> _calendar(FieldSpec f, _Slot slot) async {
    final now = ref.read(clockProvider).now;
    final current = fieldDate(slot.text.text) ?? now;
    final d = await sheetDialog<DateTime>(context, ChooseDate(current));
    if (!mounted || d == null) return;
    slot.text.text = isoDate(d);
    _set(f, slot, slot.text.text);
  }

  Widget _input(FieldSpec f, _Slot slot, int i) {
    final key = ValueKey('input-${f.id}-$i');
    final t = context.prism;
    final raw = slot.raw;
    void change(String s) {
      _changed.add(f.id);
      if (error != null) setState(() => error = null);
    }

    final short = widget.only != null;
    switch (f.kind) {
      case FieldKind.text:
      case FieldKind.number:
      case FieldKind.date:
        final numeric = f.kind == FieldKind.number;
        final date = f.kind == FieldKind.date;
        return Field(
          key: key,
          controller: slot.text,
          hint: date
              ? '年-月-日'
              : numeric
              ? '数字'
              : '填写${f.label}',
          autofocus: short,
          type: numeric
              ? const TextInputType.numberWithOptions(signed: true, decimal: true)
              : date
              ? TextInputType.datetime
              : null,
          lines: f.kind == FieldKind.text && !short ? 4 : 1,
          onChanged: change,
          onSubmitted: short ? (_) => unawaited(_save()) : null,
          end: date
              ? PrismIconButton(
                  icon: PrismIcons.calendar,
                  label: '选择日期',
                  onPressed: () => _calendar(f, slot),
                )
              : f.unit == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: label(f.unit!, color: t.ink2),
                ),
        );
      case FieldKind.boolean:
        return Wrap(
          key: key,
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final v in [true, false])
              PrismFilterChip(
                label: v ? '是' : '否',
                selected: v == raw,
                onSelected: (_) => _set(f, slot, v == raw ? null : v),
              ),
          ],
        );
      case FieldKind.enumValue:
        if (!context.handset &&
            !f.multiple &&
            f.options.length <= 4 &&
            f.options.every((option) => option.runes.length <= 6)) {
          return Segments(
            key: key,
            items: f.options,
            expand: true,
            index: f.options.indexWhere((option) => option == raw),
            onSelect: (index) {
              final option = f.options[index];
              _set(f, slot, !f.required && option == raw ? null : option);
            },
          );
        }
        return ChoiceButton(
          raw is String
              ? raw
              : context.handset
              ? '选择${f.label}'
              : '请选择',
          key: key,
          onTap: (button) async {
            final result = await chooseValue(button, f.label, {
              if (!f.required) '': '暂不填写',
              for (final option in f.options) option: option,
            }, selected: raw as String?);
            if (mounted && result != null) _set(f, slot, result.isEmpty ? null : result);
          },
        );
      case FieldKind.ref:
      case FieldKind.media:
        final media = f.kind == FieldKind.media;
        final text =
            slot.caption ??
            (media
                ? (raw == null
                      ? '选择照片或文件'
                      : raw is RetainedMedia
                      ? '保留原附件 ${raw.slot + 1}'
                      : '保留原附件')
                : row?.links[raw] ?? '选择引用');
        return Row(
          spacing: 6,
          children: [
            Expanded(
              child: ChoiceButton(
                text,
                key: key,
                onTap: (_) async {
                  if (media) {
                    final files = await attempt(context, () => ref.read(filesProvider).pick());
                    if (mounted && files != null && files.isNotEmpty) {
                      _set(f, slot, files.first, caption: files.first.name);
                      if (f.multiple) {
                        final slots = _slots[f.id]!;
                        final extra = files.skip(1).take(100 - slots.length);
                        final truncated = extra.length + 1 < files.length;
                        setState(
                          () => slots.addAll(extra.map((file) => _Slot(file)..caption = file.name)),
                        );
                        if (truncated) notice(context, '最多可以添加 100 个附件。');
                      } else if (files.length > 1) {
                        notice(context, '已选择第一个附件。');
                      }
                    }
                  } else {
                    final item = await pickReference(context, type: f.target, exclude: row?.id);
                    if (mounted && item != null) _set(f, slot, item.ref.id, caption: item.title);
                  }
                },
              ),
            ),
            if (raw != null && !f.multiple)
              PrismIconButton(
                icon: PrismIcons.close,
                label: '移除${f.label}',
                onPressed: () => _set(f, slot, null),
              ),
          ],
        );
    }
  }

  Widget _field(FieldSpec f) {
    final slots = _slots[f.id]!;
    final editable = !f.readOnly && (row?.writable(f) ?? true);
    final name = f.required ? '${f.label}（必填）' : f.label;
    if (editable &&
        f.kind == FieldKind.enumValue &&
        f.multiple &&
        f.options.length <= 8 &&
        f.options.every((option) => option.runes.length <= 12) &&
        slots.every((s) => f.options.contains(s.raw)) &&
        slots.map((s) => s.raw).toSet().length == slots.length) {
      return LabeledField(
        name,
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final option in f.options)
              PrismFilterChip(
                label: option,
                selected: slots.any((s) => s.raw == option),
                onSelected: (_) => setState(() {
                  final index = slots.indexWhere((s) => s.raw == option);
                  if (index < 0) {
                    slots.add(_Slot(option));
                  } else {
                    slots.removeAt(index).dispose();
                  }
                  _changed.add(f.id);
                  error = null;
                }),
              ),
          ],
        ),
      );
    }
    return LabeledField(
      name,
      !editable
          ? label(row?.display(f) ?? '只读', color: context.prism.ink2, lines: 2)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                for (final (i, s) in slots.indexed)
                  if (!f.multiple)
                    _input(f, s, i)
                  else
                    Row(
                      key: ObjectKey(s),
                      spacing: 6,
                      children: [
                        Expanded(child: _input(f, s, i)),
                        PrismIconButton(
                          icon: PrismIcons.minus,
                          label: '移除这一项',
                          onPressed: () => setState(() {
                            slots.removeAt(i).dispose();
                            _changed.add(f.id);
                          }),
                        ),
                      ],
                    ),
                if (f.multiple && slots.length < 100)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: PrismButton(
                      label: '再添一项',
                      leading: PrismIcons.plus,
                      style: PrismButtonStyle.ghost,
                      onPressed: () => setState(() => slots.add(_Slot(null))),
                    ),
                  ),
              ],
            ),
    );
  }

  Iterable<Widget> _inputs() sync* {
    var flags = <FieldSpec>[];
    for (final field in fields) {
      if (row?.hidden.contains(field.id) == true) continue;
      if (!context.handset &&
          widget.only == null &&
          field.kind == FieldKind.boolean &&
          !field.multiple &&
          !field.readOnly &&
          (row?.writable(field) ?? true)) {
        flags.add(field);
        continue;
      }
      if (flags.isNotEmpty) {
        yield _flags(flags);
        flags = [];
      }
      yield _field(field);
    }
    if (flags.isNotEmpty) yield _flags(flags);
  }

  Widget _flags(List<FieldSpec> group) {
    if (group.length == 1) return _field(group.single);
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 8.0;
        final columns = ((box.maxWidth + gap) / (165 * context.scale)).floor().clamp(1, 3);
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final f in group) SizedBox(width: width, child: _flag(f, _slots[f.id]!.single)),
          ],
        );
      },
    );
  }

  Widget _flag(FieldSpec field, _Slot slot) {
    final t = context.prism;
    final name = field.required ? '${field.label}（必填）' : field.label;
    Widget choice(bool yes) {
      final selected = slot.raw == yes;
      return HoverTile(
        hint: '${field.label}：${yes ? '是' : '否'}',
        active: selected,
        fill: selected ? t.accentSoft : null,
        onTap: () => _set(field, slot, selected ? null : yes),
        padding: const EdgeInsets.all(7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            if (yes) Expanded(child: label(name, lines: null, medium: selected)),
            PrismIcon(
              yes ? PrismIcons.check : PrismIcons.close,
              size: 15,
              color: selected ? t.accentInk : t.ink3,
            ),
          ],
        ),
      );
    }

    return Container(
      key: ValueKey('input-${field.id}-0'),
      padding: const EdgeInsets.all(3),
      decoration: context.surface(fill: t.pane, stroke: t.line),
      child: Row(
        children: [
          Expanded(child: choice(true)),
          choice(false),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(collectionProvider(before.key));
    final now = state.valueOrNull;
    if (state.isLoading && now == null) return const InlineNotice('正在核对字段…');
    final latest = now?.rows.where((o) => o.id == row?.id).firstOrNull;
    if (now == null ||
        !now.editable ||
        now.policyVersion != before.policyVersion ||
        now.item.version != before.item.version ||
        now.schema?.version != before.schema?.version ||
        now.view.version != before.view.version ||
        now.fields.map((f) => f.id).join('/') != before.fields.map((f) => f.id).join('/') ||
        latest?.version != row?.version ||
        !setEquals(latest?.locked, row?.locked) ||
        !setEquals(latest?.hidden, row?.hidden) ||
        latest?.readOnly == true) {
      return const InlineNotice('内容或权限已更新，请重新打开。');
    }
    final text = widget.only != null
        ? '修改${widget.only!.label}'
        : row == null
        ? '添加记录'
        : '编辑记录';
    final optionalTitle = !context.handset && row == null && widget.only == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        if (widget.submitted == null)
          DialogHeading(text)
        else
          Text(text, style: PrismTypography.section),
        if (widget.only == null && !optionalTitle)
          LabeledField(
            '记录标题',
            Field(key: const ValueKey('entry-title'), controller: _title, hint: '留空时使用第一项文字'),
          ),
        ..._inputs(),
        if (optionalTitle)
          if (_addTitle || _title.text.isNotEmpty)
            Field(
              key: const ValueKey('entry-title'),
              controller: _title,
              hint: '记录标题',
              autofocus: true,
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: PrismButton(
                label: '添加标题',
                leading: PrismIcons.plus,
                style: PrismButtonStyle.ghost,
                onPressed: () => setState(() => _addTitle = true),
              ),
            ),
        if (error != null) label(error!, color: context.prism.sigNeed, lines: null),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 6,
          children: [
            if (widget.submitted == null)
              PrismButton(
                label: '取消',
                style: PrismButtonStyle.ghost,
                onPressed: busy ? null : () => Navigator.pop(context),
              ),
            PrismButton(
              key: const ValueKey('entry-save'),
              label: busy
                  ? '保存中…'
                  : row == null
                  ? '保存记录'
                  : '保存修改',
              onPressed: busy ? null : _save,
            ),
          ],
        ),
      ],
    );
  }
}
