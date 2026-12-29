import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/features/settings/accent_picker.dart';
import 'package:prism_client/features/settings/sections.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';
import 'package:prism_client/state/native_sync.dart';
import 'package:prism_client/platform/reminder_bridge.dart';
import 'package:prism_client/platform/client_host.dart';

class AppearancePage extends ConsumerWidget {
  const AppearancePage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final p = ref.watch(preferencesProvider);
    final prefs = ref.read(preferencesProvider.notifier);
    final host = ref.watch(platformProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 7,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('显示模式', style: PrismTypography.serif(15)),
            LayoutBuilder(
              builder: (context, box) => Segments(
                items: const ['跟随系统', '浅色', '深色'],
                index: p.mode.index,
                expand: box.maxWidth < 225 * context.scale,
                onSelect: (index) =>
                    unawaited(attempt(context, () => prefs.change(mode: ThemeMode.values[index]))),
              ),
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: context.surface(fill: t.subtle, radius: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 9,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('色彩比例', style: PrismTypography.serif(14.5)),
                  label('让照片、文字与状态自然突出', size: 11.5, color: t.ink3, lines: null),
                ],
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: 11,
                  child: Row(
                    spacing: 2,
                    children: [
                      Expanded(
                        flex: 92,
                        child: ColoredBox(
                          color: t.ink1.withValues(alpha: .82),
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Expanded(
                        flex: 5,
                        child: ColoredBox(color: t.sigNeed, child: const SizedBox.expand()),
                      ),
                      Expanded(
                        flex: 3,
                        child: ColoredBox(color: t.accent, child: const SizedBox.expand()),
                      ),
                    ],
                  ),
                ),
              ),
              Wrap(
                spacing: 16,
                runSpacing: 5,
                children: [
                  for (final item in const [
                    ('92% 中性灰阶', '底框、纸面与正文'),
                    ('5% 语义状态', '待答、进行中、已核对'),
                    ('3% 主题强调色', '选中条、焦点与进度'),
                  ])
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: item.$1,
                            style: PrismTypography.ui(12, weight: FontWeight.w600, color: t.ink1),
                          ),
                          if (!context.narrow)
                            TextSpan(
                              text: '（${item.$2}）',
                              style: PrismTypography.ui(12, color: t.ink2),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            label('主题强调色', strong: true, color: t.ink2),
            LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 705 * context.scale
                    ? 5
                    : box.maxWidth >= 480
                    ? 3
                    : box.maxWidth >= 270
                    ? 2
                    : 1;
                final width = (box.maxWidth - (columns - 1) * 10) / columns;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final (i, accent) in PrismAccents.presets.indexed)
                      SizedBox(
                        width: width,
                        child: _AccentCard(
                          accent: accent,
                          selected: accent.id == p.accent.id,
                          description: const [
                            '无彩，保留内容本色',
                            '清晰的交互焦点',
                            '柔和的绿色点缀',
                            '温暖的阅读氛围',
                            '低饱和的紫色',
                          ][i],
                          onPressed: () =>
                              unawaited(attempt(context, () => prefs.change(accent: accent))),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
        SettingsColumns(
          SettingsBox(
            '自定义颜色',
            action: p.accent.id == 'custom'
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: context.surface(fill: t.accentSoft, stroke: t.accent, radius: 999),
                    child: label('正在使用', size: 11, color: t.accentInk, medium: true),
                  )
                : null,
            children: const [AccentPicker()],
          ),
          SettingsBox(
            '隐私与安全',
            children: [
              if (host is! AndroidHost)
                SettingsRow(
                  'Windows 任务栏隐私缩略图',
                  action: PrismSwitch(
                    value: p.thumbnailMask,
                    label: '任务栏隐私缩略图',
                    onChanged: (v) =>
                        unawaited(attempt(context, () => prefs.change(thumbnailMask: v))),
                  ),
                ),
              if (host is! WindowsHost)
                SettingsRow(
                  'Android 截屏保护',
                  action: PrismSwitch(
                    value: p.secure,
                    label: '截屏保护',
                    onChanged: (v) => unawaited(attempt(context, () => prefs.change(secure: v))),
                  ),
                ),
              if (context.windows)
                LayoutBuilder(
                  builder: (context, bounds) {
                    final children = [
                      SettingsRow(
                        '系统托盘',
                        action: PrismSwitch(
                          value: p.trayEnabled,
                          label: '系统托盘',
                          onChanged: (v) =>
                              unawaited(attempt(context, () => prefs.change(trayEnabled: v))),
                        ),
                      ),
                      SettingsRow(
                        '桌角小窗',
                        action: PrismSwitch(
                          value: p.cornerVisible,
                          label: '桌角小窗',
                          onChanged: (v) =>
                              unawaited(attempt(context, () => prefs.change(cornerVisible: v))),
                        ),
                      ),
                    ];
                    if (bounds.maxWidth < 338 * context.scale) {
                      return Column(spacing: 10, children: children);
                    }
                    return Row(
                      spacing: 10,
                      children: [for (final child in children) Expanded(child: child)],
                    );
                  },
                ),
              const _PrecisionRow(),
            ],
          ),
        ),
        const SettingsColumns(_SurfacePreview(), _TypePreview()),
      ],
    );
  }
}

class _PrecisionRow extends ConsumerWidget {
  const _PrecisionRow();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final precision = ref.watch(reminderStateProvider);
    final t = context.prism;
    final title = switch (precision) {
      ReminderPrecision.exact => '精确提醒',
      ReminderPrecision.approximate => '约略提醒',
      ReminderPrecision.unavailable => '暂不可用',
    };
    return SettingsRow(
      '系统提醒',
      subtitle: switch (precision) {
        ReminderPrecision.approximate => '系统可能稍晚提醒。可在系统设置中允许精确闹钟。',
        ReminderPrecision.unavailable when !context.windows => '轻点右侧检查通知权限。',
        _ => '锁屏只显示通用提示。',
      },
      action: HoverTile(
        fill: t.subtle,
        radius: 999,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        onTap: () =>
            unawaited(ref.read(reminderStateProvider.notifier).refresh(requestPermission: true)),
        child: label(
          title,
          size: 11.5,
          color: precision == ReminderPrecision.exact ? t.sigOk : t.ink2,
        ),
      ),
    );
  }
}

