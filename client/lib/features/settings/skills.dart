import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/skill_import.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/collections/controls.dart';
import 'package:prism_client/features/settings/sections.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

final _skills =
    StateNotifierProvider.autoDispose<
      ProjectionReader<List<SkillInfo>>,
      AsyncValue<List<SkillInfo>>
    >(
      (ref) =>
          ProjectionReader(ref.watch(libraryProvider), () => const ListSkills(), projectionTypes),
    );

final _builtins = FutureProvider.autoDispose<List<SkillInfo>>(
  (ref) => ref.watch(libraryProvider).request(const ListBuiltinSkills()),
);

extension on SkillInfo {
  SourceRef get ref => SourceRef(id, v: version);
  bool get editable => writable && status != 'archived';
  SkillDraft get draft => (title: title, whenToUse: whenToUse, text: text);
}

class SkillsPage extends ConsumerStatefulWidget {
  const SkillsPage({super.key});

  @override
  ConsumerState<SkillsPage> createState() => _SkillsPageState();
}

class _SkillsPageState extends ConsumerState<SkillsPage> {
  bool _showBuiltins = false, _showArchived = false;
  final _saving = <String>{};

  Future<void> _change(SkillInfo item, DataRequest<SourceRef> command) async {
    if (_saving.contains(item.id)) return;
    setState(() => _saving.add(item.id));
    try {
      await ref.read(libraryProvider).request(command);
      if (mounted) await ref.read(_skills.notifier).refresh();
    } catch (e) {
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _saving.remove(item.id));
    }
  }

  Future<void> _edit(
    String title, {
    SkillDraft? draft,
    SourceRef? current,
    bool imported = false,
  }) async {
    final saved = await showPrismModalSheet<bool>(
      context,
      _SkillEditor(title, draft: draft, current: current, imported: imported),
      desktopWidth: 554,
    );
    if (mounted && saved == true && current == null) notice(context, '已保存，打开开关后启用。');
  }

  Future<void> _import() async {
    final draft = await showPrismModalSheet<SkillDraft>(context, const _SkillImport());
    if (mounted && draft != null) await _edit('预览导入', draft: draft, imported: true);
  }

  Future<void> _open(SkillInfo item, {bool builtin = false}) async {
    final action = await showPrismModalSheet<_Action>(
      context,
      _SkillDetails(item, builtin: builtin),
      desktopWidth: 554,
    );
    if (!mounted) return;
    switch (action) {
      case _Action.edit:
        await _edit('编辑技能', draft: item.draft, current: item.ref);
      case _Action.copy:
        await _edit(
          '复制技能',
          draft: (title: '我的${item.title}', whenToUse: item.whenToUse, text: item.text),
        );
      case _Action.archive:
        await _change(item, ArchiveSkill(item.ref, archived: true));
      case _Action.history:
        final target = await showPrismModalSheet<int>(
          context,
          _SkillHistory(item),
          desktopWidth: 554,
        );
        if (mounted && target != null) {
          await _change(item, ChangeExtension.rollback(item.ref, target));
        }
      case null:
        return;
    }
  }

  Widget _row(SkillInfo item, {bool builtin = false}) {
    final t = context.prism;
    final busy = _saving.contains(item.id);
    return Row(
      spacing: 8,
      children: [
        Expanded(
          child: HoverTile(
            key: ValueKey('skill-${item.id}'),
            touch: true,
            onTap: busy ? null : () => _open(item, builtin: builtin),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 3,
              children: [
                label(item.title, size: PrismSize.secondary, medium: true, lines: 2),
                if (item.whenToUse.isNotEmpty)
                  label(item.whenToUse, size: PrismSize.caption, color: t.ink2, lines: 2),
              ],
            ),
          ),
        ),
        if (builtin)
          PrismIcon(PrismIcons.lock, color: t.ink3, semanticLabel: '只读')
        else if (item.status == 'archived')
          PrismButton(
            label: '恢复',
            style: PrismButtonStyle.secondary,
            onPressed: busy || !item.writable
                ? null
                : () => _change(item, ArchiveSkill(item.ref, archived: false)),
          )
        else
          PrismSwitch(
            key: ValueKey('skill-toggle-${item.id}'),
            label: '启用${item.title}',
            value: item.status == 'active',
            onChanged: busy || !item.editable || item.blocked
                ? null
                : (v) => _change(item, ChangeExtension.toggle(item.ref, v)),
          ),
      ],
    );
  }

  Widget _fold(String title, bool expanded, VoidCallback toggle) => Semantics(
    expanded: expanded,
    child: HoverTile(
      onTap: toggle,
      touch: true,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        spacing: 6,
        children: [
          PrismIcon(expanded ? PrismIcons.chevronDown : PrismIcons.chevronRight),
          Expanded(child: label(title, color: context.prism.ink2, lines: null)),
        ],
      ),
    ),
  );

  Widget _official() {
    final state = ref.watch(_builtins);
    if (state.hasError) {
      final paired = ref.watch(statusProvider).valueOrNull?.paired;
      return Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          label(
            paired == false ? '配对个人服务器后可查看内置技能。' : '暂时无法读取内置技能。',
            lines: null,
            color: context.prism.ink2,
          ),
          PrismButton(
            label: '重试',
            style: PrismButtonStyle.ghost,
            onPressed: () => ref.invalidate(_builtins),
          ),
        ],
      );
    }
    final items = state.valueOrNull ?? [];
    if (items.isEmpty) {
      return label(state.isLoading ? '正在读取…' : '暂无内置技能', color: context.prism.ink2);
    }
    return Column(children: [for (final item in items) _row(item, builtin: true)]);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(_skills);
    final items = state.valueOrNull ?? [];
    final personal = items.where((s) => s.status != 'archived').toList();
    final archived = items.where((s) => s.status == 'archived').toList();
    final t = context.prism;
    final divider = Divider(height: 1, thickness: context.hairline, color: t.line);
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 808),
        child: SettingsBox(
          '我的技能',
          action: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              PrismIconButton(icon: PrismIcons.plus, label: '新建技能', onPressed: () => _edit('新建技能')),
              PrismButton(label: '导入', leading: PrismIcons.arrowUp, onPressed: _import),
            ],
          ),
          children: [
            if (state.hasError)
              PrismButton(
                label: '重新读取个人技能',
                onPressed: ref.read(_skills.notifier).refresh,
                style: PrismButtonStyle.ghost,
              )
            else if (personal.isEmpty)
              label(state.isLoading ? '正在读取…' : '还没有个人技能。', color: t.ink2, lines: null)
            else
              Column(
                children: [
                  for (final (i, item) in personal.indexed) ...[if (i > 0) divider, _row(item)],
                ],
              ),
            divider,
            _fold('内置技能', _showBuiltins, () => setState(() => _showBuiltins = !_showBuiltins)),
            if (_showBuiltins) _official(),
            if (archived.isNotEmpty) ...[
              _fold('已归档', _showArchived, () => setState(() => _showArchived = !_showArchived)),
              if (_showArchived)
                for (final item in archived) _row(item),
            ],
          ],
        ),
      ),
    );
  }
}

