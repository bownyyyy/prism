import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show FlexParentData, RenderFlex;
import 'package:flutter/services.dart' show HapticFeedback, SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_pane.dart';
import 'package:prism_client/design_system/components/prism_pull_refresh.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';
import 'package:prism_client/state/session.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/platform/client_host.dart';

export 'package:prism_client/design_system/components/prism_buttons.dart';
export 'package:prism_client/design_system/components/prism_chips.dart';
export 'package:prism_client/design_system/prism_icons.dart';
export 'package:prism_client/design_system/prism_motion.dart';
export 'package:prism_client/design_system/prism_tokens.dart';
export 'package:prism_client/design_system/prism_typography.dart';

extension ScreenLayout on BuildContext {
  double get screenWidth => MediaQuery.sizeOf(this).width;
  double get scale {
    final size = PrismSize.body.sp;
    return MediaQuery.textScalerOf(this).scale(size) / size;
  }

  bool get handset =>
      screenWidth < 600 &&
      (Theme.of(this).platform == TargetPlatform.android ||
          Theme.of(this).platform == TargetPlatform.iOS ||
          screenWidth < 470);
  bool get narrow => screenWidth < 840;
  bool get wide => screenWidth >= 1180;
  // Android reports partial IME insets during the gesture-bar animation.
  // Layout follows every pixel, but only a real keyboard should hide controls.
  bool get ime =>
      MediaQuery.viewInsetsOf(this).bottom > math.max(48.0, MediaQuery.viewPaddingOf(this).bottom);
  bool get windows => Theme.of(this).platform == TargetPlatform.windows;
  BorderSide get edge => BorderSide(color: prism.line, width: hairline);
  BoxDecoration surface({
    Color? fill,
    Color? stroke,
    double radius = 10,
    List<BoxShadow>? shadow,
  }) => BoxDecoration(
    color: fill ?? prism.elevated,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: stroke ?? prism.line, width: hairline),
    boxShadow: shadow,
  );
}

String two(int n) => n.toString().padLeft(2, '0');
String shortDate(DateTime d) => '${d.year}.${two(d.month)}.${two(d.day)}';
String longDate(DateTime d) => '${d.year} 年 ${d.month} 月 ${d.day} 日';
String isoDate(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
String weekday(DateTime d) => '一二三四五六日'[d.weekday - 1];
DateTime? wall(String? time) => DateTime.tryParse(time ?? '')?.toLocal();

Text label(
  String value, {
  PrismSize size = PrismSize.label,
  Color? color,
  bool strong = false,
  bool medium = false,
  int? lines = 1,
  double height = 1.4,
  TextAlign? align,
  Key? key,
}) => Text(
  value,
  key: key,
  maxLines: lines,
  overflow: lines == null ? null : TextOverflow.ellipsis,
  textAlign: align,
  style: PrismTypography.ui(
    size.sp,
    color: color,
    height: height,
    weight: strong
        ? FontWeight.w600
        : medium
        ? FontWeight.w500
        : FontWeight.w400,
  ),
);

Widget dot(Color color, {double size = 6, Color? halo}) => Container(
  width: size,
  height: size,
  decoration: BoxDecoration(
    color: color,
    shape: BoxShape.circle,
    boxShadow: halo == null ? null : [BoxShadow(color: halo, spreadRadius: 3)],
  ),
);

void notice(BuildContext context, String text) {
  if (!context.mounted) return;
  final t = context.prism;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        backgroundColor: t.primary,
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        width: math.min(360, context.screenWidth - 36),
        content: label(text, color: t.onPrimary, lines: null),
      ),
    );
}

Future<T?> attempt<T>(BuildContext context, Future<T> Function() work) async {
  try {
    return await work();
  } catch (e) {
    if (context.mounted) notice(context, failureText(e));
    return null;
  }
}

