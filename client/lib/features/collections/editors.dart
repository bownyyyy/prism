import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/view_definition.dart';
import 'package:prism_client/features/collections/controller.dart';
import 'package:prism_client/features/collections/controls.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

Future<void> newCollection(BuildContext context, WidgetRef ref, {bool topic = false}) async {
  final id = await showPrismModalSheet<String>(context, _CreateBook(topic));
  if (context.mounted && id != null) {
    navigate(context, ref, topic ? topicPath(id) : collectionPath(id));
  }
}

Future<void> newView(BuildContext context, WidgetRef ref, CollectionData data) async {
  final id = await showPrismModalSheet<String>(context, _NewView(data));
  if (context.mounted && id != null) navigate(context, ref, collectionPath(data.item.id, view: id));
}

Future<void> manageFields(BuildContext context, CollectionData data) =>
    showPrismModalSheet<void>(context, _SchemaEditor(data), desktopWidth: 570);

Future<void> includeNote(BuildContext context, WidgetRef ref, CollectionData data) async {
  final member = await pickReference(context, type: 'record');
  if (!context.mounted || member == null) return;
  await attempt(context, () => ref.read(commandProvider).include(data, member.ref));
}

class _CreateBook extends ConsumerStatefulWidget {
  const _CreateBook(this.topic);
  final bool topic;
  @override
  ConsumerState<_CreateBook> createState() => _CreateBookState();
}

class _CreateBookState extends ConsumerState<_CreateBook> {
  final _name = TextEditingController();
  String _color = 'dusk', _mode = 'new';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_busy || _name.text.trim().isEmpty || !_name.value.composing.isCollapsed) return;
    final chosen = ref
        .read(catalogProvider)
        .valueOrNull
        ?.schemas
        .where((o) => 'id:${o.id}' == _mode)
        .firstOrNull;
    if (_mode.startsWith('id:') && chosen == null) return;
    setState(() => _busy = true);
    try {
      final id = await ref
          .read(commandProvider)
          .create(
            CreateCollection(
              _name.text.trim(),
              _color,
              topic: widget.topic,
              createSchema: !widget.topic && _mode == 'new',
              schema: chosen == null ? null : SourceRef(chosen.id, v: chosen.version),
            ),
          );
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '请核对名称是否重复，或换个名字。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(catalogProvider).valueOrNull;
    final noun = collectionNoun(context, topic: widget.topic);
    final modes = {
      'new': '自定义字段',
      'manual': '手动收录笔记',
      for (final s in catalog?.schemas ?? const <CatalogItem>[]) 'id:${s.id}': '沿用 · ${s.title}',
    };
    final t = context.prism;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 15,
      mainAxisSize: MainAxisSize.min,
      children: [
        DialogHeading('新建$noun'),
        Field(
          key: const ValueKey('collection-name'),
          controller: _name,
          hint: '$noun名称',
          autofocus: true,
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => unawaited(_create()),
        ),
        if (!widget.topic)
          LabeledField(
            '收录方式',
            ChoiceButton(
              modes[_mode] ?? '选择字段',
              onTap: (button) async {
                final next = await chooseValue(button, '收录方式', modes, selected: _mode);
                if (mounted && next != null) setState(() => _mode = next);
              },
            ),
          ),
        LabeledField(
          '标记颜色',
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final e in collectionColors.entries)
                HoverTile(
                  hint: e.value,
                  active: _color == e.key,
                  touch: true,
                  radius: 999,
                  onTap: () => setState(() => _color = e.key),
                  padding: const EdgeInsets.all(5),
                  stroke: _color == e.key ? t.ink1 : null,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      dot(collectionColor(t, e.key), size: 22),
                      if (_color == e.key) PrismIcon(PrismIcons.check, color: t.ink1, size: 14),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (_error != null) label(_error!, color: t.sigNeed, lines: null),
        Align(
          alignment: Alignment.centerRight,
          child: PrismButton(
            key: const ValueKey('create-book'),
            onPressed: _name.text.trim().isEmpty || _busy ? null : _create,
            label: '创建$noun',
          ),
        ),
      ],
    );
  }
}

class _NewView extends ConsumerStatefulWidget {
  const _NewView(this.data);
  final CollectionData data;
  @override
  ConsumerState<_NewView> createState() => _NewViewState();
}

