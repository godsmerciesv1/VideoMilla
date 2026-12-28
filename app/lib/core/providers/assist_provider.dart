import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/services/assist_service.dart';

@immutable
class AssistView {
  const AssistView({
    this.busy = false,
    this.ideas = const <IdeaSuggestion>[],
    this.script,
    this.character,
    this.freeRemaining,
    this.lastCharged = 0,
    this.error,
  });

  final bool busy;
  final List<IdeaSuggestion> ideas;
  final String? script;
  final CharacterProfile? character;

  /// Free helper calls left for this project, as last reported by the server. Null before the first call.
  final int? freeRemaining;

  /// Credits the last call cost.
  final int lastCharged;
  final AppError? error;

  AssistView copyWith({
    bool? busy,
    List<IdeaSuggestion>? ideas,
    String? script,
    CharacterProfile? character,
    int? freeRemaining,
    int? lastCharged,
    AppError? error,
    bool clearError = false,
  }) =>
      AssistView(
        busy: busy ?? this.busy,
        ideas: ideas ?? this.ideas,
        script: script ?? this.script,
        character: character ?? this.character,
        freeRemaining: freeRemaining ?? this.freeRemaining,
        lastCharged: lastCharged ?? this.lastCharged,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Idea brainstorm, script improver and character builder (blueprint F165). The first three calls per project are
/// free (shared with Analyze); the screen confirms the price before a call that costs credits.
class AssistProvider {
  AssistProvider(this._service, this._current, {String Function()? newId}) : _newId = newId ?? (() => const Uuid().v4());

  final AssistService _service;
  final CurrentProjectProvider _current;
  final String Function() _newId;
  final ValueNotifier<AssistView> view = ValueNotifier<AssistView>(const AssistView());

  Future<T?> _run<T>(Future<AssistResult<T>> Function(Project p, String key) call, AssistView Function(AssistView v, T value) apply) async {
    final p = _current.project;
    if (p == null || view.value.busy) return null;
    view.value = view.value.copyWith(busy: true, clearError: true);
    try {
      final r = await call(p, 'assist:${_newId()}');
      final next = apply(view.value, r.value);
      view.value = next.copyWith(busy: false, lastCharged: r.charged, freeRemaining: r.freeRemaining);
      return r.value;
    } on AppError catch (e) {
      view.value = view.value.copyWith(busy: false, error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(busy: false, error: AppError.offline(detail: '$e'));
    }
    return null;
  }

  Future<List<IdeaSuggestion>?> brainstorm({Brief? brief}) => _run<List<IdeaSuggestion>>(
        (p, key) => _service.ideas(brief ?? p.brief, language: p.contentLanguage, projectId: p.id, key: key),
        (v, ideas) => v.copyWith(ideas: ideas),
      );

  Future<String?> improve(ScriptImprovement mode, {String? tone}) => _run<String>(
        (p, key) => _service.improveScript(
          script: p.scriptText,
          mode: mode,
          language: p.contentLanguage,
          projectId: p.id,
          key: key,
          targetLengthS: mode == ScriptImprovement.fitLength ? p.targetLengthS : null,
          tone: tone,
        ),
        (v, script) => v.copyWith(script: script),
      );

  Future<CharacterProfile?> buildCharacter(String sentence) => _run<CharacterProfile>(
        (p, key) => _service.buildCharacter(sentence, language: p.contentLanguage, styleId: p.styleId, projectId: p.id, key: key),
        (v, c) => v.copyWith(character: c),
      );

  /// Image mode (blueprint 5.1): the rights warning, then the picture is shrunk and a script written from it
  /// becomes the project's script. Returns null when stopped or refused. The picture is not kept.
  Future<String?> draftFromPicture(
    Uint8List raw, {
    required Future<Uint8List> Function(Uint8List raw) prepare,
    required Future<bool> Function() confirmRights,
  }) async {
    if (!await confirmRights()) return null;
    final script = await _run<String>(
      (p, key) async => _service.scriptFromPicture(image: await prepare(raw), language: p.contentLanguage, projectId: p.id, key: key, targetLengthS: p.targetLengthS),
      (v, text) => v.copyWith(script: text),
    );
    if (script != null) useScript(script);
    return script;
  }

  /// Puts an accepted improved script into the project.
  bool useScript(String script) => _current.update((p) => p.copyWith(scriptText: script));

  void clear() => view.value = AssistView(freeRemaining: view.value.freeRemaining);

  void dispose() => view.dispose();
}
