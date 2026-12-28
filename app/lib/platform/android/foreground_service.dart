import 'dart:async';

import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/platform/android/render_bridge.dart';

/// Keeps rendering alive in the background (blueprint F137): starts and stops the Android foreground service
/// through the bridge, and passes on the Android 15 timeout. The service itself is Kotlin (`RenderForegroundService`).
class ForegroundServiceHost implements RenderHost {
  @override
  Future<void> moveToBackground() => _bridge.moveToBackground();

  ForegroundServiceHost(this._bridge, {this.texts});

  final RenderBridge _bridge;

  /// The notification wording in the current language (the app wires this to its localized strings). English when unset.
  final RenderTexts Function()? texts;

  @override
  Future<void> keepAlive() => _bridge.startService(texts: texts?.call() ?? const RenderTexts());

  @override
  Future<void> release() => _bridge.stopService();

  @override
  Stream<void> get timeouts => _bridge.events.where((e) => e is RenderTimeout).map<void>((_) {});
}
