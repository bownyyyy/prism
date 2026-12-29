import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/date_time_button.dart';
import 'package:prism_client/features/assistant/labels.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

const _frequencies = {'once': '仅一次', 'daily': '每天', 'weekly': '每周'};

class AutomationList extends StatelessWidget {
  const AutomationList(this.items, {super.key});
  final List<AutomationObject> items;
  @override
  Widget build(BuildContext context) => PrismCard(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 4,
          children: [
            Text('定时任务', style: PrismTypography.cardTitle),
            PrismButton(
              label: '添加定时任务',
              style: PrismButtonStyle.ghost,
              leading: PrismIcons.plus,
              onPressed: () => showPrismModalSheet<void>(context, const _AutomationEdit(null)),
            ),
          ],
        ),
        if (items.isEmpty) label('暂无定时任务', color: context.prism.ink2),
        for (final item in items) _AutomationTile(item, key: ValueKey('automation-${item.id}')),
      ],
    ),
  );
}

class _AutomationTile extends ConsumerStatefulWidget {
  const _AutomationTile(this.item, {super.key});
  final AutomationObject item;
  @override
  ConsumerState<_AutomationTile> createState() => _AutomationTileState();
}

class _AutomationTileState extends ConsumerState<_AutomationTile> {
  bool _busy = false;
  Future<void> _toggle(bool enabled, {bool stop = false}) async {
    final a = widget.item;
    if (_busy) return;
    if (stop && (!await confirmChoice(context, '停止定时任务？', '已完成的记录将保留。', '确认停止') || !mounted)) {
      return;
    }
    setState(() => _busy = true);
    await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .save(
            Edit(
              'automation',
              {
                'enabled': enabled,
                'status': stop
                    ? 'archived'
                    : enabled
                    ? 'active'
                    : 'disabled',
              },
              id: a.id,
              expected: a.v,
            ),
          ),
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism, a = widget.item;
    final at = wall(a.at);
    final stamp = switch (a.repeat) {
      'once' => dateTimeText(a.at),
      'daily' => '每天 ${dateTimeText(a.at, timeOnly: true)}',
      _ => at == null ? '每周' : '每周${weekday(at)} ${PrismClock.hhmm(at)}',
    };
    final enabled = a.enabled && a.status != 'disabled';
    return PrismCard(
      subtle: true,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: label(objectTitle(a), medium: true, size: PrismSize.secondary, lines: null),
              ),
              PrismSwitch(
                key: ValueKey('automation-toggle-${a.id}'),
                value: enabled,
                label: '启用${objectTitle(a)}',
                onChanged: _busy ? null : _toggle,
              ),
            ],
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              label(stamp, color: t.ink2, size: PrismSize.caption, lines: null),
              Wrap(
                children: [
                  PrismButton(
                    label: '修改周期',
                    style: PrismButtonStyle.ghost,
                    onPressed: _busy
                        ? null
                        : () => showPrismModalSheet<void>(context, _AutomationEdit(a)),
                  ),
                  PrismButton(
                    label: '停止',
                    style: PrismButtonStyle.ghost,
                    onPressed: _busy ? null : () => _toggle(false, stop: true),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AutomationEdit extends ConsumerStatefulWidget {
  const _AutomationEdit(this.item);
  final AutomationObject? item;
  @override
  ConsumerState<_AutomationEdit> createState() => _AutomationEditState();
}

class _AutomationEditState extends ConsumerState<_AutomationEdit> {
  late final _title = TextEditingController(text: widget.item?.title);
  late final _body = TextEditingController(text: widget.item?.text);
  late DateTime _at = wall(widget.item?.at) ?? _tomorrow();
  late DateTime? _expiry = wall(widget.item?.expiresAt);

  DateTime _tomorrow() {
    final now = ref.read(clockProvider).now.toLocal();
    return DateTime(now.year, now.month, now.day + 1, now.hour, now.minute);
  }

  late final _zone = TextEditingController(
    text: widget.item?.zone ?? ref.read(clockProvider).zoneId ?? 'UTC',
  );
  late String _repeat = widget.item?.repeat ?? 'once';
  bool _busy = false;
  String? _error;
  @override
  void dispose() {
    for (final c in [_title, _body, _zone]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final a = widget.item;
    final at = _at, end = _expiry;
    final zone = _zone.text.trim();
    if (_body.text.trim().isEmpty || end != null && !end.isAfter(at)) {
      setState(() => _error = _body.text.trim().isEmpty ? '请填写任务内容' : '到期时间需晚于首次执行');
      return;
    }
    try {
      PrismClock(zoneId: zone).localize(at);
    } catch (_) {
      setState(() => _error = '请核对时区名称。');
      return;
    }
    final conversation = a?.conversationId ?? PrismIds.operationId();
    setState(() => _busy = true);
    try {
      await ref
          .read(libraryProvider)
          .request(
            SaveEdits([
              if (a?.conversationId == null)
                Edit('conversation', {
                  'title': _title.text.trim().isEmpty ? '定时任务' : _title.text.trim(),
                }, id: conversation),
              Edit(
                'automation',
                {
                  'title': _title.text.trim(),
                  'text': _body.text,
                  'at': at.toUtc().toIso8601String(),
                  'zone': zone,
                  'repeat': _repeat,
                  'enabled': a?.enabled ?? true,
                  'expiresAt': end?.toUtc().toIso8601String(),
                  'conversationId': conversation,
                },
                id: a?.id,
                expected: a?.v ?? 0,
              ),
            ]),
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = failureText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      Text(widget.item == null ? '添加定时任务' : '修改周期', style: PrismTypography.section),
      Field(key: const ValueKey('automation-title'), controller: _title, hint: '名称'),
      Field(
        key: const ValueKey('automation-body'),
        controller: _body,
        hint: '交给助手做什么？',
        minLines: 2,
        lines: 6,
      ),
      AssistantDateTimeButton(
        key: const ValueKey('automation-at'),
        title: '首次执行',
        value: _at,
        initial: _at,
        onChanged: _busy
            ? null
            : (date) => setState(() {
                _at = date;
                _error = null;
              }),
      ),
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final e in _frequencies.entries)
            PrismFilterChip(
              label: e.value,
              selected: _repeat == e.key,
              onSelected: (_) => setState(() => _repeat = e.key),
            ),
        ],
      ),
      if (_repeat != 'once') ...[
        label('重复时区', medium: true),
        Field(controller: _zone, hint: '例如 Asia/Shanghai'),
      ],
      Row(
        children: [
          Expanded(
            child: AssistantDateTimeButton(
              key: const ValueKey('automation-expiry'),
              title: _expiry == null ? '添加到期时间' : '到期',
              value: _expiry,
              initial: _at.add(const Duration(days: 1)),
              onChanged: _busy
                  ? null
                  : (date) => setState(() {
                      _expiry = date;
                      _error = null;
                    }),
            ),
          ),
          if (_expiry != null)
            PrismIconButton(
              icon: PrismIcons.close,
              label: '移除到期时间',
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _expiry = null;
                      _error = null;
                    }),
            ),
        ],
      ),
      if (_error != null) label(_error!, lines: null, color: context.prism.sigErr),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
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