class HoverTile extends StatelessWidget {
  const HoverTile({
    super.key,
    required this.child,
    required this.onTap,
    this.active = false,
    this.radius = 9,
    this.padding = EdgeInsets.zero,
    this.fill,
    this.stroke,
    this.hint,
    this.touch = false,
  });
  final Widget child;
  final VoidCallback? onTap;
  final bool active, touch;
  final double radius;
  final EdgeInsetsGeometry padding;
  final Color? fill, stroke;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final tile = PrismPressable(
      touchTarget: touch,
      pressScale: .985,
      onPressed: onTap,
      radius: radius,
      selected: active,
      label: hint,
      builder: (context, state) {
        final base = fill ?? (active ? t.subtle : t.subtle.withValues(alpha: 0));
        final hover = state == PrismInteraction.hovered || state == PrismInteraction.pressed;
        return AnimatedContainer(
          duration: PrismMotion.duration(context, PrismMotion.hover),
          curve: PrismMotion.hoverCurve,
          padding: padding,
          decoration: context.surface(
            fill: base,
            stroke: stroke ?? (active ? t.line : Colors.transparent),
            radius: radius,
          ),
          // Keep translucent hover ink separate from a changing paper fill.
          foregroundDecoration: BoxDecoration(
            color: t.hover.withValues(alpha: hover ? t.hover.a : 0),
            borderRadius: BorderRadius.circular(radius),
          ),
          child: child,
        );
      },
    );
    return hint == null ? tile : Tooltip(message: hint!, excludeFromSemantics: true, child: tile);
  }
}

/// Android Back can hide the IME while the editor still owns primary focus.
/// Let EditableText reattach its client if a read-only interval closed it.
void focusEditor(FocusNode focus) {
  if (!focus.canRequestFocus) return;
  if (!focus.hasFocus) {
    focus.requestFocus();
    return;
  }
  final editor = focus.context?.findAncestorStateOfType<EditableTextState>();
  if (editor != null) {
    editor.requestKeyboard();
  } else if (focus.hasPrimaryFocus && focus.context != null) {
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.show'));
  }
}

/// Extend the field into its surrounding padding. Text selection and buttons
/// inside still win their own taps, and the wrapper never claims a drag.
class EditorTarget extends StatelessWidget {
  const EditorTarget({super.key, required this.focus, required this.child, this.enabled = true});
  final FocusNode focus;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!context.handset) return child;
    return TextFieldTapRegion(
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: enabled ? () => focusEditor(focus) : null,
        child: child,
      ),
    );
  }
}

class Field extends StatelessWidget {
  const Field({
    super.key,
    this.controller,
    this.hint = '',
    this.focus,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.lines = 1,
    this.minLines = 1,
    this.leading,
    this.end,
    this.active = true,
    this.embedded = false,
    this.hide = false,
    this.type,
    this.action,
    this.fill,
    this.style,
    this.contentPadding,
  });
  final TextEditingController? controller;
  final String hint;
  final FocusNode? focus;
  final ValueChanged<String>? onChanged, onSubmitted;
  final bool autofocus, active, hide, embedded;
  final int lines, minLines;
  final Widget? leading, end;
  final TextInputType? type;
  final TextInputAction? action;
  final Color? fill;
  final TextStyle? style;
  final EdgeInsets? contentPadding;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderSide: BorderSide(color: color, width: context.hairline),
      borderRadius: BorderRadius.circular(9),
    );
    final base = style ?? PrismTypography.input.copyWith(color: t.ink1);
    return TextField(
      controller: controller,
      focusNode: focus,
      autofocus: autofocus,
      readOnly: !active,
      canRequestFocus: active,
      obscureText: hide,
      autocorrect: false,
      enableSuggestions: !hide,
      enableIMEPersonalizedLearning: !hide,
      autofillHints: hide ? null : const <String>[],
      keyboardType: type ?? (lines > 1 ? TextInputType.multiline : TextInputType.text),
      textInputAction: action,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      minLines: minLines,
      maxLines: lines,
      style: base,
      cursorColor: t.accent,
      cursorWidth: 1.5,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: fill ?? t.subtle,
        hintText: hint,
        hintStyle: base.copyWith(color: t.ink3),
        hintMaxLines: 1,
        prefixIcon: leading == null
            ? null
            : Padding(padding: const EdgeInsets.only(left: 9, right: 6), child: leading),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
        suffixIcon: end,
        suffixIconConstraints: const BoxConstraints(minHeight: 0, minWidth: 0),
        contentPadding:
            contentPadding ??
            (embedded
                ? const EdgeInsets.symmetric(horizontal: 4, vertical: 4)
                : const EdgeInsets.symmetric(horizontal: 10, vertical: 7)),
        enabledBorder: border(embedded ? Colors.transparent : t.line),
        focusedBorder: border(t.accent),
        border: border(t.line),
      ),
    );
  }
}

