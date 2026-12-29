import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show FlexParentData, RenderFlex;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_pane.dart';
import 'package:prism_client/design_system/components/prism_pull_refresh.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_layout.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';
import 'package:prism_client/shell/interactive_sheet.dart' show sheetDialog;
import 'package:prism_client/state/session.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/platform/client_host.dart';

export 'package:prism_client/design_system/components/prism_buttons.dart';
export 'package:prism_client/design_system/components/prism_card.dart';
export 'package:prism_client/design_system/components/prism_chips.dart';
export 'package:prism_client/design_system/components/prism_editor_target.dart';
export 'package:prism_client/design_system/components/prism_page_header.dart';
export 'package:prism_client/design_system/components/prism_pickers.dart';
export 'package:prism_client/design_system/components/prism_search_bar.dart';
export 'package:prism_client/design_system/components/prism_sheets.dart';
export 'package:prism_client/design_system/prism_icons.dart';
export 'package:prism_client/design_system/prism_layout.dart';
export 'package:prism_client/design_system/prism_motion.dart';
export 'package:prism_client/design_system/prism_tokens.dart';
export 'package:prism_client/design_system/prism_typography.dart';
export 'package:prism_client/shell/interactive_sheet.dart'
    show sheetDialog, showPrismActionSheet, showPrismModalSheet, pickPrismDate, pickPrismTime;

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

void notice(
  BuildContext context,
  String text, {
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 3),
}) {
  if (!context.mounted) return;
  final t = context.prism;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final side = math.max(18.0, (context.screenWidth - 360) / 2);
  final media = MediaQuery.of(context);
  // On detail routes the last form action now occupies the old dock area.
  // Leave it tappable while the previous save confirmation is still visible.
  final clearance = context.handset
      ? math.min(media.size.height * .65, media.viewInsets.bottom + 74)
      : 10.0;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        duration: duration,
        // Flutter keeps action snacks open indefinitely by default. Honor
        // the caller's timeout unless the user needs accessible navigation.
        persist: onAction != null && actionLabel != null && media.accessibleNavigation,
        backgroundColor: t.primary,
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: EdgeInsets.fromLTRB(side, 4, side, clearance),
        content: label(text, color: t.onPrimary, lines: null),
        action: actionLabel == null || onAction == null
            ? null
            : SnackBarAction(label: actionLabel, textColor: t.onPrimary, onPressed: onAction),
      ),
      snackBarAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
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

class Segments extends StatefulWidget {
  const Segments({
    super.key,
    required this.items,
    required this.index,
    required this.onSelect,
    this.expand = false,
    this.scrollable = false,
    this.fontSize = PrismSize.label,
    this.inverse = false,
  });
  final List<String> items;
  final int index;
  final ValueChanged<int> onSelect;
  final bool expand, scrollable, inverse;
  final PrismSize fontSize;

  @override
  State<Segments> createState() => _SegmentsState();
}

class _SegmentsState extends State<Segments> {
  final _track = GlobalKey();
  final _scroll = ScrollController(keepScrollOffset: false);
  int get _selection => widget.items.isEmpty || widget.index == -1
      ? -1
      : widget.index.clamp(0, widget.items.length - 1);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // Only scroll this track. Scrollable.ensureVisible would move an enclosing
  // settings page or sheet as well, even when the tab was already visible.
  void _reveal(Duration _) {
    if (!mounted || _selection < 0 || !_scroll.hasClients) return;
    final row = _track.currentContext?.findRenderObject();
    if (row is! _SegmentFlex || !row.hasSize || _selection >= row.childCount) return;
    final tab = row.tabAt(_selection);
    final bounds = row.bounds(tab);
    final position = _scroll.position;
    if (!position.hasContentDimensions || position.maxScrollExtent <= 0) return;
    final start = position.axisDirection == AxisDirection.left
        ? row.size.width - bounds.right
        : bounds.left;
    if (start >= position.pixels &&
        start + bounds.width <= position.pixels + position.viewportDimension) {
      return;
    }
    unawaited(
      position.ensureVisible(
        tab,
        alignment: .5,
        duration: PrismMotion.duration(context, PrismMotion.selection),
        curve: PrismMotion.ease,
      ),
    );
  }

