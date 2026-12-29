import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/update/update_controller.dart';
import 'package:prism_client/features/settings/appearance.dart';
import 'package:prism_client/features/settings/note_triage.dart';
import 'package:prism_client/features/settings/conflicts.dart';
import 'package:prism_client/features/settings/devices.dart';
import 'package:prism_client/features/settings/update_section.dart';
import 'package:prism_client/features/settings/voice_settings.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const _tabs = ['', 'devices', 'conflicts', 'voice', 'triage', 'update'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(conflictsProvider.select((s) => s.valueOrNull?.length ?? 0));
    final supported = ref.watch(updateProvider.select((controller) => controller.supported));
    final compact = context.narrow;
    final items = [
      '外观',
      compact ? '设备' : '设备与同步',
      n == 0 ? '冲突' : '冲突 $n',
      '语音',
      compact ? '整理' : '笔记整理',
      if (supported) compact ? '更新' : '关于与更新',
    ];
    final tab = _tabs.indexOf(GoRouterState.of(context).uri.queryParameters['tab'] ?? '');
    final page = tab >= 0 && tab < items.length ? tab : 0;
    return WorkspacePane(
      header: PrismPageHeader(
        title: '设置',
        compact: true,
        window: true,
        leading: context.handset
            ? PrismIconButton(
                icon: PrismIcons.arrowLeft,
                label: '返回',
                onPressed: () => navigate(context, ref, ref.read(returnPathProvider)),
              )
            : null,
        subBar: Align(
          alignment: AlignmentDirectional.centerStart,
          child: _SettingsTabs(
            update: supported && ref.watch(availableUpdateProvider) != null,
            child: Segments(
              scrollable: true,
              items: items,
              index: page,
              onSelect: (i) =>
                  navigate(context, ref, i == 0 ? '/settings' : '/settings?tab=${_tabs[i]}'),
            ),
          ),
        ),
      ),
      child: page == 4
          ? const NoteTriage()
          : SingleChildScrollView(
              key: PageStorageKey('settings-$page'),
              primary: false,
              padding: EdgeInsets.symmetric(
                vertical: context.handset ? 16 : 20,
                horizontal: context.narrow ? 16 : 24,
              ),
              child: switch (page) {
                1 => const DevicesPage(),
                2 => const ConflictsPage(),
                3 => const VoiceSettings(),
                5 => const UpdateSection(),
                _ => const AppearancePage(),
              },
            ),
    );
  }
}

/// Segments takes plain labels. Anchor the badge to the trailing tab using
/// its actual scroll extent, including when labels grow or the window shrinks.
class _SettingsTabs extends StatefulWidget {
  const _SettingsTabs({required this.child, required this.update});
  final Segments child;
  final bool update;

  @override
  State<_SettingsTabs> createState() => _SettingsTabsState();
}

class _SettingsTabsState extends State<_SettingsTabs> {
  final _remaining = ValueNotifier<double>(0);

  bool _track(ScrollMetrics metrics) {
    _remaining.value = metrics.maxScrollExtent - metrics.pixels;
    return false;
  }

  @override
  void dispose() {
    _remaining.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
    onNotification: (n) => _track(n.metrics),
    child: NotificationListener<ScrollNotification>(
      onNotification: (n) => _track(n.metrics),
      child: Stack(
        children: [
          widget.child,
          if (widget.update)
            ValueListenableBuilder<double>(
              valueListenable: _remaining,
              builder: (context, remaining, _) => PositionedDirectional(
                end: 8 - remaining,
                top: context.handset ? 9 : 5,
                child: IgnorePointer(
                  child: Semantics(label: '有可用更新', child: dot(context.prism.sigOk)),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
