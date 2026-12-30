import 'dart:async';
import 'dart:ui';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/app.dart';
import 'package:prism_client/background/widget_sync_entry.dart';
import 'package:prism_client/core/logger.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/state/native_sync.dart';
import 'package:prism_client/state/session.dart';

Future<void> main(List<String> args) => launchClient(args);

@pragma('vm:entry-point')
Future<void> widgetBackgroundSyncMain() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final host = AndroidHost();
  var success = false;
  try {
    await runWidgetBackgroundSync(
      host,
      appearance: (prefs) => widgetAppearance(
        Preferences.fromJson(prefs),
        binding.platformDispatcher.platformBrightness,
      ),
    );
    success = true;
  } catch (_) {
    // WorkManager can retry. Never send exception text across this boundary.
  } finally {
    await host.channel.invokeMethod<void>('widget.syncComplete', success);
  }
}

Future<void> launchClient(List<String> args, {List<ProviderObserver>? observers}) async {
  final startup = Stopwatch()..start();
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final logger = PrismLogger();
  FlutterError.onError = (details) {
    logger.record(PrismEvent.frameworkError, error: details.exception);
    // Keep the developer's source location while never forwarding exception
    // text, diagnostic context or the potentially private widget tree.
    if (kDebugMode) {
      FlutterError.presentError(
        FlutterErrorDetails(
          exception: FlutterError('Prism UI error (details redacted)'),
          stack: details.stack,
        ),
      );
    }
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    logger.record(PrismEvent.platformError, error: error);
    return true;
  };
  ErrorWidget.builder = (_) {
    final t = PrismTokens.forBrightness(binding.platformDispatcher.platformBrightness);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: t.pane,
        child: Center(
          child: Text('暂时无法显示，请重新打开', style: PrismTypography.body.copyWith(color: t.ink2)),
        ),
      ),
    );
  };
  binding.addPostFrameCallback((_) {
    startup.stop();
    logger.record(PrismEvent.firstFrame, elapsed: startup.elapsed);
  });
  final i = args.indexOf('--qa');
  final profile = i < 0
      ? null
      : i + 1 < args.length && !args[i + 1].startsWith('--')
      ? args[i + 1]
      : PrismIds.operationId().substring(3);
  final legacy = args.indexOf('--legacy-vault');
  final host = ClientHost(
    qa: profile,
    legacyVault: profile != null && legacy >= 0 && legacy + 1 < args.length
        ? args[legacy + 1]
        : null,
    benchmark: args.contains('--benchmark'),
  );
  if (host is WindowsHost && host.qa != null && host.benchmark) {
    // Release verification only. Capture numeric engine timings with no
    // screenshot, route, editor contents or query text in the trace.
    final directory = host.privateDirectory();
    var queue = Future<void>.value();
    binding.addTimingsCallback((frames) {
      final data = frames
          .map(
            (frame) => [
              frame.timestampInMicroseconds(FramePhase.buildStart),
              frame.buildDuration.inMicroseconds,
              frame.rasterDuration.inMicroseconds,
              frame.totalSpan.inMicroseconds,
              frame.timestampInMicroseconds(FramePhase.rasterFinish),
              frame.timestampInMicroseconds(FramePhase.vsyncStart),
              frame.frameNumber,
            ].join(','),
          )
          .join('\n');
      queue = queue
          .then((_) async {
            final root = await directory;
            await File('$root/frames.csv').writeAsString('$data\n', mode: FileMode.append);
          })
          .catchError((Object _) {});
      unawaited(queue);
    });
  }
  if (Platform.isAndroid) {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  final container = ProviderContainer(
    observers: observers,
    overrides: [
      platformProvider.overrideWithValue(host),
      if (args.contains('--capture') || args.contains('--voice'))
        initialPathProvider.overrideWithValue(
          args.contains('--voice') ? '/capture?voice=1' : '/capture',
        ),
    ],
  );
  // Queue vault I/O now, before the platform thread starts creating the
  // first rendering surface. The UI watches this same provider, including
  // its error/retry and disposal paths. Never construct a second worker.
  container.read(bootProvider);
  runApp(_ClientScope(container));
}

class _ClientScope extends StatefulWidget {
  const _ClientScope(this.container);
  final ProviderContainer container;

  @override
  State<_ClientScope> createState() => _ClientScopeState();
}

class _ClientScopeState extends State<_ClientScope> {
  @override
  Widget build(BuildContext context) =>
      UncontrolledProviderScope(container: widget.container, child: const PrismApp());

  @override
  void dispose() {
    widget.container.dispose();
    super.dispose();
  }
}
