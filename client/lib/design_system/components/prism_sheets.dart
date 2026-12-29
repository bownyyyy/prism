import 'package:flutter/material.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_layout.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

@immutable
class PrismActionItem {
  const PrismActionItem({
    required this.label,
    this.icon,
    required this.onTap,
    this.destructive = false,
    this.selected = false,
    this.trailing,
  });
  final String label;
  final PrismIcons? icon;
  final VoidCallback onTap;
  final bool destructive, selected;
  final String? trailing;
}

class PrismSheetBody extends StatelessWidget {
  const PrismSheetBody({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Material(
      color: t.elevated,
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 12),
              child: Center(
                child: Container(
                  key: const ValueKey('prism-sheet-handle'),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: t.line2, borderRadius: BorderRadius.circular(2)),
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PrismActionList extends StatelessWidget {
  const PrismActionList({super.key, required this.actions, this.title});
  final String? title;
  final List<PrismActionItem> actions;
  @override
  Widget build(BuildContext sheet) {
    final t = sheet.prism;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
            child: Semantics(
              header: true,
              child: Text(title!, style: PrismTypography.cardTitle.copyWith(color: t.ink1)),
            ),
          ),
        for (final action in actions)
          PrismPressable(
            onPressed: () {
              if (ModalRoute.isCurrentOf(sheet) == true) Navigator.pop(sheet, action);
            },
            radius: 10,
            selected: action.selected,
            touchTarget: false,
            builder: (context, state) => Container(
              constraints: const BoxConstraints(minHeight: 48),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: state == PrismInteraction.pressed || state == PrismInteraction.hovered
                    ? t.hover
                    : action.selected
                    ? t.subtle
                    : null,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: _ActionRow(action),
            ),
          ),
      ],
    );
  }
}

Future<PrismActionItem?> showPrismActionMenu(
  BuildContext context, {
  String? title,
  required List<PrismActionItem> actions,
  Offset? anchor,
}) {
  final t = context.prism;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final origin = context.findRenderObject();
  final point =
      anchor ??
      (origin is RenderBox && origin.hasSize
          ? origin.localToGlobal(origin.size.bottomLeft(Offset.zero))
          : overlay.localToGlobal(overlay.size.center(Offset.zero)));
  final local = overlay.globalToLocal(point);
  return showMenu<PrismActionItem>(
    context: context,
    position: RelativeRect.fromSize(Rect.fromLTWH(local.dx, local.dy, 1, 1), overlay.size),
    color: t.elevated,
    surfaceTintColor: Colors.transparent,
    shadowColor: t.line2,
    elevation: 4,
    popUpAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(duration: PrismMotion.dialog, curve: PrismMotion.ease),
    menuPadding: const EdgeInsets.symmetric(vertical: 5),
    shape: RoundedRectangleBorder(side: context.edge, borderRadius: BorderRadius.circular(12)),
    items: [
      if (title != null)
        PopupMenuItem<PrismActionItem>(
          enabled: false,
          height: 32,
          child: Text(title, style: PrismTypography.caption.copyWith(color: t.ink2)),
        ),
      for (final action in actions)
        PopupMenuItem<PrismActionItem>(value: action, height: 36, child: _ActionRow(action)),
    ],
  );
}

class _ActionRow extends StatelessWidget {
  const _ActionRow(this.item);
  final PrismActionItem item;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final color = item.destructive
        ? t.sigErr
        : item.selected
        ? t.accentInk
        : t.ink1;
    return Row(
      spacing: 10,
      children: [
        if (item.icon != null) PrismIcon(item.icon!, size: context.handset ? 19 : 16, color: color),
        Expanded(
          child: Text(
            item.label,
            style: PrismTypography.ui(
              context.handset ? PrismSize.body.sp : PrismSize.label.sp,
              color: color,
              weight: item.selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
        if (item.trailing != null)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: context.handset ? context.screenWidth * .32 : 100,
            ),
            child: Text(
              item.trailing!,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PrismTypography.caption.copyWith(color: item.destructive ? color : t.ink3),
            ),
          ),
        if (item.selected) PrismIcon(PrismIcons.check, color: color),
      ],
    );
  }
}
