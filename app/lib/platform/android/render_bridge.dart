import 'dart:async';

import 'package:flutter/services.dart';

/// What the native renderer reports (blueprint F131). Parsed from the event channel's maps.
sealed class RenderEvent {
  const RenderEvent();

  /// Reads one event map, or returns null when it is not a known event (it is then ignored).
  static RenderEvent? parse(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final type = raw['type'];
    switch (type) {
      case 'group':
        return GroupDone(index: _int(raw['index']), path: _str(raw['path']));
      case 'progress':
        return RenderProgressEvent(fraction: _double(raw['fraction']).clamp(0, 1).toDouble(), groupIndex: _int(raw['groupIndex']));
      case 'done':
        return RenderDone(path: _str(raw['path']), durationMs: _int(raw['durationMs']));
      case 'error':
        return RenderErrorEvent(code: _str(raw['code']), message: _str(raw['message']));
      case 'timeout':
        return const RenderTimeout();
    }
    return null;
  }

  static int _int(Object? v) => v is num ? v.toInt() : 0;
  static double _double(Object? v) => v is num ? v.toDouble() : 0;
  static String _str(Object? v) => v is String ? v : '';
}

/// One checkpoint group finished and its intermediate file is saved.
class GroupDone extends RenderEvent {
  const GroupDone({required this.index, required this.path});
  final int index;
  final String path;
}

class RenderProgressEvent extends RenderEvent {
  const RenderProgressEvent({required this.fraction, required this.groupIndex});
  final double fraction;
  final int groupIndex;
}

class RenderDone extends RenderEvent {
  const RenderDone({required this.path, required this.durationMs});
  final String path;
  final int durationMs;
}

class RenderErrorEvent extends RenderEvent {
  const RenderErrorEvent({required this.code, required this.message});
  final String code;
  final String message;
}

/// Android 15 ended the background work. Progress is already checkpointed.
class RenderTimeout extends RenderEvent {
  const RenderTimeout();
}

/// The words the service's notification shows, in the person's language. The brand name is not translated.
class RenderTexts {
  const RenderTexts({this.preparing = 'Getting ready', this.rendering = 'Rendering your video'});
  final String preparing;
  final String rendering;
}

/// The only Dart code that knows the channel names. Everything else uses this interface, so the renderer and the
/// file service can be tested with a fake.
abstract interface class RenderBridge {
  Stream<RenderEvent> get events;

  /// Starts (or resumes) the foreground service that keeps rendering alive.
  Future<void> startService({RenderTexts texts = const RenderTexts()});
  Future<void> stopService();

  /// Starts rendering the spec file; the work continues in the service, and progress arrives on [events].
  Future<void> startRender(String specPath);
  Future<void> cancel();

  Future<void> moveToBackground();

  /// Copies an MP4 into the gallery through MediaStore (no storage permission) and returns its display name.
  Future<String> saveToGallery(String path, String displayName);

  Future<List<String>> supportedAbis();
  Future<int> freeBytes();

  /// Whether the device has a hardware H.264 encoder.
  Future<bool> hasHardwareEncoder();
}

/// The real bridge over a MethodChannel and an EventChannel.
class MethodChannelRenderBridge implements RenderBridge {
  MethodChannelRenderBridge({
    MethodChannel? methods,
    EventChannel? eventChannel,
  })  : _methods = methods ?? const MethodChannel(methodChannelName),
        _events = eventChannel ?? const EventChannel(eventChannelName);

  static const String methodChannelName = 'videomilla/render';
  static const String eventChannelName = 'videomilla/render/progress';

  final MethodChannel _methods;
  final EventChannel _events;

  @override
  late final Stream<RenderEvent> events = _events
      .receiveBroadcastStream()
      .map(RenderEvent.parse)
      .where((e) => e != null)
      .cast<RenderEvent>()
      .asBroadcastStream();

  @override
  Future<void> startService({RenderTexts texts = const RenderTexts()}) =>
      _methods.invokeMethod<void>('startService', <String, Object?>{'preparing': texts.preparing, 'rendering': texts.rendering});

  @override
  Future<void> stopService() => _methods.invokeMethod<void>('stopService');

  @override
  Future<void> startRender(String specPath) => _methods.invokeMethod<void>('startRender', <String, Object?>{'specPath': specPath});

  @override
  Future<void> moveToBackground() => _methods.invokeMethod<void>('moveToBack');

  @override
  Future<void> cancel() => _methods.invokeMethod<void>('cancel');

  @override
  Future<String> saveToGallery(String path, String displayName) async {
    final name = await _methods.invokeMethod<String>('saveToGallery', <String, Object?>{'path': path, 'displayName': displayName});
    return name ?? displayName;
  }

  @override
  Future<List<String>> supportedAbis() async {
    final list = await _methods.invokeListMethod<String>('supportedAbis');
    return list ?? const <String>[];
  }

  @override
  Future<int> freeBytes() async => await _methods.invokeMethod<int>('freeBytes') ?? 0;

  @override
  Future<bool> hasHardwareEncoder() async => await _methods.invokeMethod<bool>('hasHardwareEncoder') ?? false;
}