enum _Action { edit, copy, archive, history }

class _SkillDetails extends StatelessWidget {
  const _SkillDetails(this.item, {required this.builtin});
  final SkillInfo item;
  final bool builtin;
  @override
  Widget build(BuildContext context) {
    final archived = item.status == 'archived';
    final desc = builtin
        ? '内置技能随服务器更新。'
        : item.blocked
        ? '有其他扩展在使用此技能。'
        : item.status == 'draft'
        ? '这是草稿。打开开关后启用。'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 16,
      children: [
        DialogHeading(item.title),
        _SkillText(item),
        if (desc != null)
          label(desc, color: context.prism.ink2, size: PrismSize.caption, lines: null),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 6,
          children: [
            if (builtin)
              PrismButton(
                label: '复制到我的技能',
                leading: PrismIcons.copy,
                onPressed: () => Navigator.pop(context, _Action.copy),
              )
            else if (!archived) ...[
              if (item.editable && !item.blocked)
                PrismButton(
                  label: '归档',
                  style: PrismButtonStyle.ghost,
                  onPressed: () => Navigator.pop(context, _Action.archive),
                ),
              if (item.version > 1)
                PrismButton(
                  label: '历史版本',
                  style: PrismButtonStyle.ghost,
                  onPressed: () => Navigator.pop(context, _Action.history),
                ),
              if (item.editable)
                PrismButton(label: '编辑', onPressed: () => Navigator.pop(context, _Action.edit)),
            ],
          ],
        ),
      ],
    );
  }
}

