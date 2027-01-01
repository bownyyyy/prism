import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/shell/command_palette.dart';
import 'package:prism_client/shell/desktop_shell.dart';
import 'package:prism_client/shell/history_drawer.dart';
import 'package:prism_client/shell/mobile_shell.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

class AdaptiveShell extends ConsumerStatefulWidget {
  const AdaptiveShell({super.key, required this.uri, required this.child});
  final Uri uri;
  final Widget child;
  @override
  ConsumerState<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends ConsumerState<AdaptiveShell> {
  @override
  void initState() {
    super.initState();
    _capture();
  }

  @override
  void didUpdateWidget(AdaptiveShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.uri != oldWidget.uri) _capture();
  }

  void _capture() {
    if (widget.uri.path != '/capture') return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.uri.path != '/capture') return;
      final dictate = widget.uri.queryParameters['voice'] == '1';
      context.go('/today');
      unawaited(openVoiceSheet(context, autoDictate: dictate));
    });
  }

  Future<void> _back() async {
    if (ref.read(overlayRailProvider)) {
      ref.read(overlayRailProvider.notifier).state = false;
      return;
    }
    final uri = widget.uri;
    if (uri.path == '/graph' && uri.queryParameters.containsKey('id')) {
      navigate(context, ref, uri.previousGraph);
      return;
    }
    if (uri.path == '/assistant' && uri.queryParameters.isNotEmpty) {
      navigate(
        context,
        ref,
        uri.queryParameters['from'] == 'today'
            ? '/today'
            : uri.queryParameters['work'] != null
            ? '/assistant?tab=tasks'
            : '/assistant',
      );
      return;
    }
    if (uri.asking ||
        uri.queryParameters['edit'] == '1' ||
        uri.path.startsWith('/topics/') && uri.queryParameters['ask'] == '1') {
      context.go(uri.path);
      return;
    }
    if (uri.path == '/notes/write' &&
        context.handset &&
        ref.read(captureProvider(DraftKeys.writing(uri.queryParameters['date']))).canSave) {
      if (!await confirmChoice(context, '离开写作？', '草稿会留在本机。下次写笔记时可以继续。', '保留草稿并返回') || !mounted) {
        return;
      }
    }
    if (uri.collectionArea && uri.path != '/collections') {
      if (uri.path == '/extensions' && uri.queryParameters.containsKey('id')) {
        navigate(context, ref, '/extensions');
      } else {
        navigate(context, ref, '/collections');
      }
    } else if (uri.path.startsWith('/notes/') ||
        (context.handset ? uri.path == '/graph' : uri.path == '/collections')) {
      navigate(context, ref, '/notes');
    } else if (uri.path == '/settings') {
      navigate(context, ref, ref.read(returnPathProvider));
    } else if (uri.toString() != '/today') {
      navigate(context, ref, '/today');
    } else {
      dismissEditor();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mobile = context.handset;
    final window = mobile ? null : ref.watch(platformProvider).window;
    final overlay = ref.watch(overlayRailProvider);
    final focused = widget.uri.asking && context.wide;
    void go(String path) => navigate(context, ref, path);
    void rail() {
      if (focused) {
        context.go(widget.uri.path);
        return;
      }
      toggleRail(context, ref);
    }

    SingleActivator ctrl(LogicalKeyboardKey key) =>
        SingleActivator(key, control: true, includeRepeats: false);
    return PopScope(
      canPop: widget.uri.toString() == '/today' && !overlay,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_back());
      },
      child: CallbackShortcuts(
        bindings: {
          ctrl(LogicalKeyboardKey.keyK): () => unawaited(openPalette(context)),
          ctrl(LogicalKeyboardKey.keyH): () => unawaited(openHistory(context)),
          ctrl(LogicalKeyboardKey.keyN): () => go('/notes/write'),
          ctrl(LogicalKeyboardKey.keyJ): () => go('/assistant'),
          ctrl(LogicalKeyboardKey.keyB): rail,
          ctrl(LogicalKeyboardKey.digit1): () => go('/today'),
          ctrl(LogicalKeyboardKey.digit2): () => go('/notes'),
          ctrl(LogicalKeyboardKey.digit3): () => go('/graph'),
          ctrl(LogicalKeyboardKey.digit4): () => go('/assistant'),
          ctrl(LogicalKeyboardKey.comma): () => go('/settings'),
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): () =>
              unawaited(_back()),
        },
        child: FocusScope(
          autofocus: true,
          child: Scaffold(
            // Keep the original MediaQuery below Scaffold so that the dock
            // and composer see the same keyboard geometry as the shell.
            resizeToAvoidBottomInset: !mobile,
            backgroundColor: mobile ? context.prism.pane : context.prism.shell,
            body: mobile
                ? Padding(
                    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
                    child: MobileShell(uri: widget.uri, child: widget.child),
                  )
                : SafeArea(
                    child: PrismWindowChrome(
                      controls: const WindowControls(),
                      startDrag: window == null ? null : () => unawaited(window.startDrag()),
                      toggleMaximize: window == null
                          ? null
                          : () => unawaited(window.toggleMaximize()),
                      child: DesktopShell(uri: widget.uri, toggle: rail, child: widget.child),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
