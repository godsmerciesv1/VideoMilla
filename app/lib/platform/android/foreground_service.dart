import 'dart:async';

import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/platform/android/render_bridge.dart';

/// Keeps rendering alive in the background (blueprint F137): starts and stops the Android foreground service
/// through the bridge, and passes on the Android 15 timeout. The service itself is Kotlin (`RenderForegroundService`).
class ForegroundServiceHost implements RenderHost {
  ForegroundServiceHost(this._bridge);

  final RenderBridge _bridge;

  @override
  Future<void> keepAlive() => _bridge.startService();

  @override
  Future<void> release() => _bridge.stopService();

  @override
  Stream<void> get timeouts => _bridge.events.where((e) => e is RenderTimeout).map<void>((_) {});
}