class _SkillText extends StatelessWidget {
  const _SkillText(this.item);
  final SkillInfo item;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: 12,
    children: [
      if (item.whenToUse.isNotEmpty) label(item.whenToUse, color: context.prism.ink2, lines: null),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: context.surface(fill: context.prism.subtle),
        child: SelectableText(item.text, style: PrismTypography.ui(PrismSize.body.sp, height: 1.6)),
      ),
    ],
  );
}

class _SkillHistory extends ConsumerStatefulWidget {
  const _SkillHistory(this.item);
  final SkillInfo item;

  @override
  ConsumerState<_SkillHistory> createState() => _SkillHistoryState();
}

class _SkillHistoryState extends ConsumerState<_SkillHistory> {
  late final _history = ref.read(libraryProvider).request(ExtensionHistory(widget.item.ref));
  SkillInfo? _prior;
  bool _busy = false;
  String? _error;

  Future<void> _preview(int version) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final prior = await ref
          .read(libraryProvider)
          .request(SkillRevision(widget.item.ref, version));
      if (mounted) setState(() => _prior = prior);
    } catch (e) {
      if (mounted) setState(() => _error = failureText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prior = _prior;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        DialogHeading(prior == null ? '历史版本' : '第 ${prior.version} 版'),
        if (prior != null) ...[
          label(prior.title, strong: true, lines: null),
          _SkillText(prior),
          if (widget.item.restorable && prior.restorable)
            label(
              prior.status == 'active' ? '恢复后将启用此技能。' : '恢复后此技能将关闭。',
              lines: null,
              color: context.prism.ink2,
            ),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.end,
            children: [
              PrismButton(
                label: '返回',
                style: PrismButtonStyle.ghost,
                onPressed: () => setState(() => _prior = null),
              ),
              if (widget.item.restorable && prior.restorable)
                PrismButton(label: '恢复此版', onPressed: () => Navigator.pop(context, prior.version)),
            ],
          ),
        ] else
          FutureBuilder(
            future: _history,
            builder: (context, snapshot) {
              if (snapshot.hasError) return label('暂时无法读取历史版本，请连接个人服务器后再试。', lines: null);
              final versions = snapshot.data;
              if (versions == null || _busy) return label('正在读取…');
              if (versions.isEmpty) return label('暂无历史版本。');
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final version in versions)
                    HoverTile(
                      touch: true,
                      onTap: () => _preview(version.v),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        spacing: 6,
                        children: [
                          Expanded(child: label('第 ${version.v} 版', lines: null)),
                          if (wall(version.updated) case final date?)
                            label(
                              shortDate(date),
                              size: PrismSize.caption,
                              color: context.prism.ink2,
                            ),
                          const PrismIcon(PrismIcons.chevronRight),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        if (_error != null) label(_error!, color: context.prism.sigNeed, lines: null),
      ],
    );
  }
}

class _SkillEditor extends ConsumerStatefulWidget {
  const _SkillEditor(this.heading, {this.draft, this.current, required this.imported});
  final bool imported;
  final String heading;
  final SkillDraft? draft;
  final SourceRef? current;

  @override
  ConsumerState<_SkillEditor> createState() => _SkillEditorState();
}

