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
        const _FontSizeSection(),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 7,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('显示模式', style: PrismTypography.section),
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
                  Text('色彩比例', style: PrismTypography.section),
                  label('让照片、文字与状态自然突出', size: PrismSize.caption, color: t.ink3, lines: null),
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
                            style: PrismTypography.ui(
                              PrismSize.label.sp,
                              weight: FontWeight.w600,
                              color: t.ink1,
                            ),
                          ),
                          if (!context.narrow)
                            TextSpan(
                              text: '（${item.$2}）',
                              style: PrismTypography.ui(PrismSize.label.sp, color: t.ink2),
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
                    : box.maxWidth >= 480 * context.scale
                    ? 3
                    : box.maxWidth >= 255 * context.scale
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
                    child: label('正在使用', size: PrismSize.caption, color: t.accentInk, medium: true),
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
        const NoteTriageEntry(),
        const _SurfacePreview(),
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
          size: PrismSize.caption,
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
                        label(name, size: PrismSize.caption, medium: true),
                        label(hexOf(surface), size: PrismSize.badge, color: t.ink2),
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          decoration: context.surface(radius: 7, fill: t.elevated),
                          child: Column(
                            spacing: 5,
                            children: [
                              dot(signal, size: 8),
                              label(meaning, size: PrismSize.badge, medium: true, lines: null),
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

class _FontSizeSection extends ConsumerWidget {
  const _FontSizeSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final p = ref.watch(preferencesProvider);
    final prefs = ref.read(preferencesProvider.notifier);
    final follow = p.followSystemFontSize;
    final percent = (context.scale * 100).round();
    const steps = FontPreset.values;
    final nearest = steps.reduce(
      (a, b) => (a.percent - percent).abs() <= (b.percent - percent).abs() ? a : b,
    );
    final active = follow ? nearest : p.fontPreset;

    void choose(FontPreset step) {
      if (!follow && p.fontPreset == step) return;
      unawaited(
        attempt(context, () => prefs.change(followSystemFontSize: false, fontPreset: step)),
      );
    }

    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            Text('字体大小', style: PrismTypography.section),
            label(
              follow ? '系统 · $percent%' : '${active.label} · $percent%',
              size: PrismSize.caption,
              medium: true,
              color: t.accentInk,
              key: const ValueKey('font-percent'),
            ),
          ],
        ),
        Row(
          spacing: 10,
          children: [
            Expanded(child: label('跟随系统字体大小', size: PrismSize.secondary, lines: null)),
            PrismSwitch(
              key: const ValueKey('font-follow'),
              label: '跟随系统字体大小',
              value: follow,
              onChanged: (value) =>
                  unawaited(attempt(context, () => prefs.change(followSystemFontSize: value))),
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, bounds) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbColor: t.accent,
                  activeTrackColor: t.accent,
                  inactiveTrackColor: t.line2,
                  activeTickMarkColor: t.pane,
                  inactiveTickMarkColor: t.ink3,
                  overlayColor: t.accentSoft,
                  showValueIndicator: ShowValueIndicator.never,
                ),
                child: SizedBox(
                  height: context.handset ? 44 : 32,
                  child: Slider(
                    key: const ValueKey('font-slider'),
                    value: active.index.toDouble(),
                    max: steps.length - 1.0,
                    divisions: steps.length - 1,
                    padding: EdgeInsets.symmetric(horizontal: bounds.maxWidth / (2 * steps.length)),
                    semanticFormatterCallback: (v) {
                      final step = steps[v.round()];
                      return '${step.label} ${step.percent}%';
                    },
                    onChanged: (v) => choose(steps[v.round()]),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final step in steps)
                    Expanded(
                      child: PrismPressable(
                        key: ValueKey('font-${step.name}'),
                        selected: !follow && active == step,
                        label: '${step.label} ${step.percent}%',
                        onPressed: () => choose(step),
                        builder: (context, state) {
                          final selected = !follow && active == step;
                          return Container(
                            constraints: const BoxConstraints(minHeight: 32),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selected
                                  ? t.accentSoft
                                  : state == PrismInteraction.hovered
                                  ? t.hover
                                  : null,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: label(
                              step.label,
                              size: PrismSize.caption,
                              strong: selected,
                              color: selected ? t.accentInk : t.ink2,
                              align: TextAlign.center,
                              lines: null,
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: context.surface(radius: 12),
      child: LayoutBuilder(
        builder: (context, box) {
          // Keep the slider mounted under the pointer as the font changes.
          if (box.maxWidth >= 760) {
            return Row(
              spacing: 24,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 4, child: controls),
                const Expanded(flex: 5, child: _TypePreview()),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [controls, const _TypePreview()],
          );
        },
      ),
    );
  }
}

/// Same type styles and inherited scaler as a real note and conversation.
/// The sample is local and never reads personal content.
class _TypePreview extends StatelessWidget {
  const _TypePreview();
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Container(
      key: const ValueKey('font-preview'),
      decoration: BoxDecoration(color: t.subtle, borderRadius: BorderRadius.circular(10)),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 7,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 3,
            children: [
              Text('沿河散步', style: PrismTypography.heading),
              label('预览 · 17:30', size: PrismSize.caption, color: t.ink2),
            ],
          ),
          Container(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: t.sigQuote, width: 2)),
            ),
            padding: const EdgeInsets.only(left: 10),
            child: Text('走得慢一点，才能看见路旁的东西。', style: PrismTypography.quote),
          ),
          Text(
            '今天绕了远路，发现桥边的桂花开了。',
            style: PrismTypography.chat,
            key: const ValueKey('font-preview-body'),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                decoration: context.surface(radius: 8, fill: t.primary),
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 11),
                child: Text('存为笔记', style: PrismTypography.button.copyWith(color: t.onPrimary)),
              ),
              Container(
                decoration: context.surface(radius: 999, fill: t.accentSoft),
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 9),
                child: label('散步', color: t.accentInk, medium: true),
              ),
            ],
          ),
        ],
      ),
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
            label(accent.label, size: PrismSize.secondary, strong: true, lines: null),
            if (!context.handset && context.scale <= 1.45)
              label(description, size: PrismSize.caption, color: t.ink3, lines: 2),
          ],
        ),
      ),
    );
  }
}
