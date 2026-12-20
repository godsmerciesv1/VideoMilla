import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/voice_option.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/services/voice_service.dart';

@immutable
class VoiceView {
  const VoiceView({
    this.voices = const <VoiceOption>[],
    this.language,
    this.loading = false,
    this.studio = false,
    this.previewingId,
    this.previewRef,
    this.error,
  });

  final List<VoiceOption> voices;
  final String? language;
  final bool loading;

  /// The voice tier: standard (free) or studio (credits).
  final bool studio;
  final String? previewingId;

  /// The media reference of the last preview. The screen plays it.
  final String? previewRef;
  final AppError? error;

  /// The voices of the chosen tier.
  List<VoiceOption> get visible => <VoiceOption>[for (final v in voices) if (v.studio == studio) v];

  VoiceView copyWith({
    List<VoiceOption>? voices,
    String? language,
    bool? loading,
    bool? studio,
    String? previewingId,
    String? previewRef,
    bool clearPreview = false,
    AppError? error,
    bool clearError = false,
  }) =>
      VoiceView(
        voices: voices ?? this.voices,
        language: language ?? this.language,
        loading: loading ?? this.loading,
        studio: studio ?? this.studio,
        previewingId: clearPreview ? null : (previewingId ?? this.previewingId),
        previewRef: clearPreview ? null : (previewRef ?? this.previewRef),
        error: clearError ? null : (error ?? this.error),
      );
}

/// Voices for a language, the narrator choice and free previews (blueprint F157). A character's voice is chosen
/// on the cast screen; a voice chosen for a character never changes mid-video.
class VoiceProvider {
  VoiceProvider(this._voice, this._current, this._flags);

  final VoiceService _voice;
  final CurrentProjectProvider _current;
  final FlagsProvider _flags;
  final ValueNotifier<VoiceView> view = ValueNotifier<VoiceView>(const VoiceView());

  String? get narratorVoiceId => _current.project?.narratorVoiceId;

  Future<void> load(String language) async {
    view.value = view.value.copyWith(loading: true, language: language, clearError: true);
    try {
      final voices = await _voice.voices(language);
      view.value = view.value.copyWith(voices: voices, loading: false);
    } on AppError catch (e) {
      view.value = view.value.copyWith(loading: false, error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(loading: false, error: AppError.offline(detail: '$e'));
    }
  }

  void setStudio(bool studio) => view.value = view.value.copyWith(studio: studio);

  bool setNarrator(String voiceId) => _current.update((p) => p.copyWith(narratorVoiceId: voiceId));

  /// What a studio narration costs for a video of [videoSeconds]: 1 credit per 9 seconds, at least 2. Standard is free.
  int studioCredits(int videoSeconds) {
    final per = _flags.creditCost('studio_voice_per_9s');
    final min = _flags.creditCost('studio_voice_min');
    final units = (videoSeconds / 9).ceil();
    final cost = per * units;
    return cost < min ? min : cost;
  }

  /// A short free sample. Returns whether one is ready to play.
  Future<bool> preview(String voiceId, String text, {required String language}) async {
    VoiceOption? option;
    for (final v in view.value.voices) {
      if (v.id == voiceId) option = v;
    }
    view.value = view.value.copyWith(previewingId: voiceId, clearError: true);
    try {
      final file = await _voice.synthesize(
        text: text,
        voiceId: voiceId,
        language: language,
        studio: option?.studio ?? false,
        key: 'preview:$voiceId:$language',
        preview: true,
      );
      view.value = view.value.copyWith(previewRef: file.path);
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(clearPreview: true, error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(clearPreview: true, error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  void dispose() => view.dispose();
}