class _SkillEditorState extends ConsumerState<_SkillEditor> {
  late final _title = TextEditingController(text: widget.draft?.title);
  late final _when = TextEditingController(text: widget.draft?.whenToUse);
  late final _text = TextEditingController(text: widget.draft?.text);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _when.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final title = _title.text.trim(), when = _when.text.trim(), text = _text.text.trim();
    if (title.isEmpty || when.isEmpty || text.isEmpty) {
      setState(() => _error = '请填好名称、使用场景和做法。');
      return;
    }
    final existing = ref.read(_skills).valueOrNull ?? [];
    if (existing.any(
      (s) => s.id != widget.current?.id && s.title.trim().toLowerCase() == title.toLowerCase(),
    )) {
      setState(() => _error = '已有同名技能，请换个名称。');
      return;
    }
    for (final (value, name, limit) in [
      (title, '名称', 120),
      (when, '使用场景', 500),
      (text, '具体做法', 12000),
    ]) {
      if (value.length > limit) {
        setState(() => _error = '请将$name缩短至 $limit 字符以内。');
        return;
      }
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await ref
          .read(libraryProvider)
          .request(
            SaveSkill(
              title: title,
              whenToUse: when,
              text: text,
              current: widget.current,
              imported: widget.imported,
            ),
          );
      if (mounted && ModalRoute.isCurrentOf(context) == true) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = failureText(e);
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 14,
    children: [
      DialogHeading(widget.heading),
      LabeledField(
        '名称',
        Field(key: const ValueKey('skill-title'), controller: _title, active: !_busy),
      ),
      LabeledField(
        '何时使用',
        Field(
          key: const ValueKey('skill-when'),
          controller: _when,
          minLines: 2,
          lines: 5,
          active: !_busy,
        ),
      ),
      LabeledField(
        '具体做法',
        Field(
          key: const ValueKey('skill-text'),
          controller: _text,
          minLines: 5,
          lines: 12,
          active: !_busy,
        ),
      ),
      if (widget.current == null)
        label('保存后默认关闭。', color: context.prism.ink2, size: PrismSize.caption, lines: null),
      if (_error != null) label(_error!, color: context.prism.sigNeed, lines: null),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 6,
        children: [
          PrismButton(
            label: '取消',
            style: PrismButtonStyle.ghost,
            onPressed: () => Navigator.pop(context),
          ),
          PrismButton(label: '保存', onPressed: _busy ? null : _save),
        ],
      ),
    ],
  );
}

class _SkillImport extends ConsumerStatefulWidget {
  const _SkillImport();

  @override
  ConsumerState<_SkillImport> createState() => _SkillImportState();
}

class _SkillImportState extends ConsumerState<_SkillImport> {
  final _source = TextEditingController();
  bool _picking = false;
  String? _error;
  @override
  void dispose() {
    _source.dispose();
    super.dispose();
  }

  void _preview(String source) {
    try {
      Navigator.pop(context, parseSkillMarkdown(source));
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _pick() async {
    if (_picking) return;
    setState(() {
      _error = null;
      _picking = true;
    });
    try {
      final files = await ref.read(filesProvider).pick();
      if (!mounted || ModalRoute.isCurrentOf(context) != true || files.isEmpty) return;
      if (files.length != 1 ||
          !files.single.name.toLowerCase().endsWith('.md') ||
          files.single.bytes.length > 1024 * 1024) {
        setState(() => _error = '请选择一个 1 MB 以内的 Markdown 文件。');
        return;
      }
      _preview(utf8.decode(files.single.bytes));
    } on FormatException {
      if (mounted) setState(() => _error = '请使用 UTF-8 编码的文本文件。');
    } catch (e) {
      if (mounted) setState(() => _error = failureText(e));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 14,
    children: [
      const DialogHeading('导入技能'),
      PrismButton(
        leading: PrismIcons.file,
        label: '选择 SKILL.md',
        onPressed: _picking ? null : _pick,
        stretch: true,
        style: PrismButtonStyle.secondary,
      ),
      LabeledField('或粘贴技能内容', Field(controller: _source, hint: 'Markdown', lines: 10, minLines: 5)),
      label('仅导入文字，不运行脚本。', size: PrismSize.caption, color: context.prism.ink2, lines: null),
      if (_error != null) label(_error!, color: context.prism.sigNeed, lines: null),
      Align(
        alignment: Alignment.centerRight,
        child: PrismButton(label: '预览', onPressed: _picking ? null : () => _preview(_source.text)),
      ),
    ],
  );
}
