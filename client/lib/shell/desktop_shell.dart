import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/features/collections/controller.dart';
import 'package:prism_client/features/collections/editors.dart';
import 'package:prism_client/shell/command_palette.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class DesktopShell extends ConsumerWidget {
  const DesktopShell({super.key, required this.uri, required this.toggle, required this.child});
  final Uri uri;
  final VoidCallback toggle;
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final collapsed = ref.watch(preferencesProvider.select((p) => p.collapsed));
    final rail = !context.wide || collapsed || uri.asking;
    final drawer = !context.wide && ref.watch(overlayRailProvider);
    final t = context.prism;
    return Stack(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedContainer(
              key: const ValueKey('sidebar'),
              duration: PrismMotion.duration(context, PrismMotion.sidebar),
              curve: PrismMotion.sidebarCurve,
              width: rail ? PrismGeometry.rail : PrismGeometry.sidebar,
              child: ClipRect(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final compact = box.maxWidth < 130;
                    return _Sidebar(uri: uri, compact: compact, toggle: toggle);
                  },
                ),
              ),
            ),
            Expanded(
              child: Padding(padding: const EdgeInsets.fromLTRB(2, 7, 7, 7), child: child),
            ),
          ],
        ),
        if (!context.wide)
          Positioned.fill(
            child: OverlayPane(
              open: drawer,
              onDismiss: toggle,
              leading: true,
              width: PrismGeometry.sidebar,
              child: DecoratedBox(
                key: const ValueKey('sidebar-drawer'),
                decoration: BoxDecoration(color: t.shell, boxShadow: t.floatShadow),
                child: _Sidebar(uri: uri, compact: false, toggle: toggle),
              ),
            ),
          ),
      ],
    );
  }
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.uri, required this.compact, required this.toggle});
  final Uri uri;
  final bool compact;
  final VoidCallback toggle;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final favorites = ref.watch(
      collectionsProvider(uri.collectionArea).select((s) => s.valueOrNull),
    );
    final need = ref.watch(needCountProvider);
    final bridge = ref.read(platformProvider).window;
    Widget item(Destination d) => _NavTile(
      key: ValueKey('nav-${d.path}'),
      destination: d,
      compact: compact,
      current: uri,
      need: d.path == '/assistant' ? need : 0,
      onTap: () {
        final work = d.path == '/assistant' ? ref.read(questionProvider) : null;
        navigate(context, ref, work == null ? d.path : taskPath(work.id, reply: true));
      },
    );
    final search = HoverTile(
      hint: compact ? '搜索或跳转…  Ctrl K' : null,
      onTap: () => unawaited(openPalette(context)),
      fill: t.pane,
      stroke: t.line,
      padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 9),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 30),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            PrismIcon(PrismIcons.search, size: 13.5, color: t.ink3),
            if (!compact) ...[
              const SizedBox(width: 7),
              Expanded(child: label('搜索或跳转…', color: t.ink3, lines: null)),
              if (context.scale <= 1.15)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: context.surface(fill: t.subtle, radius: 5),
                  child: label(
                    'Ctrl K',
                    size: PrismSize.badge,
                    medium: true,
                    color: t.ink3,
                    height: 1,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
    return Padding(
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 12)
          : const EdgeInsets.fromLTRB(12, 12, 10, 12),
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: bridge == null ? null : (_) => unawaited(bridge.startDrag()),
            onDoubleTap: bridge == null ? null : () => unawaited(bridge.toggleMaximize()),
            child: Container(
              constraints: const BoxConstraints(minHeight: 34),
              padding: compact ? EdgeInsets.zero : const EdgeInsets.only(left: 6, right: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (!compact)
                    const Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FittedBox(fit: BoxFit.scaleDown, child: PrismWordmark()),
                      ),
                    ),
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: PrismIconButton(
                      icon: PrismIcons.sidebar,
                      label: compact ? '展开侧栏' : '折叠侧栏',
                      onPressed: toggle,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          search,
          const SizedBox(height: 12),
          Expanded(
            child: SingleChildScrollView(
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  for (final destination in destinations) item(destination),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    color: t.line,
                    height: context.hairline,
                  ),
                  if (!compact)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 5, 0, 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: PrismPressable(
                              touchTarget: false,
                              onPressed: () => navigate(context, ref, '/collections'),
                              builder: (context, state) => label(
                                '常用集合',
                                strong: true,
                                size: PrismSize.badge,
                                color: state == PrismInteraction.hovered ? t.ink1 : t.ink3,
                              ),
                            ),
                          ),
                          PrismIconButton(
                            icon: PrismIcons.plus,
                            size: 13.5,
                            label: '新建集合',
                            onPressed: () => unawaited(newCollection(context, ref)),
                          ),
                        ],
                      ),
                    ),
                  if (favorites != null)
                    for (final (i, group) in favorites.indexed)
                      _NavTile(
                        key: ValueKey(group.id),
                        destination: (
                          path: collectionPath(group.id),
                          label: group.title,
                          short: group.title,
                          icon: null,
                        ),
                        compact: compact,
                        current: uri,
                        need: 0,
                        marker: collectionColor(t, group.color, i),
                        onTap: () => navigate(context, ref, collectionPath(group.id)),
                      ),
                ],
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(border: Border(top: context.edge)),
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              spacing: 4,
              children: [
                _SyncRow(compact: compact),
                item(settingsDestination),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    super.key,
    required this.destination,
    required this.compact,
    required this.current,
    required this.need,
    required this.onTap,
    this.marker,
  });
  final Destination destination;
  final bool compact;
  final Uri current;
  final int need;
  final VoidCallback onTap;
  final Color? marker;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final active = current.selected(destination.path);
    final duration = PrismMotion.duration(context, PrismMotion.selection);
    final path = destination.path;
    return PrismPressable(
      touchTarget: false,
      onPressed: onTap,
      selected: active,
      radius: 9,
      label: compact ? destination.label : null,
      builder: (context, state) {
        final hover = state == PrismInteraction.hovered || state == PrismInteraction.pressed;
        // Interpolate the visible colors. A straight RGBA tween from translucent
        // ink (hover) to opaque paper crosses a dark grey halfway through.
        final idle = hover ? Color.alphaBlend(t.hover, t.shell) : t.shell;
        return AnimatedContainer(
          duration: duration,
          curve: PrismMotion.ease,
          constraints: const BoxConstraints(minHeight: 36),
          decoration: context.surface(
            radius: 9,
            fill: active ? t.pane : idle,
            stroke: active ? t.line : t.line.withValues(alpha: 0),
            shadow: active ? t.paneShadow : null,
          ),
          child: TweenAnimationBuilder<double>(
            duration: duration,
            curve: PrismMotion.ease,
            tween: Tween(end: active ? 1.0 : 0.0),
            builder: (context, progress, _) {
              final ink = Color.lerp(t.ink2, t.ink1, progress)!;
              return Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(
                    left: compact ? 2 : 3,
                    width: 2.5,
                    height: (compact ? 15 : 17) * (.55 + .45 * progress),
                    child: DecoratedBox(
                      key: ValueKey('accent-$path'),
                      decoration: BoxDecoration(
                        color: t.accent.withValues(alpha: progress),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  Padding(
                    key: ValueKey('content-$path'),
                    padding: compact
                        ? EdgeInsets.only(left: (marker == null ? 11 : 15.5) - context.hairline)
                        : const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Row(
                      spacing: compact ? 0 : 10,
                      children: [
                        if (marker != null)
                          dot(marker!, size: 7)
                        else if (destination.icon == null)
                          const PrismLogo(width: 16)
                        else
                          PrismIcon(destination.icon!, key: ValueKey('icon-$path'), color: ink),
                        Expanded(
                          child: Offstage(
                            offstage: compact,
                            child: Text(
                              destination.label,
                              key: ValueKey('label-$path'),
                              maxLines: marker == null ? null : 2,
                              overflow: marker == null ? null : TextOverflow.ellipsis,
                              style: PrismTypography.navigation.copyWith(
                                color: ink,
                                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                              ),
                            ),
                          ),
                        ),
                        if (need > 0 && !compact)
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 1.5, horizontal: 6),
                            decoration: context.surface(
                              radius: 999,
                              fill: t.sigNeedBg,
                              stroke: t.sigNeedBd,
                            ),
                            child: label(
                              need > 99 ? '99+' : '$need',
                              size: PrismSize.badge,
                              strong: true,
                              color: t.sigNeed,
                              height: 1.1,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (compact && need > 0) Positioned(top: 6, right: 6, child: dot(t.sigNeed)),
                  if (compact)
                    Positioned.fill(
                      child: Tooltip(
                        excludeFromSemantics: true,
                        message: need > 0 ? '${destination.label} · $need 待答' : destination.label,
                        child: const SizedBox.expand(),
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _SyncRow extends ConsumerWidget {
  const _SyncRow({required this.compact});
  final bool compact;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final status = ref.watch(statusProvider).valueOrNull;
    final online = status?.online ?? false;
    final text = switch (status) {
      null => '正在打开本机资料库',
      final s when !s.paired => '本机保存 · 未配对',
      final s when s.pending > 0 => '待同步 ${s.pending} 项',
      final s when s.online => '已同步 · 个人服务器',
      _ => '离线 · 已存本机',
    };
    return HoverTile(
      onTap: () => navigate(context, ref, settingsPath(1)),
      hint: compact ? text : null,
      padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 9, vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          dot(online ? t.sigOk : t.ink3, halo: online ? t.sigOkBg : t.line),
          if (!compact)
            Expanded(
              child: label(text, size: PrismSize.caption, color: t.ink3, lines: 2),
            ),
        ],
      ),
    );
  }
}