class _NewViewState extends ConsumerState<_NewView> {
  static const _common = {
    ViewKind.list: PrismIcons.list,
    ViewKind.table: PrismIcons.table,
    ViewKind.gallery: PrismIcons.gallery,
  };
  final _name = TextEditingController();
  ViewKind kind = ViewKind.list;
  String? group;
  CalculationTemplate? plugin;
  final _inputs = <String, String>{};
  final selected = <String>{};
  bool busy = false, _showFields = false;
  String? error;
  String get fallback => '${widget.data.item.title} · ${kind.label}';

  void _selectKind(ViewKind next) {
    if (next == kind) return;
    setState(() {
      kind = next;
      group = next == ViewKind.board
          ? widget.data.fields
                .where((f) => f.kind == FieldKind.enumValue && !f.multiple)
                .firstOrNull
                ?.id
          : null;
      plugin = null;
      _inputs.clear();
      error = null;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (busy || !_name.value.composing.isCollapsed) return;
    setState(() => busy = true);
    try {
      final id = await ref
          .read(commandProvider)
          .addView(
            CreateView(
              widget.data.version.book,
              _name.text.trim().isEmpty ? fallback : _name.text.trim(),
              kind,
              fields: selected.toList(),
              group: group,
              schema: widget.data.version.schema,
              plugin: plugin?.ref,
              inputs: Map.of(_inputs),
            ),
          );
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = '请核对名称和分组字段。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final live = ref.watch(collectionProvider(data.key));
    final now = live.valueOrNull;
    if (live.isLoading && now == null) return const InlineNotice('正在核对字段…');
    if (now == null ||
        now.policyVersion != data.policyVersion ||
        now.schema?.version != data.schema?.version ||
        now.item.version != data.item.version ||
        now.view.version != data.view.version ||
        !now.item.writable ||
        now.view.fallback) {
      return const InlineNotice('内容或权限已更新，请重新打开。');
    }
    final fields = data.fields;
    final groups = fields
        .where(
          (f) =>
              !f.multiple &&
              f.kind != FieldKind.media &&
              (kind != ViewKind.board || f.kind == FieldKind.enumValue || f.kind == FieldKind.text),
        )
        .toList();
    final plugins = kind == ViewKind.table
        ? ref
                  .watch(calculationsProvider)
                  .valueOrNull
                  ?.where(
                    (p) => p.arguments.keys.every((key) => fields.any((f) => p.compatible(key, f))),
                  )
                  .toList() ??
              const <CalculationTemplate>[]
        : const <CalculationTemplate>[];
    final calculation = plugins
        .where((p) => p.ref.id == plugin?.ref.id && p.ref.v == plugin?.ref.v)
        .firstOrNull;
    final ready = plugin == null || calculation?.permits(_inputs, fields) == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        const DialogHeading('新建视图'),
        Field(key: const ValueKey('view-name'), controller: _name, hint: fallback),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final entry in _common.entries)
              PrismFilterChip(
                label: entry.key.label,
                icon: entry.value,
                selected: entry.key == kind,
                onSelected: (_) => _selectKind(entry.key),
              ),
            Builder(
              builder: (button) => PrismFilterChip(
                label: _common.containsKey(kind) ? '更多视图' : kind.label,
                icon: PrismIcons.chevronDown,
                selected: !_common.containsKey(kind),
                onSelected: (_) async {
                  final next = await chooseValue(button, '更多视图', {
                    for (final k in ViewKind.values)
                      if (!_common.containsKey(k)) k: k.label,
                  }, selected: kind);
                  if (mounted && next != null) _selectKind(next);
                },
              ),
            ),
          ],
        ),
        if (groups.isNotEmpty &&
            const {
              ViewKind.gallery,
              ViewKind.board,
              ViewKind.chart,
              ViewKind.map,
              ViewKind.timeline,
              ViewKind.calendar,
            }.contains(kind))
          LabeledField(
            '分组字段',
            ChoiceButton(
              groups.where((f) => f.id == group).firstOrNull?.label ?? '选择字段',
              onTap: (button) async {
                final id = await chooseValue(button, '分组字段', {
                  '': '不分组',
                  for (final f in groups) f.id: f.label,
                }, selected: group ?? '');
                if (mounted && id != null) setState(() => group = id.isEmpty ? null : id);
              },
            ),
          ),
        if (kind == ViewKind.table && (plugins.isNotEmpty || plugin != null))
          LabeledField(
            '自动计算',
            ChoiceButton(
              calculation?.title ?? '不使用插件',
              key: const ValueKey('choose-plugin'),
              onTap: (button) async {
                final id = await chooseValue(button, '选择计算插件', {
                  '': '不使用插件',
                  for (final p in plugins) p.ref.id: p.title,
                }, selected: calculation?.ref.id ?? '');
                if (mounted && id != null) {
                  setState(() {
                    final next = plugin = plugins.where((p) => p.ref.id == id).firstOrNull;
                    _inputs.clear();
                    if (next != null) {
                      for (final key in next.arguments.keys) {
                        if (fields.any((f) => f.id == key && next.compatible(key, f))) {
                          _inputs[key] = key;
                        }
                      }
                    }
                  });
                }
              },
            ),
          ),
        if (calculation != null) ...[
          label('只把选中的字段交给个人服务器计算。', color: context.prism.ink2, lines: null),
          for (final key in calculation.arguments.keys)
            LabeledField(
              '计算参数 · $key',
              ChoiceButton(
                fields.where((f) => f.id == _inputs[key]).firstOrNull?.label ?? '选择对应字段',
                key: ValueKey('bind-$key'),
                onTap: (button) async {
                  final id = await chooseValue(button, '选择对应字段', {
                    for (final f in fields)
                      if (calculation.compatible(key, f)) f.id: f.label,
                  }, selected: _inputs[key]);
                  if (mounted && id != null) setState(() => _inputs[key] = id);
                },
              ),
            ),
        ] else if (plugin != null)
          label('插件有变化，请重新选择。', color: context.prism.ink2, lines: null),
        if (fields.isNotEmpty && kind != ViewKind.form) ...[
          ChoiceButton(
            selected.isEmpty ? '显示全部字段' : '显示 ${selected.length} 个字段',
            onTap: (_) => setState(() => _showFields = !_showFields),
          ),
          if (_showFields)
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final f in fields)
                  PrismFilterChip(
                    label: f.label,
                    icon: selected.contains(f.id) ? PrismIcons.check : PrismIcons.plus,
                    selected: selected.contains(f.id),
                    onSelected: (v) => setState(() {
                      if (v) {
                        selected.add(f.id);
                      } else {
                        selected.remove(f.id);
                      }
                    }),
                  ),
              ],
            ),
        ],
        if (error != null) label(error!, color: context.prism.sigNeed, lines: null),
        if (kind == ViewKind.board && group == null || kind == ViewKind.form && fields.isEmpty)
          label(
            '请先在管理字段中添加${kind == ViewKind.board ? '选项或文本字段' : '字段'}。',
            color: context.prism.ink2,
            lines: null,
          )
        else
          Align(
            alignment: Alignment.centerRight,
            child: PrismButton(
              key: const ValueKey('save-view'),
              label: '创建视图',
              onPressed: busy || !ready ? null : _save,
            ),
          ),
      ],
    );
  }
}

