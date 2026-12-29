import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

class DraftVoice extends ConsumerStatefulWidget {
  const DraftVoice({
    super.key,
    required this.controller,
    required this.focus,
    required this.label,
    required this.changed,
    required this.enabled,
  });
  final TextEditingController controller;
  final FocusNode focus;
  final String label;
  final ValueChanged<String> changed;
  final bool enabled;
  @override
  ConsumerState<DraftVoice> createState() => _DraftVoiceState();
}

class _DraftVoiceState extends ConsumerState<DraftVoice> {
  Future<void> _start() async {
    final target = widget.controller;
    final before = target.value;
    await openVoiceSheet(
      context,
      insert: (words) {
        if (!mounted ||
            !widget.enabled ||
            target != widget.controller ||
            target.text != before.text) {
          throw StateError('草稿已变化');
        }
        final at = before.selection.isValid ? before.selection.end : before.text.length;
        target.value = TextEditingValue(
          text: before.text.replaceRange(at, at, words),
          selection: TextSelection.collapsed(offset: at + words.length),
        );
        widget.changed(target.text);
        focusEditor(widget.focus);
      },
    );
  }

  @override
  Widget build(BuildContext context) => PrismButton(
    label: widget.label,
    style: PrismButtonStyle.secondary,
    onPressed: widget.enabled ? _start : null,
  );
}

/// A version change unmounts this editor. Its controller and its encrypted
/// draft key cannot be retargeted by an incoming work update.
class WorkEditor extends ConsumerStatefulWidget {
  WorkEditor(
    this.work, {
    this.action = WorkAction.reply,
    this.compact = false,
    this.focus = false,
    this.onOpen,
  }) : super(key: ValueKey(DraftKeys.work(work.id, work.v, action)));
  final WorkObject work;
  final WorkAction action;
  final bool compact, focus;
  final VoidCallback? onOpen;
  @override
  ConsumerState<WorkEditor> createState() => _WorkEditorState();
}

class _WorkEditorState extends ConsumerState<WorkEditor> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  late final _key = DraftKeys.work(widget.work.id, widget.work.v, widget.action);
  bool _ready = false, _sending = false, _focused = false;
  String? _error;
  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final w = widget.work;
    final current = ref.read(taskProvider(w.id)).valueOrNull;
    final draft = ref.read(captureProvider(_key));
    final value = _text.value;
    if (_sending ||
        !_ready ||
        current == null ||
        current.pending ||
        current.work.v != w.v ||
        !current.work.actionsAt(ref.read(clockProvider).now).contains(widget.action) ||
        value.isComposingRangeValid && !value.composing.isCollapsed ||
        draft.text != value.text ||
        draft.text.trim().isEmpty) {
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref
          .read(libraryProvider)
          .request(ControlWork(w.id, w.v, widget.action, text: value.text));
      if (!mounted) return;
      ref.invalidate(captureProvider(_key));
      if (widget.action == WorkAction.amend) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e is WorkerFailure && e.code == FailureCode.stale ? '问题已更新，请查看最新' : failureText(e);
      });
      unawaited(ref.read(taskProvider(w.id).notifier).refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final w = widget.work, compact = widget.compact;
    final reply = widget.action == WorkAction.reply;
    final current = ref.watch(taskProvider(w.id)).valueOrNull;
    final draft = ref.watch(captureProvider(_key));
    final stale =
        current == null ||
        current.work.v != w.v ||
        !current.work.actionsAt(ref.read(clockProvider).now).contains(widget.action);
    if (!_ready && draft.ready) {
      _text.text = draft.text;
      _ready = true;
    }
    if (compact && current?.pending == true) {
      return PrismCard(
        subtle: true,
        onTap: widget.onOpen,
        child: label('待同步', size: PrismSize.caption, color: t.ink2),
      );
    }
    final enabled = _ready && !_sending && !stale && !current.pending;
    if (!widget.focus) _focused = false;
    if (enabled && widget.focus && !_focused) {
      _focused = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.focus && _focus.canRequestFocus) focusEditor(_focus);
      });
    }
    final title = Text(
      '「${w.question?.trim() ?? ''}」',
      style: PrismTypography.serif(PrismSize.cardTitle.sp, weight: FontWeight.w500, height: 1.55),
    );
    final actions = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 7,
      runSpacing: 4,
      children: [
        if (!compact)
          DraftVoice(
            controller: _text,
            focus: _focus,
            label: reply ? '语音回答' : '语音输入',
            enabled: enabled,
            changed: (value) => draft.update({'text': value}),
          ),
        PrismButton(
          key: const ValueKey('work-send'),
          label: reply ? '发送回答' : '提交补充',
          trailing: PrismIcons.arrowRight,
          onPressed: enabled && draft.text.trim().isNotEmpty ? _submit : null,
        ),
      ],
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: compact ? 7 : 10,
      children: [
        if (reply) ...[
          label(
            compact ? '待回答' : '助手提问',
            size: PrismSize.caption,
            strong: true,
            color: t.sigNeed,
            lines: null,
          ),
          if (widget.onOpen != null)
            HoverTile(touch: true, onTap: widget.onOpen, child: title)
          else
            title,
        ] else
          Text('补充说明', style: PrismTypography.section),
        Field(
          key: ValueKey(reply ? 'reply-field' : 'amend-field'),
          controller: _text,
          focus: _focus,
          active: enabled,
          fill: t.pane,
          contentPadding: compact ? null : const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
          minLines: compact ? 1 : 2,
          lines: 6,
          hint: reply ? '写下你的回答…' : '接下来按什么要求做？',
          style: PrismTypography.input.copyWith(color: t.ink1),
          onChanged: (s) => draft.update({'text': s}),
        ),
        if (stale && current != null || _error != null || draft.error != null)
          label(stale ? '问题已更新，请查看最新' : _error ?? '草稿暂未保存，请重试。', color: t.sigErr, lines: null),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 4,
          children: [
            if (!compact)
              label(
                _sending
                    ? '正在提交…'
                    : draft.writing
                    ? '正在保存…'
                    : '本机草稿',
                size: PrismSize.caption,
                color: t.ink2,
                lines: null,
              ),
            if (compact && widget.onOpen != null)
              PrismButton(
                label: '任务详情',
                trailing: PrismIcons.chevronRight,
                style: PrismButtonStyle.ghost,
                onPressed: widget.onOpen,
              ),
            actions,
          ],
        ),
      ],
    );
    if (!reply) return body;
    return Container(
      key: const ValueKey('reply-card'),
      padding: EdgeInsets.symmetric(horizontal: compact ? 13 : 17, vertical: compact ? 11 : 15),
      decoration: context.surface(radius: 13, fill: t.sigNeedBg, stroke: t.sigNeedBd),
      child: body,
    );
  }
}

