import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

/// A row may unmount as soon as the worker publishes the new projection.
/// Keep undo attached to the navigator, independent of the row and route.
void undoNotice(BuildContext host, String message, Future<void> Function() undo) {
  if (!host.mounted) return;
  notice(
    host,
    message,
    duration: const Duration(seconds: 5),
    actionLabel: '撤销',
    onAction: () => attempt(host, undo),
  );
}

Future<bool> deleteObjects(
  BuildContext context,
  Library library,
  List<ObjectTarget> targets,
  String message,
) async {
  final host = Navigator.of(context).context;
  final result = await attempt(host, () => library.request(SoftDeleteObjects(targets)));
  if (result == null) return false;
  if (host.mounted) {
    undoNotice(host, message, () async {
      if (result.undo.length == 1) {
        final row = result.undo.single;
        await library.request(RestoreDeletedObject(row.id, expected: row.expected));
      } else {
        await library.request(RestoreDeletedObjects(result.undo));
      }
    });
  }
  return true;
}

Future<void> copyText(BuildContext context, String text) async {
  await attempt(context, () async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) notice(context, '已复制');
  });
}

class AskButton extends StatelessWidget {
  const AskButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return HoverTile(
      touch: true,
      onTap: onPressed,
      radius: 999,
      fill: t.accentSoft,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          const PrismLogo(width: 13),
          label('问 AI', color: onPressed == null ? t.ink3 : t.accentInk, medium: true),
        ],
      ),
    );
  }
}
