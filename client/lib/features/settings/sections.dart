import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/shell/ui.dart';

class NoteTriageEntry extends StatelessWidget {
  const NoteTriageEntry({super.key});
  @override
  Widget build(BuildContext context) => SettingsRow(
    '数据整理',
    subtitle: '核对旧笔记的来源，查看和恢复已归档内容。',
    action: PrismButton(
      label: '笔记整理 ›',
      style: PrismButtonStyle.secondary,
      onPressed: () => context.go('/settings?tab=triage'),
    ),
  );
}

class SettingsBox extends StatelessWidget {
  const SettingsBox(this.title, {super.key, this.action, required this.children});
  final String title;
  final Widget? action;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: context.topLight(12, elevated: true),
    child: Container(
      decoration: context.surface(radius: 12),
      padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 15),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 11,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 7,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(title, style: PrismTypography.section),
              ?action,
            ],
          ),
          ...children,
        ],
      ),
    ),
  );
}

class SettingsRow extends StatelessWidget {
  const SettingsRow(this.title, {super.key, this.subtitle, required this.action});
  final String title;
  final String? subtitle;
  final Widget action;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final copy = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 3,
      children: [
        label(title, medium: true, lines: null, size: PrismSize.secondary),
        if (subtitle != null) label(subtitle!, color: t.ink2, lines: null, size: PrismSize.caption),
      ],
    );
    return Container(
      decoration: BoxDecoration(color: t.subtle, borderRadius: BorderRadius.circular(9)),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: LayoutBuilder(
        builder: (context, box) =>
            box.maxWidth < (action is PrismSwitch ? 118 : 190) * context.scale
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [copy, action],
              )
            : Row(
                spacing: 8,
                children: [
                  Expanded(child: copy),
                  action,
                ],
              ),
      ),
    );
  }
}

class SettingsColumns extends StatelessWidget {
  const SettingsColumns(this.left, this.right, {super.key});
  final Widget left, right;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < 678 * context.scale) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [left, right],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Expanded(flex: 11, child: left),
          Expanded(flex: 10, child: right),
        ],
      );
    },
  );
}