class OlderReplies extends ConsumerStatefulWidget {
  const OlderReplies(this.details, {super.key, required this.updated});
  final TaskDetails details;
  final bool updated;
  @override
  ConsumerState<OlderReplies> createState() => _OlderRepliesState();
}

class _OlderRepliesState extends ConsumerState<OlderReplies> {
  bool _open = false;
  Future<void> _discard(SavedReply draft) async {
    if (!await confirmChoice(context, '丢弃旧版草稿？', '只会移除本机保存的这份旧稿。', '确认丢弃') || !mounted) return;
    await attempt(context, () async {
      await ref.read(libraryProvider).request(SaveDraft(draft.key, null));
      if (!mounted) return;
      ref.invalidate(captureProvider(draft.key));
      await ref.read(taskProvider(widget.details.work.id).notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism, older = widget.details.older;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: context.surface(fill: t.subtle),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          if (widget.updated || older.isNotEmpty)
            Semantics(
              liveRegion: true,
              child: label('问题已更新，请查看最新', strong: true, color: t.ink1, lines: null),
            ),
          if (older.isNotEmpty)
            HoverTile(
              key: const ValueKey('older-drafts'),
              touch: true,
              onTap: () => setState(() => _open = !_open),
              child: Row(
                spacing: 6,
                children: [
                  Expanded(child: label('旧版草稿', medium: true, lines: null)),
                  label('${older.length}', color: t.ink2),
                  PrismIcon(_open ? PrismIcons.chevronDown : PrismIcons.chevronRight),
                ],
              ),
            ),
          if (_open)
            for (final d in older) ...[
              label(
                d.action == 'amend' ? '补充说明' : '回答',
                color: t.ink2,
                size: PrismSize.caption,
                lines: null,
              ),
              SelectableText(
                d.text,
                style: PrismTypography.ui(PrismSize.secondary.sp, height: 1.65),
              ),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 6,
                children: [
                  PrismButton(
                    label: '复制',
                    style: PrismButtonStyle.secondary,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: d.text));
                      if (context.mounted) notice(context, '已复制旧版草稿');
                    },
                  ),
                  PrismButton(
                    label: '丢弃',
                    style: PrismButtonStyle.ghost,
                    onPressed: () => _discard(d),
                  ),
                ],
              ),
            ],
        ],
      ),
    );
  }
}