class Segments extends StatelessWidget {
  const Segments({
    super.key,
    required this.items,
    required this.index,
    required this.onSelect,
    this.expand = false,
    this.fontSize = PrismSize.label,
    this.inverse = false,
  });
  final List<String> items;
  final int index;
  final ValueChanged<int> onSelect;
  final bool expand, inverse;
  final PrismSize fontSize;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    Widget tab(int i, double position) {
      final active = i == index;
      final highlight = (1 - (i - position).abs()).clamp(0.0, 1.0);
      final child = PrismPressable(
        touchTarget: context.handset,
        radius: 6,
        selected: active,
        onPressed: () {
          if (i != index && context.handset) unawaited(HapticFeedback.selectionClick());
          onSelect(i);
        },
        builder: (context, state) => AnimatedContainer(
          duration: PrismMotion.duration(context, PrismMotion.hover),
          curve: PrismMotion.hoverCurve,
          alignment: expand ? Alignment.center : null,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            color: !active && state == PrismInteraction.hovered ? t.hover : Colors.transparent,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: expand ? 3 : 11,
            vertical: context.handset ? 7 : 4,
          ),
          child: label(
            items[i],
            strong: active,
            medium: true,
            size: fontSize,
            color: Color.lerp(t.ink2, inverse ? t.onPrimary : t.ink1, highlight),
            height: 1.25,
            lines: expand ? null : 1,
            align: TextAlign.center,
          ),
        ),
      );
      return expand ? Expanded(child: child) : child;
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: inverse ? t.pane : t.subtle,
        borderRadius: BorderRadius.circular(9),
      ),
      child: TweenAnimationBuilder<double>(
        duration: PrismMotion.duration(context, PrismMotion.selection),
        curve: PrismMotion.ease,
        tween: Tween(end: index.toDouble()),
        builder: (context, position, _) => _SegmentRow(
          position: position,
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          thumb: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            color: inverse ? t.primary : t.pane,
            boxShadow: t.paneShadow,
          ),
          children: [for (var i = 0; i < items.length; i++) tab(i, position)],
        ),
      ),
    );
  }
}

/// Read the actual row geometry at paint time. Intrinsic-width segments,
/// text scaling and two-line labels don't need a second layout or a GlobalKey.
class _SegmentRow extends Row {
  const _SegmentRow({
    required this.position,
    required this.thumb,
    required super.mainAxisSize,
    required super.children,
  }) : super(spacing: 3);

  final double position;
  final BoxDecoration thumb;

  @override
  RenderFlex createRenderObject(BuildContext context) {
    final row = _SegmentFlex();
    updateRenderObject(context, row);
    return row;
  }

  @override
  void updateRenderObject(BuildContext context, _SegmentFlex renderObject) {
    super.updateRenderObject(context, renderObject);
    renderObject.update(position, thumb);
  }
}

class _SegmentFlex extends RenderFlex {
  double _position = -1;
  BoxDecoration? _thumb;
  BoxPainter? _painter;

  void update(double position, BoxDecoration thumb) {
    if (_position == position && _thumb == thumb) return;
    if (_thumb != thumb) {
      _painter?.dispose();
      _painter = thumb.createBoxPainter();
      _thumb = thumb;
    }
    _position = position;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_position >= 0 && _position <= childCount - 1) {
      Rect bounds(RenderBox child) => (child.parentData! as FlexParentData).offset & child.size;
      var child = firstChild!;
      for (var i = 0; i < _position.floor(); i++) {
        child = childAfter(child)!;
      }
      final rect = Rect.lerp(bounds(child), bounds(childAfter(child) ?? child), _position % 1)!;
      _painter!.paint(context.canvas, offset + rect.topLeft, ImageConfiguration(size: rect.size));
    }
    super.paint(context, offset);
  }

  @override
  void dispose() {
    _painter?.dispose();
    super.dispose();
  }
}

/// Clip a full-sized pane as it enters or leaves. Its controls never need to
/// lay out at a fraction of their minimum width.
class PaneReveal extends StatelessWidget {
  const PaneReveal({super.key, required this.visible, required this.child, this.leading = false});
  final bool visible, leading;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: visible ? 1.0 : 0.0),
    duration: PrismMotion.duration(context, PrismMotion.sidebar),
    curve: PrismMotion.sidebarCurve,
    child: child,
    builder: (context, progress, child) {
      if (!visible && progress == 0) return const SizedBox.shrink();
      return ClipRect(
        clipBehavior: progress == 1 ? Clip.none : Clip.hardEdge,
        child: Align(
          alignment: leading ? Alignment.centerRight : Alignment.centerLeft,
          widthFactor: progress,
          child: IgnorePointer(ignoring: !visible, child: child),
        ),
      );
    },
  );
}