class _SurfacePreview extends StatelessWidget {
  const _SurfacePreview();

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final samples = [
      ('底框', t.shell, '待回答', t.sigNeed),
      ('内容面', t.pane, '进行中', t.sigWork),
      ('次级区', t.subtle, '已核对', t.sigOk),
      ('引文区', t.warm, '反例/警告', t.sigErr),
      ('主操作', t.primary, '引文线', t.sigQuote),
    ];
    return SettingsBox(
      '中性表面层级与语义色',
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final count = (box.maxWidth / (77 * context.scale)).floor().clamp(1, 5);
            final width = (box.maxWidth - (count - 1) * 7) / count;
            return Wrap(
              spacing: 7,
              runSpacing: 11,
              children: [
                for (final (name, surface, meaning, signal) in samples)
                  SizedBox(
                    width: width,
                    child: Column(
                      spacing: 4,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          height: 32,
                          decoration: context.surface(fill: surface, stroke: t.line2, radius: 7),
                        ),
                        label(name, size: 11, medium: true),
                        label(hexOf(surface), size: 10, color: t.ink2),
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          decoration: context.surface(radius: 7, fill: t.elevated),
                          child: Column(
                            spacing: 5,
                            children: [
                              dot(signal, size: 8),
                              label(meaning, size: 10.5, medium: true, lines: null),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Static specimen from the settings board. No personal note is fetched or
/// created when previewing type, neutral actions and accent states.
class _TypePreview extends StatelessWidget {
  const _TypePreview();
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return SettingsBox(
      '字体层次与按钮预览',
      children: [
        Container(
          decoration: BoxDecoration(color: t.subtle, borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 9,
            children: [
              Container(
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: t.sigQuote, width: 2)),
                ),
                padding: const EdgeInsets.only(left: 11),
                child: Text(
                  '走得慢一点，才能看见路旁的东西。',
                  style: PrismTypography.serif(15.5, weight: FontWeight.w500, height: 1.65),
                ),
              ),
              label('可我也有过相反的体验，骑车过桥时风扑过来，反而记得特别清楚。', size: 13.5, height: 1.72, lines: null),
              Container(
                decoration: BoxDecoration(border: Border(top: context.edge)),
                padding: const EdgeInsets.only(top: 7),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final (name, fill, ink) in [
                      ('主要操作', t.primary, t.onPrimary),
                      ('强调状态', t.accentSoft, t.accentInk),
                      ('次要按钮', t.pane, t.ink1),
                    ])
                      Container(
                        decoration: context.surface(radius: 7, fill: fill),
                        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 11),
                        child: label(
                          name,
                          size: 11.5,
                          strong: true,
                          color: ink,
                          height: 1.2,
                          lines: null,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AccentCard extends StatelessWidget {
  const _AccentCard({
    required this.accent,
    required this.selected,
    required this.description,
    required this.onPressed,
  });
  final PrismAccents accent;
  final bool selected;
  final String description;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return PrismPressable(
      key: ValueKey('preset-${accent.id}'),
      onPressed: onPressed,
      selected: selected,
      touchTarget: false,
      builder: (context, state) => AnimatedContainer(
        duration: PrismMotion.duration(context, PrismMotion.hover),
        curve: PrismMotion.hoverCurve,
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: t.elevated,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            width: 1.5,
            color: selected
                ? t.accent
                : state == PrismInteraction.hovered
                ? t.line2
                : t.line,
          ),
          boxShadow: selected ? [BoxShadow(color: t.accentSoft, spreadRadius: 3)] : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 7,
          children: [
            dot(
              accent.light.accent,
              size: 24,
              halo: accent == PrismAccents.mono && t.isDark ? t.line2 : null,
            ),
            label(accent.label, size: 12.5, strong: true),
            if (!context.handset && context.scale <= 1.45)
              label(description, size: 11, color: t.ink3, lines: 2),
          ],
        ),
      ),
    );
  }
}
