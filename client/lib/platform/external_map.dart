import 'dart:io';

import 'package:flutter/services.dart';
import 'package:url_launcher_windows/url_launcher_windows.dart';

/// Accept coordinates only, never an untrusted URI or an external URL.
/// Called exclusively from the confirmed "在地图中查看" action.
Future<bool> openSystemMap(double latitude, double longitude) async {
  if (!latitude.isFinite || !longitude.isFinite || latitude.abs() > 90 || longitude.abs() > 180) {
    return false;
  }
  final lat = latitude.toStringAsFixed(6), lng = longitude.toStringAsFixed(6);
  try {
    if (Platform.isAndroid) {
      return await const MethodChannel(
            'app.prism.next/android',
          ).invokeMethod<bool>('maps.open', {'latitude': latitude, 'longitude': longitude}) ??
          false;
    }
    if (Platform.isWindows) {
      return await UrlLauncherWindows().launch(
        'bingmaps:?cp=${lat}_$lng&lvl=16',
        useSafariVC: false,
        useWebView: false,
        enableJavaScript: false,
        enableDomStorage: false,
        universalLinksOnly: false,
        headers: const {},
      );
    }
  } on Exception {
    return false;
  }
  return false;
}
