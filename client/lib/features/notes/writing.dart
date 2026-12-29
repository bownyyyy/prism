import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/features/notes/markdown_preview.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/features/today/schedule_editor.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

class WritingScreen extends ConsumerStatefulWidget {
  const WritingScreen({super.key, this.date});
  final String? date;
  @override
  ConsumerState<WritingScreen> createState() => _WritingScreenState();
}

class _WritingScreenState extends ConsumerState<WritingScreen> {
  final _title = TextEditingController(), _body = PrismMarkdownEditingController();
  int _mode = 0;
  final _focus = FocusNode();
  bool _ready = false;
  late final _opened = ref.read(clockProvider).now;
  late final _key = DraftKeys.writing(widget.date);
  late final _draft = ref.read(captureProvider(_key));
  DateTime get _date {
    final instant = DateTime.tryParse(_draft.fields['expressed'] as String? ?? '');
    if (instant != null) return ref.read(clockProvider).localize(instant);
    if (_key != DraftKeys.composer) {
      return ref.read(clockProvider).onDay(DateTime.parse(widget.date!));
    }
    return _opened;
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if ([
      _title.value,
      _body.value,
    ].any((v) => v.isComposingRangeValid && !v.composing.isCollapsed)) {
      return;
    }
    final quote = _draft.fields['quote'] as String?;
    final source = _draft.fields['source'] as String?;
    final origin = (quote ?? '').trim().isNotEmpty || (source ?? '').trim().isNotEmpty
        ? RecordOrigin.quote
        : RecordOrigin.personal;
    final saved = await attempt(context, () => _draft.submit(send: false, origin: origin));
    if (!mounted || saved == null) return;
    context.go(notePath(saved.id));
  }

  Future<void> _back() async {
    if (context.handset &&
        _draft.canSave &&
        !await confirmChoice(context, '离开写作？', '草稿会留在本机，下一次可以接着写。', '保留草稿并返回')) {
      return;
    }
    if (mounted) context.go('/notes');
  }

  Future<void> _chooseTime() async {
    final date = await sheetDialog<DateTime>(context, RecordDateInput(_date));
    if (mounted && date != null) {
      final instant = ref
          .read(clockProvider)
          .onDay(date, hour: date.hour, minute: date.minute)
          .toUtc()
          .toIso8601String();
      _draft.update({'expressed': instant, 'occurred': instant});
    }
  }

  Future<void> _quote() async {
    final result = await sheetDialog<(String, String)>(
      context,
      _QuoteInput(
        quote: _draft.fields['quote'] as String? ?? '',
        source: _draft.fields['source'] as String? ?? '',
      ),
    );
    if (mounted && result != null) {
      _draft.update({
        'quote': result.$1.isEmpty ? null : result.$1,
        'source': result.$2.isEmpty ? null : result.$2,
      });
    }
  }