  bool _fits(BuildContext context, double width) {
    final cell = (width - 3 * (widget.items.length - 1)) / widget.items.length;
    if (context.handset && cell < 44) return false;
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    final style = PrismTypography.ui(widget.fontSize.sp, weight: FontWeight.w600, height: 1.25);
    try {
      return widget.items.every((title) {
        painter.text = TextSpan(text: title, style: style);
        painter.layout();
        return painter.width + 6 <= cell;
      });
    } finally {
      painter.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final t = context.prism;
    final mobile = context.handset;
    final index = _selection;
    return Container(
      clipBehavior: mobile || widget.scrollable ? Clip.antiAlias : Clip.none,
      padding: EdgeInsets.symmetric(horizontal: 3, vertical: mobile ? 0 : 3),
      decoration: BoxDecoration(
        color: widget.inverse ? t.pane : t.subtle,
        borderRadius: BorderRadius.circular(9),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // Expanded callers (including Settings) fall back to horizontal
          // scrolling at large font sizes instead of shrinking a hit target.
          final expand =
              widget.expand &&
              !widget.scrollable &&
              box.hasBoundedWidth &&
              _fits(context, box.maxWidth);
          final scroll = !expand && box.hasBoundedWidth;
          Widget tab(int i, double position) {
            final active = i == index;
            final highlight = index == -1 ? 0.0 : (1 - (i - position).abs()).clamp(0.0, 1.0);
            final child = PrismPressable(
              touchTarget: mobile,
              radius: 6,
              selected: active,
              onPressed: () {
                if (i != index && mobile) unawaited(HapticFeedback.selectionClick());
                widget.onSelect(i);
              },
              builder: (context, state) => AnimatedContainer(
                duration: PrismMotion.duration(context, PrismMotion.hover),
                curve: PrismMotion.hoverCurve,
                constraints: BoxConstraints(
                  minHeight: mobile ? 36 : 0,
                  minWidth: mobile ? math.min(44, box.maxWidth) : 0,
                  maxWidth: box.maxWidth,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color:
                      !active &&
                          (state == PrismInteraction.hovered || state == PrismInteraction.pressed)
                      ? t.hover
                      : Colors.transparent,
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: expand ? 3 : 11,
                  vertical: mobile ? 6 : 4,
                ),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: label(
                    widget.items[i],
                    strong: active,
                    medium: true,
                    size: widget.fontSize,
                    color: Color.lerp(t.ink2, widget.inverse ? t.onPrimary : t.ink1, highlight),
                    height: 1.25,
                    align: TextAlign.center,
                  ),
                ),
              ),
            );
            return expand ? Expanded(child: child) : child;
          }

          final row = TweenAnimationBuilder<double>(
            key: ValueKey(index == -1),
            duration: PrismMotion.duration(context, PrismMotion.selection),
            curve: PrismMotion.ease,
            tween: Tween(end: index.toDouble()),
            builder: (context, position, _) => _SegmentRow(
              key: _track,
              position: index == -1 ? -1 : position.clamp(0, widget.items.length - 1).toDouble(),
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              inset: mobile ? 4 : 0,
              thumb: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                color: widget.inverse ? t.primary : t.pane,
                boxShadow: t.paneShadow,
              ),
              children: [for (var i = 0; i < widget.items.length; i++) tab(i, position)],
            ),
          );
          if (!scroll) return row;
          WidgetsBinding.instance.addPostFrameCallback(_reveal);
          return SingleChildScrollView(
            controller: _scroll,
            primary: false,
            scrollDirection: Axis.horizontal,
            child: row,
          );
        },
      ),
    );
  }
}

/// Read the actual row geometry at paint time. Intrinsic-width segments,
/// text scaling and unequal labels don't need a second layout.
class _SegmentRow extends Row {
  const _SegmentRow({
    super.key,
    required this.position,
    required this.thumb,
    required this.inset,
    required super.mainAxisSize,
    required super.children,
  }) : super(spacing: 3);

  final double position;
  final double inset;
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
    renderObject.update(position, thumb, inset);
  }
}

class _SegmentFlex extends RenderFlex {
  double _position = -1;
  double _inset = 0;
  BoxDecoration? _thumb;
  BoxPainter? _painter;

  void update(double position, BoxDecoration thumb, double inset) {
    if (_position == position && _thumb == thumb && _inset == inset) return;
    if (_thumb != thumb) {
      _painter?.dispose();
      _painter = thumb.createBoxPainter();
      _thumb = thumb;
    }
    _position = position;
    _inset = inset;
    markNeedsPaint();
  }

  RenderBox tabAt(int index) {
    var child = firstChild!;
    for (var i = 0; i < index; i++) {
      child = childAfter(child)!;
    }
    return child;
  }

  Rect bounds(RenderBox child) => (child.parentData! as FlexParentData).offset & child.size;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_position >= 0 && _position <= childCount - 1) {
      final child = tabAt(_position.floor());
      final rect = EdgeInsets.symmetric(
        vertical: _inset,
      ).deflateRect(Rect.lerp(bounds(child), bounds(childAfter(child) ?? child), _position % 1)!);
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