/// A temporary side pane stays mounted through its exit. The transparent
/// portion and the dismissed drawer never intercept the workspace.
class OverlayPane extends StatelessWidget {
  const OverlayPane({
    super.key,
    required this.open,
    required this.onDismiss,
    required this.width,
    required this.child,
    this.leading = false,
  });
  final bool open, leading;
  final VoidCallback onDismiss;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: open ? 1.0 : 0.0),
    duration: PrismMotion.duration(context, PrismMotion.drawer),
    curve: PrismMotion.ease,
    builder: (context, progress, child) {
      if (progress == 0 && !open) return const SizedBox.shrink();
      return IgnorePointer(
        ignoring: !open,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: onDismiss,
                child: ColoredBox(color: context.prism.ink1.withValues(alpha: .1 * progress)),
              ),
            ),
            Positioned(
              left: leading ? 0 : null,
              right: leading ? null : 0,
              top: 0,
              bottom: 0,
              width: width,
              child: FractionalTranslation(
                translation: Offset(leading ? progress - 1 : 1 - progress, 0),
                child: child,
              ),
            ),
          ],
        ),
      );
    },
    child: child,
  );
}

class WorkspacePane extends StatelessWidget {
  const WorkspacePane({super.key, this.header, required this.child});
  final Widget? header;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?header,
        Expanded(child: child),
      ],
    );
    return context.handset
        ? ColoredBox(color: context.prism.pane, child: content)
        : PrismPane(expand: true, child: content);
  }
}

/// A trailing command strip can scroll on very narrow or magnified
/// displays. It never squeezes the window buttons or wraps a label.
class PaneBar extends ConsumerWidget {
  const PaneBar({
    super.key,
    required this.title,
    this.children = const [],
    this.window = false,
    this.height = 40,
    this.leading,
    this.divider = true,
    this.padding,
  });
  final Widget title;
  final Widget? leading;
  final List<Widget> children;
  final bool window, divider;
  final double height;
  final EdgeInsets? padding;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final host = ref.read(platformProvider).window;
    final showWindow = window && context.windows;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: host == null ? null : (_) => unawaited(host.startDrag()),
      onDoubleTap: host == null ? null : () => unawaited(host.toggleMaximize()),
      child: Container(
        constraints: BoxConstraints(minHeight: context.handset ? math.max(46, height) : height),
        padding:
            padding ?? EdgeInsets.only(left: leading == null ? 16 : 6, right: showWindow ? 8 : 12),
        decoration: BoxDecoration(border: divider ? Border(bottom: context.edge) : null),
        child: LayoutBuilder(
          builder: (context, box) {
            final controls = showWindow ? 74.0 : 0.0;
            final trailing = math.max(
              48.0,
              box.maxWidth -
                  controls -
                  (leading == null ? 0 : 44) -
                  math.min(114, box.maxWidth * .27),
            );
            return Row(
              children: [
                ?leading,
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
                if (showWindow) const WindowControls(),
              ],
            );
          },
        ),
      ),
    );
  }
}

class WindowControls extends ConsumerStatefulWidget {
  const WindowControls({super.key});
  @override
  ConsumerState<WindowControls> createState() => _WindowControlsState();
}

class _WindowControlsState extends ConsumerState<WindowControls> {
  final _maximize = GlobalKey();
  @override
  Widget build(BuildContext context) {
    final window = ref.watch(platformProvider).window;
    if (window is ClientWindow) {
      final scale = MediaQuery.devicePixelRatioOf(context);
      // Depend on viewport changes even if the local constraints stay fixed.
      final width = MediaQuery.sizeOf(context).width;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = _maximize.currentContext?.findRenderObject();
        if (!mounted || box is! RenderBox || !box.attached || !box.hasSize) return;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        List<int> physical(Rect r) => [
          for (final n in [r.left, r.top, r.right, r.bottom]) (n * scale).round(),
        ];
        unawaited(
          window.setTitleBarRects(
            physical(rect),
            physical(Rect.fromLTWH(5, 4, math.max(0, width - 10), 3)),
          ),
        );
      });
    }
    Widget control(String tooltip, Widget icon, Future<void> Function()? action) => SizedBox(
      key: tooltip == '最大化或还原' ? _maximize : null,
      width: 22,
      height: 28,
      child: HoverTile(
        hint: tooltip,
        radius: 6,
        onTap: action == null ? null : () => unawaited(attempt(context, action)),
        child: Center(child: icon),
      ),
    );
    final t = context.prism;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 8),
        control('最小化', PrismIcon(PrismIcons.minus, size: 13, color: t.ink3), window?.minimize),
        control(
          '最大化或还原',
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              border: Border.all(color: t.ink3, width: context.hairline),
            ),
          ),
          window?.toggleMaximize,
        ),
        control(
          '关闭窗口',
          PrismIcon(PrismIcons.close, size: 13, color: t.ink3),
          window == null
              ? null
              : () async {
                  // Use the same guarded close path as Alt+F4 and the tray.
                  if (window is ClientWindow) {
                    await window.requestClose();
                    return;
                  }
                  await flushActiveDrafts(ref);
                  await ref.read(libraryProvider).close();
                  await window.close();
                },
        ),
      ],
    );
  }
}