  void _dictate() {
    unawaited(
      openVoiceSheet(
        context,
        insert: (s) {
          if (!mounted) return;
          final selection = _body.selection;
          final i = selection.isValid ? selection.start : _body.text.length;
          final end = selection.isValid ? selection.end : i;
          _body.value = TextEditingValue(
            text: _body.text.replaceRange(i, end, s),
            selection: TextSelection.collapsed(offset: i + s.length),
          );
          _draft.update({'text': _body.text});
          focusEditor(_focus);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final draft = ref.watch(captureProvider(_key));
    if (draft.ready && !_ready) {
      _title.text = draft.title;
      _body.text = draft.text;
      _ready = true;
      if (_key != DraftKeys.composer && draft.fields['expressed'] == null) {
        final stamp = _date.toUtc().toIso8601String();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !draft.busy && draft.fields['expressed'] == null) {
            draft.update({'expressed': stamp, 'occurred': stamp});
          }
        });
      }
    } else if (draft.ready &&
        !draft.busy &&
        _body.text != draft.text &&
        !_body.value.composing.isValid) {
      _body.value = TextEditingValue(
        text: draft.text,
        selection: TextSelection.collapsed(offset: draft.text.length),
      );
    }
    final mobile = context.handset;
    final compact = context.narrow || context.scale >= 1.6;
    final attachment = draft.attachment;
    final quote = draft.fields['quote'] as String?;
    final source = draft.fields['source'] as String?;
    final ready = draft.ready && !draft.busy;
    final date = _date;
    final options = Wrap(
      spacing: 7,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        PrismFilterChip(
          label: '摘录样式',
          selected: quote != null,
          onSelected: ready ? (_) => _quote() : null,
        ),
        PrismButton(
          label: attachment ?? '添加照片 / 附件',
          style: PrismButtonStyle.secondary,
          leading: attachment == null ? PrismIcons.plus : PrismIcons.attachment,
          trailing: attachment == null ? null : PrismIcons.close,
          onPressed: !ready
              ? null
              : attachment != null
              ? () => draft.update({}, clearMedia: true)
              : () => unawaited(attempt(context, () => draft.attach())),
        ),
        PrismButton(
          label: '${shortDate(date)}  ${PrismClock.hhmm(date)}',
          style: PrismButtonStyle.ghost,
          leading: PrismIcons.calendar,
          onPressed: ready ? _chooseTime : null,
        ),
      ],
    );
    final privacy = Wrap(
      spacing: 7,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        PrismFilterChip(
          label: '仅存本机',
          selected: draft.local,
          icon: PrismIcons.lock,
          onSelected: ready ? (v) => draft.update({'local': v}) : null,
        ),
        PrismFilterChip(
          label: '仅记录不分析',
          selected: draft.just,
          onSelected: ready ? (v) => draft.update({'just': v}) : null,
        ),
      ],
    );
    final save = PrismButton(
      key: const ValueKey('save-note'),
      label: '保存',
      onPressed: draft.canSave ? _save : null,
    );
    final headline = draft.error != null
        ? '草稿保存失败'
        : !draft.ready
        ? '读取草稿…'
        : draft.writing
        ? '保存草稿…'
        : draft.canSave
        ? '草稿已保存在本机'
        : '新笔记';
    final canSplit = context.screenWidth >= 1040 && !compact;
    final mode = !canSplit && _mode == 2 ? 0 : _mode;
    final editor = EditorTarget(
      focus: _focus,
      enabled: !draft.busy,
      child: SingleChildScrollView(
        physics: mobile ? const AlwaysScrollableScrollPhysics() : null,
        primary: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: PrismTypography.readingWidth + 56),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                mobile ? 19 : 28,
                mobile ? 12 : 36,
                mobile ? 19 : 28,
                32,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 15,
                children: [
                  TextField(
                    key: const ValueKey('write-title'),
                    controller: _title,
                    readOnly: !ready,
                    canRequestFocus: !draft.busy,
                    style: PrismTypography.title.copyWith(color: t.ink1),
                    cursorColor: t.accent,
                    maxLines: 3,
                    minLines: 1,
                    textInputAction: TextInputAction.next,
                    onSubmitted: (_) => focusEditor(_focus),
                    onChanged: (s) => draft.update({'title': s}),
                    decoration:
                        InputDecoration.collapsed(
                          hintText: '标题',
                          hintStyle: PrismTypography.title.copyWith(color: t.ink3),
                        ).copyWith(
                          contentPadding: mobile ? const EdgeInsets.symmetric(vertical: 8) : null,
                        ),
                  ),
                  if (quote != null)
                    HoverTile(
                      onTap: _quote,
                      fill: t.warm,
                      radius: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                        decoration: BoxDecoration(
                          border: Border(left: BorderSide(color: t.sigQuote, width: 2.5)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 5,
                          children: [
                            label(
                              source == null ? '摘录' : '摘录 · $source',
                              size: PrismSize.caption,
                              color: t.ink2,
                            ),
                            Text(quote, style: PrismTypography.quote),
                          ],
                        ),
                      ),
                    ),
                  TextField(
                    key: const ValueKey('write-body'),
                    controller: _body,
                    focusNode: _focus,
                    readOnly: !ready,
                    canRequestFocus: !draft.busy,
                    autofocus: !mobile && ready,
                    style: PrismTypography.reading.copyWith(color: t.ink1),
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    maxLines: null,
                    minLines: 8,
                    cursorColor: t.accent,
                    cursorWidth: 2,
                    onChanged: (s) => draft.update({'text': s}),
                    decoration: InputDecoration.collapsed(
                      hintText: '写下想记的事…',
                      hintStyle: PrismTypography.reading.copyWith(color: t.ink3),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final preview = SingleChildScrollView(
      primary: false,
      padding: EdgeInsets.symmetric(horizontal: mobile ? 19 : 28, vertical: mobile ? 12 : 36),
      child: MarkdownPreview(
        title: _title.text,
        body: _body.text,
        beforeBody: quote == null
            ? null
            : Container(
                decoration: context.surface(fill: t.warm),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (source != null) label('摘录 · $source', color: t.ink2),
                    Text(quote, style: PrismTypography.quote),
                  ],
                ),
              ),
      ),
    );
    final modes = MarkdownModeSwitch(
      index: mode,
      split: canSplit,
      onSelect: (i) => setState(() => _mode = i),
    );
    return WorkspacePane(
      header: PaneBar(
        leading: compact
            ? PrismIconButton(icon: PrismIcons.arrowLeft, label: '返回列表', onPressed: _back)
            : PrismButton(
                label: '返回列表',
                leading: PrismIcons.arrowLeft,
                style: PrismButtonStyle.secondary,
                onPressed: _back,
              ),
        title: compact
            ? SingleChildScrollView(primary: false, scrollDirection: Axis.horizontal, child: modes)
            : Padding(
                padding: const EdgeInsets.only(left: 8),
                child: label(
                  compact ? headline : '${shortDate(date)}  ·  $headline',
                  color: t.ink3,
                  lines: null,
                ),
              ),
        window: true,
        children: [
          if (!compact) modes,
          if (compact)
            PrismIconButton(
              icon: PrismIcons.microphone,
              label: '语音输入',
              onPressed: ready && mode != 1 ? _dictate : null,
            )
          else
            PrismButton(
              label: '语音输入',
              leading: PrismIcons.microphone,
              style: PrismButtonStyle.secondary,
              onPressed: ready && mode != 1 ? _dictate : null,
            ),
          if (compact) save,
        ],
      ),
      child: CaptureDrop(
        draft: draft,
        child: LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: mode == 1
                    ? preview
                    : mode == 2
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: editor),
                          Container(width: context.hairline, color: t.line),
                          Expanded(child: preview),
                        ],
                      )
                    : editor,
              ),
              Container(
                decoration: BoxDecoration(
                  color: t.subtle,
                  border: Border(top: context.edge),
                ),
                constraints: BoxConstraints(maxHeight: box.maxHeight * .38),
                child: SingleChildScrollView(
                  primary: false,
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 12 : 24,
                    vertical: mobile ? 4 : 10,
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 7,
                    children: [
                      if (compact) label(headline, color: t.ink3, size: PrismSize.caption),
                      options,
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [privacy, if (!compact) save],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class RecordDateInput extends StatefulWidget {
  const RecordDateInput(this.date, {super.key, this.title = '记录时间'});
  final String title;
  final DateTime date;
  @override
  State<RecordDateInput> createState() => RecordDateInputState();
}

class RecordDateInputState extends State<RecordDateInput> {
  late final _day = TextEditingController(text: isoDate(widget.date));
  late final _time = TextEditingController(text: PrismClock.hhmm(widget.date));
  bool _error = false;
  @override
  void dispose() {
    _day.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 12,
    children: [
      Text(widget.title, style: PrismTypography.section),
      Field(controller: _day, hint: '年-月-日'),
      Field(controller: _time, hint: '时:分'),
      if (_error) const Text('请检查日期和时间。'),
      PrismButton(
        label: '确定',
        onPressed: () {
          final d = checkedDate(_day.text, _time.text);
          if (d == null) {
            setState(() => _error = true);
          } else {
            Navigator.pop(context, d);
          }
        },
      ),
    ],
  );
}

class _QuoteInput extends StatefulWidget {
  const _QuoteInput({required this.quote, required this.source});
  final String quote, source;
  @override
  State<_QuoteInput> createState() => _QuoteInputState();
}

class _QuoteInputState extends State<_QuoteInput> {
  late final _source = TextEditingController(text: widget.source);
  late final _quote = TextEditingController(text: widget.quote);
  @override
  void dispose() {
    _source.dispose();
    _quote.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 12,
    children: [
      Text('摘录', style: PrismTypography.section),
      Field(controller: _source, hint: '出处或页码'),
      Field(controller: _quote, hint: '原文', lines: 7, minLines: 3, style: PrismTypography.quote),
      Wrap(
        spacing: 8,
        children: [
          if (widget.quote.isNotEmpty)
            PrismButton(
              label: '移除摘录',
              style: PrismButtonStyle.secondary,
              onPressed: () => Navigator.pop(context, ('', '')),
            ),
          PrismButton(
            label: '确定',
            onPressed: () => Navigator.pop(context, (_quote.text, _source.text)),
          ),
        ],
      ),
    ],
  );
}
