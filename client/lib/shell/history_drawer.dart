import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/shell/interactive_sheet.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

Future<void> openHistory(BuildContext context) {
  if (context.handset) dismissEditor();
  return Navigator.of(context, rootNavigator: true).push(
    PrismSheetRoute<void>(
      context: context,
      label: '关闭历史会话',
      axis: Axis.horizontal,
      scrim: context.prism.ink1.withValues(alpha: .1),
      child: const HistoryDrawer(),
    ),
  );
}

class HistoryDrawer extends ConsumerStatefulWidget {
  const HistoryDrawer({super.key});
  @override
  ConsumerState<HistoryDrawer> createState() => _HistoryDrawerState();
}

class _HistoryDrawerState extends ConsumerState<HistoryDrawer> {
  final _rows = <PrismObject>[];
  PrismObject? _conversation;
  bool _busy = false, _more = true;
  int _offset = 0;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final library = ref.read(libraryProvider);
    final current = _conversation;
    try {
      final page = current == null
          ? await library.request(ListObjects('conversation', offset: _offset, limit: 30))
          : await library.request(GetConversationPage(current.id, offset: _offset));
      if (!mounted || current != _conversation) return;
      setState(() {
        _busy = false;
        _more = page.length == 30;
        _offset += page.length;
        _rows.addAll(current == null ? page : page.reversed);
      });
    } catch (e) {
      if (mounted && current == _conversation) {
        setState(() {
          _busy = false;
          _error = e;
        });
      }
    }
  }

  void _view(PrismObject? entry) {
    _rows.clear();
    _offset = 0;
    _busy = false;
    _conversation = entry;
    unawaited(_load());
  }

  void _back() {
    if (_conversation == null) {
      Navigator.pop(context);
    } else {
      _view(null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final current = _conversation;
    return PopScope(
      canPop: current == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(
            LogicalKeyboardKey.keyH,
            control: true,
            includeRepeats: false,
          ): () =>
              Navigator.pop(context),
          const SingleActivator(LogicalKeyboardKey.escape): _back,
        },
        child: Focus(
          autofocus: true,
          child: SafeArea(
            child: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: math.min(414, context.screenWidth),
                child: PrismSheetSurface(
                  child: Container(
                    key: const ValueKey('history-surface'),
                    margin: const EdgeInsets.all(8),
                    clipBehavior: Clip.antiAlias,
                    decoration: context.surface(radius: 14, stroke: t.line2, shadow: t.floatShadow),
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(
                        children: [
                          PaneBar(
                            leading: current != null
                                ? PrismIconButton(
                                    icon: PrismIcons.arrowLeft,
                                    label: '返回历史会话',
                                    onPressed: _back,
                                  )
                                : null,
                            title: label(
                              current?.title ?? '历史会话',
                              strong: true,
                              size: PrismSize.body,
                              lines: 2,
                            ),
                            height: 48,
                            children: [
                              PrismIconButton(
                                icon: PrismIcons.close,
                                label: '关闭历史会话',
                                onPressed: () => Navigator.pop(context),
                              ),
                            ],
                          ),
                          Expanded(
                            child: ListView(
                              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: const EdgeInsets.all(12),
                              children: [
                                if (_rows.isEmpty && !_busy && _error == null)
                                  const NoticeView('这里还没有会话'),
                                if (_error != null)
                                  label(failureText(_error!), lines: null, color: t.ink2),
                                for (final entry in _rows) ...[
                                  if (entry is MessageObject)
                                    Container(
                                      decoration: context.surface(
                                        fill: entry.role == 'user' ? t.subtle : t.pane,
                                      ),
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        spacing: 6,
                                        children: [
                                          label(
                                            '${entry.role == 'user' ? '我' : 'Prism'} · ${_when(entry.created)}',
                                            color: t.ink3,
                                            size: PrismSize.caption,
                                            lines: null,
                                          ),
                                          SelectableText(entry.text, style: PrismTypography.chat),
                                        ],
                                      ),
                                    )
                                  else
                                    HoverTile(
                                      onTap: () => _view(entry),
                                      padding: const EdgeInsets.all(10),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        spacing: 6,
                                        children: [
                                          label(
                                            entry.id == PrismConstants.mainConversationId
                                                ? '主对话'
                                                : entry.title.isEmpty
                                                ? '未命名会话'
                                                : entry.title,
                                            size: PrismSize.body,
                                            medium: true,
                                            lines: null,
                                          ),
                                          label(
                                            _when(entry.updated),
                                            size: PrismSize.caption,
                                            lines: null,
                                            color: t.ink3,
                                          ),
                                        ],
                                      ),
                                    ),
                                  const SizedBox(height: 6),
                                ],
                                if (_more || _error != null)
                                  PrismButton(
                                    label: _busy ? '读取中…' : '查看更早的内容',
                                    onPressed: _busy ? null : _load,
                                    style: PrismButtonStyle.ghost,
                                  ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(14),
                            child: label('仅供查看，发送消息仍在主对话。', color: t.ink3, lines: null),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _when(String raw) {
    final d = wall(raw);
    return d == null ? '' : '${shortDate(d)} · ${PrismClock.hhmm(d)}';
  }
}
