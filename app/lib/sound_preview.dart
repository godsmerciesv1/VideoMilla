import 'package:videomilla/widgets/preview_player.dart';
import 'package:videomilla/widgets/video_preview.dart';

/// Plays one stored sound at a time for the library's preview buttons.
class SoundPreview {
  SoundPreview(this._playable, {PreviewPlayer Function(Uri uri)? createPlayer}) : _create = createPlayer ?? VideoPlayerPreviewPlayer.new;

  final Future<Uri?> Function(String ref) _playable;
  final PreviewPlayer Function(Uri uri) _create;
  PreviewPlayer? _player;
  int _request = 0;

  Future<void> play(String ref) async {
    await stop();
    final request = _request;
    try {
      final uri = await _playable(ref);
      if (uri == null || request != _request) return;
      final player = _create(uri);
      _player = player;
      await player.initialize();
      if (request == _request) await player.play();
    } on Object {
      // A preview that cannot play is not worth interrupting the person for.
    }
  }

  Future<void> stop() async {
    _request++;
    final player = _player;
    _player = null;
    try {
      await player?.dispose();
    } on Object {
      // Already released.
    }
  }
}
