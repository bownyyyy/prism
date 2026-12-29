import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/features/assistant/conversation_list.dart';
import 'package:prism_client/shell/interactive_sheet.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';

Future<void> openHistory(BuildContext context) async {
  final router = GoRouter.of(context);
  if (context.handset) dismissEditor();
  final path = await Navigator.of(context, rootNavigator: true).push(
    PrismSheetRoute<String>(
      context: context,
      label: '关闭历史会话',
      axis: Axis.horizontal,
      scrim: context.prism.ink1.withValues(alpha: .1),
      child: const HistoryDrawer(),
    ),
  );
  if (path != null) router.go(path);
}

class HistoryDrawer extends StatelessWidget {
  const HistoryDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final uri = GoRouter.of(context).routeInformationProvider.value.uri;
    final selected = uri.path == '/assistant' ? uri.queryParameters['chat'] : null;
    void back() => Navigator.pop(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyH, control: true, includeRepeats: false): back,
        const SingleActivator(LogicalKeyboardKey.escape): back,
      },
      child: Focus(
        autofocus: true,
        child: SafeArea(
          child: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: math.min(414, context.screenWidth),
              child: PrismSheetSurface(
                child: Container(
                  key: const ValueKey('history-surface'),
                  margin: const EdgeInsets.all(8),
                  clipBehavior: Clip.antiAlias,
                  decoration: context.surface(radius: 14, stroke: t.line2, shadow: t.floatShadow),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      children: [
                        PaneBar(
                          title: label('历史会话', strong: true, size: PrismSize.body),
                          height: 48,
                          children: [
                            PrismIconButton(
                              icon: PrismIcons.close,
                              label: '关闭历史会话',
                              onPressed: back,
                            ),
                          ],
                        ),
                        Expanded(
                          child: ConversationList(
                            selectedId: selected,
                            onRemoved: (id) {
                              if (id == selected) Navigator.pop(context, '/assistant');
                            },
                            open: (row) => Navigator.pop(
                              context,
                              chatPath(row.id, message: row.matchedMessageId),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
