import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

/// What the preview needs to know about a playing video.
@immutable
class PreviewState {
  const PreviewState({this.initialized = false, this.playing = false, this.position = Duration.zero, this.duration = Duration.zero, this.aspectRatio = 9 / 16, this.failed = false});

  final bool initialized;
  final bool playing;
  final Duration position;
  final Duration duration;
  final double aspectRatio;
  final bool failed;
}

/// A video player the preview widget can drive. The real one wraps `video_player`; tests use a fake, because the
/// plugin needs a phone or a browser.
abstract interface class PreviewPlayer {
  ValueListenable<PreviewState> get state;

  Future<void> initialize();

  /// The picture of the video.
  Widget buildView(BuildContext context);

  Future<void> play();

  Future<void> pause();

  Future<void> seekTo(Duration position);

  Future<void> dispose();
}

/// `video_player` behind [PreviewPlayer]. [uri] is a `file:` address on Android and a `blob:` address on the web.
class VideoPlayerPreviewPlayer implements PreviewPlayer {
  VideoPlayerPreviewPlayer(Uri uri) : _controller = VideoPlayerController.networkUrl(uri) {
    _controller.addListener(_sync);
  }

  final VideoPlayerController _controller;
  final ValueNotifier<PreviewState> _state = ValueNotifier<PreviewState>(const PreviewState());

  @override
  ValueListenable<PreviewState> get state => _state;

  void _sync() {
    final v = _controller.value;
    _state.value = PreviewState(
      initialized: v.isInitialized,
      playing: v.isPlaying,
      position: v.position,
      duration: v.duration,
      aspectRatio: v.isInitialized && v.aspectRatio > 0 ? v.aspectRatio : 9 / 16,
      failed: v.hasError,
    );
  }

  @override
  Future<void> initialize() async {
    try {
      await _controller.initialize();
    } on Object {
      _state.value = const PreviewState(failed: true);
    }
    _sync();
  }

  @override
  Widget buildView(BuildContext context) => VideoPlayer(_controller);

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> seekTo(Duration position) => _controller.seekTo(position);

  @override
  Future<void> dispose() async {
    _controller.removeListener(_sync);
    await _controller.dispose();
    _state.dispose();
  }
}
