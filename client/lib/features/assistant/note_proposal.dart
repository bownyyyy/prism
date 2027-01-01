import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/assistant/date_time_button.dart';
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
  return _editNote(context, _NoteEditor(messages: messages));
}

Future<bool> _editNote(BuildContext context, _NoteEditor editor) async {
  final note = await showPrismModalSheet<RecordObject>(context, editor, desktopWidth: 620);
  if (note != null && context.mounted) notice(context, note.local ? '已存为仅本机笔记' : '已存入个人笔记');
  return note != null;
}

class NoteProposalCard extends ConsumerStatefulWidget {
  const NoteProposalCard(this.proposal, {super.key});
  final ArtifactObject proposal;

  @override
  ConsumerState<NoteProposalCard> createState() => _NoteProposalCardState();
}

class _NoteProposalCardState extends ConsumerState<NoteProposalCard> {
  bool _busy = false;

  Future<void> _resolve({required bool save}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final proposal = widget.proposal;
    final library = ref.read(libraryProvider);
    try {
      if (save) {
        await library.request(
          AdoptNoteProposal(proposal.id, proposal.v, text: proposal.text, just: false),
        );
        if (mounted) notice(context, '已存入个人笔记');
      } else {
        await library.request(DismissNoteProposal(proposal.id, proposal.v));
      }
    } catch (e) {
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final proposal = widget.proposal;
    if (!proposal.isNoteProposal || proposal.proposalStatus == 'dismissed') {
      return const SizedBox.shrink();
    }
    final saved = proposal.proposalStatus == 'adopted';
    final noteId = saved ? ref.watch(adoptedNoteProvider(proposal.id)).valueOrNull : null;
    return PrismCard(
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
                    label: '查看笔记',
                    trailing: PrismIcons.chevronRight,
                    style: PrismButtonStyle.ghost,
                    onPressed: () => context.go(notePath(noteId)),
                  ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: label(
                        proposal.title.trim().isEmpty ? '笔记提案' : proposal.title,
                        strong: true,
                        lines: 2,
                      ),
                    ),
                    PrismIconButton(
                      label: '编辑提案',
                      icon: PrismIcons.edit,
                      onPressed: _busy
                          ? null
                          : () => _editNote(context, _NoteEditor(proposal: proposal)),
                    ),
                  ],
                ),
                PrismMarkdown(
                  text: proposal.text,
                  mode: PrismMarkdownMode.compact,
                  previewLines: 3,
                ),
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    PrismButton(
                      label: '忽略',
                      style: PrismButtonStyle.ghost,
                      onPressed: _busy ? null : () => _resolve(save: false),
                    ),
                    PrismButton(
                      label: '直接存入',
                      onPressed: _busy ? null : () => _resolve(save: true),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _NoteEditor extends ConsumerStatefulWidget {
  const _NoteEditor({this.proposal, this.messages = const []});
  final ArtifactObject? proposal;
  final List<MessageObject> messages;

  @override
  ConsumerState<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends ConsumerState<_NoteEditor> {
  late final _title = TextEditingController(text: widget.proposal?.title);
  late final _text = PrismMarkdownEditingController(
    mode: PrismMarkdownMode.proposal,
    text:
        widget.proposal?.text ??
        widget.messages.map((m) => m.text.trim()).where((s) => s.isNotEmpty).join('\n\n'),
  );
  late String? _occurred = widget.proposal?.occurred;
  bool _preview = false, _just = false, _local = false, _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final proposal = widget.proposal;
    if (_busy || _text.text.trim().isEmpty) return;
    for (final value in [_text.value, _title.value]) {
      if (value.isComposingRangeValid && !value.composing.isCollapsed) return;
    }
    setState(() => _busy = true);
    final library = ref.read(libraryProvider);
    try {
      final note = proposal != null
          ? await library.request(
              AdoptNoteProposal(
                proposal.id,
                proposal.v,
                title: _title.text,
                text: _text.text,
                occurred: _occurred,
                local: _local,
                just: _just,
              ),
            )
          : await library.request(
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
            hint: '正文',
            active: !_busy,
            style: PrismTypography.chat.copyWith(color: t.ink1),
            onChanged: (_) => setState(() {}),
          ),
        ],
        Wrap(
          spacing: 5,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AssistantDateTimeButton(
              title: '发生时间',
              value: date,
              initial: ref.read(clockProvider).now,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _occurred = value.toUtc().toIso8601String()),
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
              label: '取消',
              style: PrismButtonStyle.ghost,
              onPressed: _busy ? null : () => Navigator.pop(context),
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
