import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

bool hasAttachments(PrismObject item) =>
    item.deferred != null ||
    item.data.containsKey('photo') ||
    item.data.list<Object?>('photos').isNotEmpty ||
    item.data.list<Object?>('files').isNotEmpty;

class CaptureDrop extends ConsumerStatefulWidget {
  const CaptureDrop({super.key, required this.child, required this.draft});
  final Widget child;
  final CaptureController draft;
  @override
  ConsumerState<CaptureDrop> createState() => _CaptureDropState();
}

class _CaptureDropState extends ConsumerState<CaptureDrop> {
  bool _over = false;
  @override
  Widget build(BuildContext context) {
    if (!context.windows || ref.watch(platformProvider).window is! ClientWindow) {
      return widget.child;
    }
    return DropTarget(
      enable: ModalRoute.isCurrentOf(context) ?? true,
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (event) {
        setState(() => _over = false);
        if (Navigator.of(context, rootNavigator: true).canPop()) return;
        unawaited(
          attempt(context, () => widget.draft.attach(paths: event.files.map((f) => f.path))),
        );
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: _over ? Border.all(color: context.prism.accent, width: 2) : null,
        ),
        child: widget.child,
      ),
    );
  }
}

class PhotoThumb extends ConsumerWidget {
  const PhotoThumb(
    this.id,
    this.version, {
    super.key,
    this.cached = true,
    this.width = 40,
    this.height = 40,
  });
  final String id;
  final int version;
  final bool cached;
  final double width, height;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final content = cached
        ? ref.watch(mediaProvider((id: id, version: version, localOnly: true))).valueOrNull
        : null;
    final image = content?.images.firstOrNull;
    final fallback = ColoredBox(
      color: context.prism.subtle,
      child: Center(child: PrismIcon(PrismIcons.file, color: context.prism.ink3)),
    );
    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: image == null
            ? fallback
            : Image.memory(
                image,
                fit: BoxFit.cover,
                cacheWidth: (width * MediaQuery.devicePixelRatioOf(context) * 1.5).ceil(),
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

class Attachments extends ConsumerStatefulWidget {
  const Attachments(this.item, {super.key, this.compact = false});
  final PrismObject item;
  final bool compact;
  @override
  ConsumerState<Attachments> createState() => _AttachmentsState();
}

class _AttachmentsState extends ConsumerState<Attachments> {
  bool _requested = false;
  @override
  void didUpdateWidget(Attachments oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.item.id != oldWidget.item.id || widget.item.v != oldWidget.item.v) {
      _requested = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    if (!hasAttachments(item)) return const SizedBox.shrink();
    final t = context.prism;
    final deferred = item.deferred;
    if (deferred != null && !_requested) {
      return Align(
        alignment: Alignment.centerLeft,
        child: PrismButton(
          label: '查看附件 · ${deferred.images} 张照片 / ${deferred.files} 个文件',
          leading: PrismIcons.attachment,
          style: PrismButtonStyle.secondary,
          onPressed: () => setState(() => _requested = true),
        ),
      );
    }
    final provider = mediaProvider((id: item.id, version: item.v, localOnly: deferred == null));
    final media = ref.watch(provider);
    if (media.hasError) {
      return Align(
        alignment: Alignment.centerLeft,
        child: PrismButton(
          label: '附件暂时不可用 · 重试',
          style: PrismButtonStyle.secondary,
          onPressed: () => ref.invalidate(provider),
        ),
      );
    }
    final content = media.valueOrNull;
    final height = widget.compact ? 112.0 : 170.0;
    if (content == null) {
      return Container(
        height: height,
        decoration: context.surface(fill: t.subtle),
        child: Center(child: label('读取附件…', color: t.ink3)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final (index, image) in content.images.indexed)
          PrismPressable(
            label: '查看照片 ${index + 1}',
            touchTarget: false,
            onPressed: () => unawaited(_preview(content, index)),
            builder: (context, state) => ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                image,
                fit: BoxFit.cover,
                height: height,
                width: double.infinity,
                cacheWidth: widget.compact ? 640 : 1200,
                errorBuilder: (_, _, _) => Container(
                  height: 56,
                  decoration: context.surface(fill: t.subtle),
                  child: Center(child: label('无法预览这张照片', color: t.ink2)),
                ),
              ),
            ),
          ),
        for (final file in content.files)
          Align(
            alignment: Alignment.centerLeft,
            child: PrismButton(
              label: '另存 ${file.name}',
              style: PrismButtonStyle.secondary,
              leading: PrismIcons.file,
              onPressed: () => unawaited(
                attempt(context, () => ref.read(filesProvider).save(file.name, file.bytes)),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _preview(MediaContents media, int index) async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭预览',
      barrierColor: context.prism.shell.withValues(alpha: .96),
      transitionDuration: PrismMotion.duration(context, PrismMotion.hover),
      pageBuilder: (c, _, _) => Material(
        type: MaterialType.transparency,
        child: SafeArea(
          child: Column(
            children: [
              PrismPageHeader(
                compact: true,
                title: '照片 ${index + 1} / ${media.images.length}',
                actions: [
                  PrismButton(
                    label: '另存照片',
                    style: PrismButtonStyle.secondary,
                    onPressed: () => unawaited(
                      attempt(
                        c,
                        () => ref
                            .read(filesProvider)
                            .save(
                              'Prism-${index + 1}.${_extension(media.images[index])}',
                              media.images[index],
                            ),
                      ),
                    ),
                  ),
                  PrismIconButton(
                    icon: PrismIcons.close,
                    label: '关闭预览',
                    onPressed: () => Navigator.pop(c),
                  ),
                ],
              ),
              Expanded(
                child: InteractiveViewer(
                  maxScale: 8,
                  child: Center(
                    child: Image.memory(
                      media.images[index],
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const NoticeView('无法显示照片'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _extension(List<int> bytes) => switch (bytes.firstOrNull) {
    137 => 'png',
    71 => 'gif',
    82 => 'webp',
    _ => 'jpg',
  };
}
