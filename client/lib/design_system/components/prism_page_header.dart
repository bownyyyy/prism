import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/prism_layout.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

/// Set [compact] on handset detail pages. An interactive title (for example
/// a date switcher) inherits the same typography as a plain string.
class PrismPageHeader extends StatelessWidget {
  const PrismPageHeader({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.subBar,
    this.window = false,
    this.divider = true,
    this.compact = false,
  }) : assert(title is String || title is Widget);

  final Object title;
  final Widget? leading, subBar;
  final List<Widget> actions;
  final bool window, divider, compact;

  @override
  Widget build(BuildContext context) {
    final mobile = context.handset;
    final style = !mobile
        ? PrismTypography.cardTitle
        : compact
        ? PrismTypography.section
        : PrismTypography.heading;
    final native = window && context.windows && !mobile;
    return DecoratedBox(
      decoration: BoxDecoration(border: divider ? Border(bottom: context.edge) : null),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PaneBar(
            height: mobile ? (compact ? 48 : 52) : 44,
            window: native,
            draggable: native,
            divider: false,
            padding: EdgeInsets.only(left: 16, right: native ? 14 : 16),
            leading: leading,
            title: Semantics(
              header: true,
              child: DefaultTextStyle(
                style: style.copyWith(color: context.prism.ink1),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: title is String ? Text(title as String) : title as Widget,
              ),
            ),
            children: actions,
          ),
          if (subBar != null)
            Padding(padding: EdgeInsets.fromLTRB(16, 2, 16, mobile ? 12 : 10), child: subBar),
        ],
      ),
    );
  }
}

/// Native controls and gestures are supplied by the desktop host. The design
/// system only reserves space for them, independently of the platform bridge.
class PrismWindowChrome extends InheritedWidget {
  const PrismWindowChrome({
    super.key,
    required super.child,
    required this.controls,
    this.startDrag,
    this.toggleMaximize,
  });
  final Widget controls;
  final VoidCallback? startDrag, toggleMaximize;

  @override
  bool updateShouldNotify(PrismWindowChrome oldWidget) =>
      controls != oldWidget.controls ||
      startDrag != oldWidget.startDrag ||
      toggleMaximize != oldWidget.toggleMaximize;
}

/// A trailing command strip can scroll on very narrow or magnified
/// displays. It never squeezes the window buttons or wraps a label.
class PaneBar extends StatelessWidget {
  const PaneBar({
    super.key,
    required this.title,
    this.children = const [],
    this.window = false,
    this.draggable = true,
    this.height = 40,
    this.leading,
    this.divider = true,
    this.padding,
  });
  final Widget title;
  final Widget? leading;
  final List<Widget> children;
  final bool window, divider, draggable;
  final double height;
  final EdgeInsets? padding;
  @override
  Widget build(BuildContext context) {
    final host = context.dependOnInheritedWidgetOfExactType<PrismWindowChrome>();
    final showWindow = window && context.windows && host != null;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: !draggable || host?.startDrag == null ? null : (_) => host?.startDrag?.call(),
      onDoubleTap: draggable ? host?.toggleMaximize : null,
      child: Container(
        constraints: BoxConstraints(minHeight: context.handset ? math.max(46, height) : height),
        padding:
            padding ?? EdgeInsets.only(left: leading == null ? 16 : 6, right: showWindow ? 8 : 12),
        decoration: BoxDecoration(border: divider ? Border(bottom: context.edge) : null),
        child: LayoutBuilder(
          builder: (context, box) {
            final controls = showWindow ? 74.0 : 0.0;
            final leadingLimit = switch (leading) {
              null => 0.0,
              PrismIconButton() => 44.0,
              _ => math.max(44.0, (box.maxWidth - controls) * .38),
            };
            final trailing = math.max(
              48.0,
              box.maxWidth - controls - leadingLimit - math.min(114, box.maxWidth * .27),
            );
            return Row(
              children: [
                if (leading != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: leadingLimit),
                    child: leading,
                  ),
                Expanded(child: title),
                if (children.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: trailing),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      primary: false,
                      child: Row(mainAxisSize: MainAxisSize.min, spacing: 3, children: children),
                    ),
                  ),
                if (showWindow) host.controls,
              ],
            );
          },
        ),
      ),
    );
  }
}
