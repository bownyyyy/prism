import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/design_system/components/schedule_proposal.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/notes/writing.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

/// The selected revisions travel as references. Quoted replies are never
/// pasted into an owner turn where they could be mistaken for owner claims.
Future<bool> requestNoteProposal(
  BuildContext context,
  WidgetRef ref,
  List<MessageObject> messages,
) async {
  final id = messages.firstOrNull?.conversationId;
  if (id == null || messages.any((m) => m.conversationId != id)) return false;
  final refs = [for (final message in messages) message.ref];
  final result = await attempt(
    context,
    () => ref
        .read(libraryProvider)
        .save(
          Edit('message', {
            'conversationId': id,
            'role': 'user',
            'mode': 'queue',
            'text': '请把我选中的对话整理成笔记提案。用我的口吻，保留重要细节与已达成的共识，去掉重复和套话，供我确认。',
            'refs': [for (final source in refs) source.toJson()],
          }, refs: refs),
        ),
  );
  if (result != null && context.mounted) notice(context, '已请 AI 提炼笔记提案');
  return result != null;
}

Future<bool> curateMessages(BuildContext context, List<MessageObject> messages) async {
  if (messages.isEmpty) return false;
  final note = await sheetDialog<RecordObject>(
    context,
    _NoteEditor(messages: messages),
    width: 620,
  );
  if (note != null && context.mounted) notice(context, note.local ? '已存为仅本机笔记' : '已存入个人笔记');
  return note != null;
}

class NoteProposalCard extends ConsumerWidget {
  const NoteProposalCard(this.proposal, {super.key});
  final ArtifactObject proposal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!proposal.isNoteProposal || proposal.proposalStatus == 'dismissed') {
      return const SizedBox.shrink();
    }
    final t = context.prism;
    final saved = proposal.proposalStatus == 'adopted';
    final noteId = saved ? ref.watch(adoptedNoteProvider(proposal.id)).valueOrNull : null;
    return CustomPaint(
      foregroundPainter: PrismProposalBorder(
        color: saved ? t.line : t.line2,
        width: saved ? context.hairline : 1,
        radius: 12,
        progress: saved ? 1 : 0,
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: t.elevated, borderRadius: BorderRadius.circular(12)),
        child: saved
            ? Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const PrismStatusPill(
                    label: '已存入个人笔记',
                    status: PrismStatus.verified,
                    icon: PrismIcons.check,
                  ),
                  if (noteId != null)
                    PrismButton(
                      label: '查看笔记 ›',
                      style: PrismButtonStyle.ghost,
                      onPressed: () => context.go(notePath(noteId)),
                    ),
                ],
              )
            : _NoteEditor(key: ValueKey((proposal.id, proposal.v)), proposal: proposal),
      ),
    );
  }
}

class _NoteEditor extends ConsumerStatefulWidget {
  const _NoteEditor({super.key, this.proposal, this.messages = const []});
  final ArtifactObject? proposal;
  final List<MessageObject> messages;

  @override
  ConsumerState<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends ConsumerState<_NoteEditor> {
  late final _title = TextEditingController(text: widget.proposal?.title);
  late final _text = PrismMarkdownEditingController(
    mode: PrismMarkdownMode.proposal,
    text: widget.proposal?.text ?? _words(true),
  );
  late String? _occurred = widget.proposal?.occurred;
  bool _preview = false, _just = true, _local = false, _busy = false;
  String _words(bool owner) => widget.messages
      .where((m) => (m.role == 'user') == owner)
      .map((m) => m.text.trim())
      .where((s) => s.isNotEmpty)
      .join('\n\n');

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _date() async {
    final selected = await sheetDialog<DateTime>(
      context,
      RecordDateInput(wall(_occurred) ?? ref.read(clockProvider).now.toLocal(), title: '发生时间'),
    );
    if (mounted && selected != null) setState(() => _occurred = selected.toUtc().toIso8601String());
  }

  Future<void> _submit({bool dismiss = false}) async {
    final proposal = widget.proposal;
    if (_busy || !dismiss && _text.text.trim().isEmpty) return;
    for (final value in [_text.value, _title.value]) {
      if (value.isComposingRangeValid && !value.composing.isCollapsed) return;
    }
    setState(() => _busy = true);
    final library = ref.read(libraryProvider);
    try {
      if (dismiss && proposal != null) {
        await library.request(DismissNoteProposal(proposal.id, proposal.v));
      } else if (proposal != null) {
        await library.request(
          AdoptNoteProposal(
            proposal.id,
            proposal.v,
            title: _title.text,
            text: _text.text,
            occurred: _occurred,
            local: _local,
            just: _just,
          ),
        );
      } else {
        final note = await library.request(
          SaveMessagesAsNote(
            conversationId: widget.messages.first.conversationId!,
            messageRefs: [for (final m in widget.messages) m.ref],
            text: _text.text,
            title: _title.text,
            occurred: _occurred,
            local: _local,
            just: _just,
          ),
        );
        if (mounted) Navigator.pop(context, note);
      }
    } catch (e) {
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final proposal = widget.proposal != null;
    final date = wall(_occurred);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text(proposal ? '笔记提案' : '整理为笔记', style: PrismTypography.cardTitle),
            Segments(
              items: const ['编辑', '预览'],
              index: _preview ? 1 : 0,
              onSelect: (i) {
                dismissEditor();
                setState(() => _preview = i == 1);
              },
            ),
          ],
        ),
        if (_preview) ...[
          if (_title.text.trim().isNotEmpty) Text(_title.text, style: PrismTypography.section),
          if (_text.text.isNotEmpty)
            PrismMarkdown(text: _text.text, mode: PrismMarkdownMode.proposal)
          else
            label('还没有正文', color: t.ink3),
        ] else ...[
          Field(
            key: const ValueKey('proposal-title'),
            controller: _title,
            hint: '标题（可选）',
            active: !_busy,
          ),
          Field(
            key: const ValueKey('proposal-body'),
            controller: _text,
            lines: 12,
            minLines: 4,
            hint: '用自己的话记下要点…',
            active: !_busy,
            style: PrismTypography.chat.copyWith(color: t.ink1),
            onChanged: (_) => setState(() {}),
          ),
          if (!proposal && _words(false).isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: PrismButton(
                label: '插入选中的 AI 回复',
                style: PrismButtonStyle.ghost,
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _text.text = [
                          if (_text.text.trim().isNotEmpty) _text.text,
                          _words(false),
                        ].join('\n\n');
                      }),
              ),
            ),
        ],
        Wrap(
          spacing: 5,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PrismButton(
              label: date == null ? '发生时间' : shortDate(date),
              leading: PrismIcons.calendar,
              style: PrismButtonStyle.ghost,
              onPressed: _busy ? null : _date,
            ),
            PrismFilterChip(
              label: '仅本机',
              selected: _local,
              onSelected: _busy ? null : (v) => setState(() => _local = v),
            ),
            PrismFilterChip(
              label: '仅记录不分析',
              selected: _just,
              onSelected: _busy ? null : (v) => setState(() => _just = v),
            ),
          ],
        ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 6,
          runSpacing: 6,
          children: [
            PrismButton(
              label: proposal ? '忽略' : '取消',
              style: PrismButtonStyle.ghost,
              onPressed: _busy
                  ? null
                  : () => proposal ? unawaited(_submit(dismiss: true)) : Navigator.pop(context),
            ),
            PrismButton(
              label: '存入个人笔记',
              onPressed: _busy || _text.text.trim().isEmpty ? null : () => _submit(),
            ),
          ],
        ),
      ],
    );
  }
}