class _SchemaEditor extends ConsumerStatefulWidget {
  const _SchemaEditor(this.data);
  final CollectionData data;
  @override
  ConsumerState<_SchemaEditor> createState() => _SchemaEditorState();
}

class _SchemaEditorState extends ConsumerState<_SchemaEditor> {
  late final fields = [...widget.data.fields];
  bool busy = false, dirty = false;
  String? error;
  Future<void> _edit([int? index]) async {
    final result = await showPrismModalSheet<FieldSpec>(
      context,
      _EditField(index == null ? null : fields[index], canRequire: widget.data.rows.isEmpty),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (index == null) {
        fields.add(result);
      } else {
        fields[index] = result;
      }
      dirty = true;
    });
  }

  Future<void> _save() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await ref.read(commandProvider).fields(widget.data, fields);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = failureText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final before = widget.data;
    final live = ref.watch(collectionProvider(before.key));
    if (!live.hasValue) return const InlineNotice('正在核对字段…');
    final now = live.valueOrNull;
    if (now == null ||
        now.schema?.version != before.schema?.version ||
        now.fields.map((f) => f.id).join('/') != before.fields.map((f) => f.id).join('/')) {
      return const InlineNotice('字段或权限已更新，请重新打开。');
    }
    final t = context.prism;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const DialogHeading('管理字段'),
        label(
          before.schema?.title ?? before.item.title,
          medium: true,
          size: PrismSize.secondary,
          color: t.ink2,
          lines: 2,
        ),
        for (final (i, f) in fields.indexed)
          HoverTile(
            key: ValueKey('manage-${f.id}'),
            touch: true,
            onTap: f.readOnly || !now.editable ? null : () => _edit(i),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
            fill: t.subtle,
            stroke: t.line,
            child: Row(
              spacing: 10,
              children: [
                Expanded(
                  child: label(
                    '${f.label}${f.required ? '（必填）' : ''}',
                    lines: 2,
                    medium: true,
                    size: PrismSize.secondary,
                  ),
                ),
                label(f.kind.label, color: t.ink2),
                if (!f.readOnly && now.editable) const PrismIcon(PrismIcons.edit, size: 14),
              ],
            ),
          ),
        if (now.editable)
          Align(
            alignment: Alignment.centerLeft,
            child: PrismButton(
              key: const ValueKey('add-field'),
              label: '添加字段',
              leading: PrismIcons.plus,
              style: PrismButtonStyle.secondary,
              onPressed: _edit,
            ),
          ),
        if (error != null) label(error!, color: t.sigNeed, lines: null),
        if (now.editable)
          Align(
            alignment: Alignment.centerRight,
            child: PrismButton(
              key: const ValueKey('save-fields'),
              label: '保存字段',
              onPressed: dirty && !busy ? _save : null,
            ),
          ),
      ],
    );
  }
}

