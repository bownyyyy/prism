import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/features/today/journal.dart';
import 'package:prism_client/features/today/schedule.dart';
import 'package:prism_client/features/today/schedule_editor.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key});
  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen> {
  double? _width;
  String? _editing;
  void _showItem(String id) async {
    final item = await attempt(context, () => ref.read(libraryProvider).request(GetObject(id)));
    if (!mounted) return;
    if (item is ActionObject) {
      final details = ref.read(todayProvider).valueOrNull;
      await editSchedule(
        context,
        item: item,
        reminder: details?.reminders.where((r) => r.targetId == id).firstOrNull,
      );
    }
    if (mounted && GoRouterState.of(context).uri.queryParameters['item'] == id) {
      context.go('/today');
    }
  }

  @override
  Widget build(BuildContext context) {
    final uri = GoRouterState.of(context).uri;
    final id = uri.queryParameters['item'];
    if (id != null && id != _editing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showItem(id);
      });
    }
    _editing = id;
    if (context.narrow && uri.schedule) return const SchedulePane();
    if (context.narrow) return const TodayJournalPane();
    final saved = ref.watch<double>(preferencesProvider.select((p) => p.dayWidth));
    final width = _width ?? saved;
    return LayoutBuilder(
      builder: (context, box) {
        final maximum = math.min(440.0, box.maxWidth - 327).clamp(280.0, 440.0);
        final visible = width.clamp(280.0, maximum);
        void resize(double value) {
          setState(() => _width = null);
          unawaited(
            attempt(context, () => ref.read(preferencesProvider.notifier).change(dayWidth: value)),
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PaneReveal(
              visible: !uri.focused,
              leading: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: visible,
                    child: const RepaintBoundary(child: SchedulePane()),
                  ),
                  MouseRegion(
                    cursor: SystemMouseCursors.resizeColumn,
                    child: GestureDetector(
                      key: const ValueKey('schedule-splitter'),
                      behavior: HitTestBehavior.opaque,
                      onDoubleTap: () => resize(346),
                      onHorizontalDragStart: (_) => setState(() => _width = visible),
                      onHorizontalDragUpdate: (d) => setState(
                        () => _width = ((_width ?? visible) + d.delta.dx).clamp(280.0, maximum),
                      ),
                      onHorizontalDragEnd: (_) => resize(_width ?? visible),
                      onHorizontalDragCancel: () => setState(() => _width = null),
                      child: const SizedBox(width: 7),
                    ),
                  ),
                ],
              ),
            ),
            const Expanded(child: TodayJournalPane()),
          ],
        );
      },
    );
  }
}
