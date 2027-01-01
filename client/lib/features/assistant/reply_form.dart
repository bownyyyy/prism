part of 'reply.dart';

/// One complete snapshot per work revision. A missing key in a saved snapshot
/// means the user cleared that answer, even if the server supplied a default.
class _FormReply {
  _FormReply(this.schema, this.draft) {
    final saved = draft.fields['answers'];
    _edited = draft.fields['edited'] == true;
    for (final field in schema.fields) {
      final initial = saved is Json ? saved[field.id] : field.defaultValue;
      final choices = field.options.map((o) => o.value).toSet();
      final input = <String>[];
      switch (field.kind) {
        case WaitFieldKind.single:
          if (initial is String) {
            if (choices.contains(initial)) {
              _choices[field.id] = initial;
            } else if (field.allowCustom) {
              input.add(initial);
            }
          }
        case WaitFieldKind.multi:
          final values = initial is List<Object?> ? initial.whereType<String>() : const <String>[];
          _choices[field.id] = values.where(choices.contains).toList();
          if (field.allowCustom) input.addAll(values.where((v) => !choices.contains(v)));
        case WaitFieldKind.toggle:
          if (initial is bool) _choices[field.id] = initial;
        case WaitFieldKind.text:
          if (initial is String) input.add(initial);
      }
      if (field.kind == WaitFieldKind.text || field.allowCustom) {
        inputs[field.id] = TextEditingController(text: input.join('、'));
      }
    }
  }

  final WaitForm schema;
  final CaptureController draft;
  final inputs = <String, TextEditingController>{};
  final _choices = <String, Object?>{};
  late bool _edited;

  bool get composing =>
      inputs.values.any((c) => c.value.isComposingRangeValid && !c.value.composing.isCollapsed);

  Object? value(WaitField field) {
    final input = inputs[field.id]?.text.trim() ?? '';
    final selected = _choices[field.id];
    if (field.kind == WaitFieldKind.multi) {
      final values = <String>{
        ...selected! as List<String>,
        ...input.split('、').map((v) => v.trim()).where((v) => v.isNotEmpty),
      };
      return values.isEmpty ? null : values.toList();
    }
    return input.isEmpty ? selected : input;
  }

  Json get answers => {for (final field in schema.fields) field.id: ?value(field)};

  String? get error => WaitForm.answerError(answers);

  bool get canSubmit =>
      error == null &&
      (draft.text.trim().isNotEmpty ||
          (schema.allowDefaultSubmit || _edited) &&
              schema.fields.every((field) => !field.required || value(field) != null) &&
              answers.isNotEmpty);

  String get replyText => schema.replyText(answers, note: draft.text);

  void select(WaitField field, String option, bool selected) {
    if (field.kind == WaitFieldKind.single) {
      inputs[field.id]?.clear();
      _choices[field.id] = selected ? option : null;
    } else {
      final values = _choices[field.id]! as List<String>;
      if (selected) {
        values.add(option);
      } else {
        values.remove(option);
      }
    }
    save();
  }

  void toggle(WaitField field, bool? selected) {
    _choices[field.id] = selected;
    save();
  }

  void type(WaitField field, String input) {
    if (field.kind == WaitFieldKind.single && input.trim().isNotEmpty) _choices.remove(field.id);
    save();
  }

  void save({String? note}) {
    if (note == null) _edited = true;
    final text = note ?? draft.text;
    final values = answers;
    draft.update({
      'text': text,
      'answers': values,
      'edited': _edited,
      'summary': schema.summary(values),
    });
  }

  void dispose() {
    for (final input in inputs.values) {
      input.dispose();
    }
  }
}

class _WaitInput extends StatefulWidget {
  const _WaitInput({super.key, required this.field, required this.form, required this.enabled});
  final WaitField field;
  final _FormReply form;
  final bool enabled;

  @override
  State<_WaitInput> createState() => _WaitInputState();
}

class _WaitInputState extends State<_WaitInput> {
  bool _expanded = false;
  late bool _custom = widget.form.inputs[widget.field.id]?.text.isNotEmpty == true;

  @override
  Widget build(BuildContext context) {
    final field = widget.field, form = widget.form, enabled = widget.enabled;
    final t = context.prism;
    final value = form.value(field);
    final name = field.required ? field.label : '${field.label}（可选）';
    final title = label(name, medium: true, lines: null, color: t.ink2);
    if (field.kind == WaitFieldKind.toggle) {
      return Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: [
          title,
          if (field.defaultValue is bool)
            PrismSwitch(
              label: field.label,
              value: value == true,
              onChanged: enabled ? (v) => form.toggle(field, v) : null,
            )
          else
            Wrap(
              spacing: 6,
              children: [
                for (final v in [true, false])
                  PrismFilterChip(
                    label: v ? '是' : '否',
                    selected: value == v,
                    onSelected: enabled ? (on) => form.toggle(field, on ? v : null) : null,
                  ),
              ],
            ),
        ],
      );
    }
    bool selected(WaitOption option) =>
        value is List<String> ? value.contains(option.value) : value == option.value;
    bool described(WaitOption option) =>
        option.description?.isNotEmpty == true && option.description != option.label;
    final preview = field.options.where(selected).toSet();
    for (final option in field.options) {
      if (preview.length >= 3) break;
      preview.add(option);
    }
    final multi = field.kind == WaitFieldKind.multi;
    final custom = field.allowCustom && field.options.isNotEmpty;
    final input = form.inputs[field.id];
    Widget choice(WaitOption option) {
      final active = selected(option);
      final chip = PrismFilterChip(
        label: option.label,
        selected: active,
        icon: switch ((multi, active)) {
          (true, true) => PrismIcons.selectAll,
          (true, false) => PrismIcons.unchecked,
          (false, true) => PrismIcons.radioSelected,
          (false, false) => PrismIcons.radio,
        },
        onSelected: enabled
            ? (on) {
                if (!multi && _custom) setState(() => _custom = false);
                form.select(field, option.value, on);
              }
            : null,
      );
      if (!described(option) || !_expanded && !active) return chip;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          chip,
          label(option.description!, size: PrismSize.caption, color: t.ink2, lines: null),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        if (field.options.isEmpty)
          title
        else ...[
          Semantics(excludeSemantics: true, label: '$name，${multi ? '可多选' : '单选'}', child: title),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              for (final option in field.options)
                if (_expanded || preview.contains(option)) choice(option),
              if (preview.length < field.options.length ||
                  field.options.any((o) => described(o) && !selected(o)))
                PrismIconButton(
                  icon: _expanded ? PrismIcons.minus : PrismIcons.more,
                  label: '${_expanded ? '收起' : '展开'}${field.label}选项',
                  onPressed: enabled ? () => setState(() => _expanded = !_expanded) : null,
                ),
              if (custom && !_custom)
                PrismIconButton(
                  icon: PrismIcons.edit,
                  label: '自定义${field.label}',
                  onPressed: enabled ? () => setState(() => _custom = true) : null,
                ),
            ],
          ),
        ],
        if (input != null && (!custom || _custom))
          Field(
            key: ValueKey('wait-input-${field.id}'),
            controller: input,
            autofocus: custom && input.text.isEmpty,
            hint: field.placeholder ?? (field.allowCustom ? '自定义' : '请输入'),
            active: enabled,
            fill: t.pane,
            onChanged: (s) => form.type(field, s),
          ),
      ],
    );
  }
}