class _EditField extends StatefulWidget {
  const _EditField(this.initial, {required this.canRequire});
  final FieldSpec? initial;
  final bool canRequire;
  @override
  State<_EditField> createState() => _EditFieldState();
}

class _EditFieldState extends State<_EditField> {
  late final name = TextEditingController(text: widget.initial?.label);
  late final choices = TextEditingController(text: widget.initial?.options.join('、'));
  late FieldKind kind = widget.initial?.kind ?? FieldKind.text;
  late bool required = widget.initial?.required ?? false;
  String? error;
  @override
  void dispose() {
    name.dispose();
    choices.dispose();
    super.dispose();
  }

  void _save() {
    final prev = widget.initial;
    final options = choices.text
        .split(RegExp('[、,，\\n]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    if (name.text.trim().isEmpty ||
        kind == FieldKind.enumValue &&
            (options.isEmpty || !options.containsAll(prev?.options ?? []))) {
      setState(() => error = '请填写名称，选项需保留已有的值。');
      return;
    }
    Navigator.pop(
      context,
      FieldSpec(
        prev?.id ?? PrismIds.operationId(),
        name.text.trim(),
        kind,
        multiple: prev?.multiple ?? false,
        required: required,
        unit: prev?.unit,
        target: prev?.target,
        options: kind == FieldKind.enumValue ? options.toList() : const [],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 14,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DialogHeading(widget.initial == null ? '添加字段' : '编辑字段'),
      Field(key: const ValueKey('field-label'), controller: name, hint: '字段名称', autofocus: true),
      if (widget.initial == null)
        Wrap(
          spacing: 5,
          runSpacing: 6,
          children: [
            for (final k in FieldKind.values)
              PrismFilterChip(
                label: k.label,
                selected: k == kind,
                onSelected: (_) => setState(() => kind = k),
              ),
          ],
        )
      else
        label('字段类型 · ${kind.label}', color: context.prism.ink2),
      if (kind == FieldKind.enumValue)
        Field(key: const ValueKey('field-options'), controller: choices, hint: '用顿号分隔选项', lines: 3),
      if (widget.initial == null && widget.canRequire)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            label('必填'),
            PrismSwitch(
              value: required,
              onChanged: (v) => setState(() => required = v),
              label: '必填',
            ),
          ],
        ),
      if (error != null) label(error!, color: context.prism.sigNeed, lines: null),
      Align(
        alignment: Alignment.centerRight,
        child: PrismButton(label: '确定', onPressed: _save),
      ),
    ],
  );
}