/// Local-only profiles still get a quiet elastic return, with no network
/// request. A paired pull uses the same sync controller as the device panel.
class SyncList extends ConsumerWidget {
  const SyncList({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!context.handset) return child;
    final paired = ref.watch(statusProvider.select((value) => value.valueOrNull?.paired == true));
    return PrismPullRefresh(
      onRefresh: paired ? () => attempt(context, ref.read(syncEngineProvider).refresh) : null,
      child: child,
    );
  }
}

class NoticeView extends StatelessWidget {
  const NoticeView(
    this.title, {
    super.key,
    this.detail,
    this.action,
    this.icon,
    this.pullable = false,
  });
  final bool pullable;
  final String title;
  final String? detail;
  final Widget? action, icon;
  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 9,
        children: [
          ?icon,
          Text(
            title,
            textAlign: TextAlign.center,
            style: PrismTypography.serif(PrismSize.section.sp, color: context.prism.ink2),
          ),
          if (detail != null)
            label(detail!, lines: null, align: TextAlign.center, color: context.prism.ink3),
          ?action,
        ],
      ),
    );
    if (pullable && context.handset) {
      return CustomScrollView(
        primary: false,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [SliverFillRemaining(hasScrollBody: false, child: Center(child: content))],
      );
    }
    return Center(child: SingleChildScrollView(primary: false, child: content));
  }
}

Future<T?> sheetDialog<T>(BuildContext context, Widget child, {double width = 434}) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: context.prism.ink1.withValues(alpha: context.prism.isDark ? .10 : .14),
      transitionDuration: PrismMotion.duration(context, PrismMotion.dialog),
      transitionBuilder: (context, animation, _, child) =>
          PrismMotion.dialogTransition(context, animation, child),
      pageBuilder: (context, _, _) => SafeArea(
        child: Dialog(
          // The shell already follows each frame of the Android IME animation.
          // Dialog consumes its own viewInsets above the shell; don't lag behind.
          insetAnimationDuration: context.handset
              ? Duration.zero
              : PrismMotion.duration(context, const Duration(milliseconds: 100)),
          insetPadding: const EdgeInsets.all(16),
          elevation: 0,
          backgroundColor: Colors.transparent,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: CustomPaint(
              foregroundPainter: context.topLight(15, elevated: true),
              child: Container(
                decoration: context.surface(
                  radius: 15,
                  stroke: context.prism.line2,
                  shadow: context.prism.floatShadow,
                ),
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.all(20),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );

Future<bool> confirmChoice(
  BuildContext context,
  String title,
  String detail,
  String action,
) async =>
    await sheetDialog<bool>(
      context,
      Builder(
        builder: (c) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Text(title, style: PrismTypography.section),
            label(detail, color: c.prism.ink2, size: PrismSize.secondary, lines: null),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                PrismButton(
                  label: '取消',
                  style: PrismButtonStyle.ghost,
                  onPressed: () => Navigator.pop(c, false),
                ),
                PrismButton(label: action, onPressed: () => Navigator.pop(c, true)),
              ],
            ),
          ],
        ),
      ),
    ) ??
    false;

Future<void> contextMenu(
  BuildContext context,
  Offset point,
  Map<String, VoidCallback> items,
) async {
  final t = context.prism;
  final view = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final local = view.globalToLocal(point);
  final id = await showMenu<String>(
    context: context,
    position: RelativeRect.fromSize(Rect.fromLTWH(local.dx, local.dy, 1, 1), view.size),
    color: t.elevated,
    elevation: 4,
    shadowColor: t.line2,
    surfaceTintColor: Colors.transparent,
    menuPadding: const EdgeInsets.symmetric(vertical: 5),
    shape: RoundedRectangleBorder(side: context.edge, borderRadius: BorderRadius.circular(10)),
    items: [
      for (final name in items.keys)
        PopupMenuItem<String>(
          value: name,
          height: context.handset ? 44 : 33,
          child: label(name, size: PrismSize.secondary, color: t.ink1, lines: null),
        ),
    ],
  );
  if (context.mounted && id != null) items[id]?.call();
}
