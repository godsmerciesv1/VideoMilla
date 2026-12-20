import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/services/sound_service.dart';

@immutable
class SoundView {
  const SoundView({
    this.choice = const SoundChoice(),
    this.tracks = const <SoundTrack>[],
    this.libraryLoaded = false,
    this.downloading = const <String, double>{},
    this.cached = const <String>{},
    this.previewRef,
    this.error,
  });

  final SoundChoice choice;
  final List<SoundTrack> tracks;
  final bool libraryLoaded;

  /// Track id to download progress (0 to 1).
  final Map<String, double> downloading;

  /// Track ids already on the device (they work offline).
  final Set<String> cached;

  /// The media reference of the track being previewed. The screen plays it.
  final String? previewRef;
  final AppError? error;

  SoundView copyWith({
    SoundChoice? choice,
    List<SoundTrack>? tracks,
    bool? libraryLoaded,
    Map<String, double>? downloading,
    Set<String>? cached,
    String? previewRef,
    bool clearPreview = false,
    AppError? error,
    bool clearError = false,
  }) =>
      SoundView(
        choice: choice ?? this.choice,
        tracks: tracks ?? this.tracks,
        libraryLoaded: libraryLoaded ?? this.libraryLoaded,
        downloading: downloading ?? this.downloading,
        cached: cached ?? this.cached,
        previewRef: clearPreview ? null : (previewRef ?? this.previewRef),
        error: clearError ? null : (error ?? this.error),
      );
}

/// Background sound: none, a library track or the person's own file (blueprint F307). It is chosen at the
/// Render step and costs nothing. The person's file is read on the device and never uploaded.
class SoundProvider {
  SoundProvider(this._service);

  final SoundService _service;
  final ValueNotifier<SoundView> view = ValueNotifier<SoundView>(const SoundView());

  SoundChoice get choice => view.value.choice;

  Future<void> loadLibrary() async {
    try {
      final tracks = await _service.library();
      final cached = <String>{};
      for (final t in tracks) {
        if (await _service.cachedPath(t.id) != null) cached.add(t.id);
      }
      view.value = view.value.copyWith(tracks: tracks, libraryLoaded: true, cached: cached);
    } on Object {
      view.value = view.value.copyWith(libraryLoaded: true);
    }
  }

  void chooseNone() => view.value = view.value.copyWith(choice: const SoundChoice(), clearPreview: true);

  /// Downloads the track on first use, then makes it the choice. Returns whether the choice was made.
  Future<bool> chooseTrack(String id) async {
    final ref = await _download(id);
    if (ref == null) return false;
    view.value = view.value.copyWith(
      choice: SoundChoice(source: SoundSource.library, trackId: id, volume: choice.volume, fadeMs: choice.fadeMs),
    );
    return true;
  }

  /// Fetches a track so the screen can play it before it is chosen.
  Future<bool> preview(String id) async {
    final ref = await _download(id);
    if (ref == null) return false;
    view.value = view.value.copyWith(previewRef: ref);
    return true;
  }

  Future<String?> _download(String id) async {
    if (view.value.downloading.containsKey(id)) return null;
    view.value = view.value.copyWith(downloading: <String, double>{...view.value.downloading, id: 0}, clearError: true);
    try {
      final ref = await _service.fetchTrack(id, onProgress: (p) {
        view.value = view.value.copyWith(downloading: <String, double>{...view.value.downloading, id: p.clamp(0.0, 1.0).toDouble()});
      });
      view.value = view.value.copyWith(
        downloading: Map<String, double>.of(view.value.downloading)..remove(id),
        cached: <String>{...view.value.cached, id},
      );
      return ref;
    } on AppError catch (e) {
      view.value = view.value.copyWith(downloading: Map<String, double>.of(view.value.downloading)..remove(id), error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(downloading: Map<String, double>.of(view.value.downloading)..remove(id), error: AppError.offline(detail: '$e'));
    }
    return null;
  }

  /// The person's own audio file. Null if they cancelled or it could not be read.
  Future<bool> chooseUserFile() async {
    try {
      final ref = await _service.pickUserFile();
      if (ref == null) return false;
      view.value = view.value.copyWith(
        choice: SoundChoice(source: SoundSource.user, userPath: ref, volume: choice.volume, fadeMs: choice.fadeMs),
        clearPreview: true,
        clearError: true,
      );
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  /// 0 to 100. Default 20, under the narration.
  void setVolume(int volume) => view.value = view.value.copyWith(choice: choice.copyWith(volume: volume));

  void dispose() => view.dispose();
}
