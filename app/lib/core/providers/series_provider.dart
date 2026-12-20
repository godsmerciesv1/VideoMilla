
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/render_plan.dart';
import 'package:videomilla/core/logic/series_compile.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/series.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/providers/render_provider.dart';
import 'package:videomilla/core/services/assist_service.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/render_service.dart';

@immutable
class SeriesView {
  const SeriesView({this.series = const <Series>[], this.busy = false, this.compileFraction, this.compiledPath, this.error});

  final List<Series> series;
  final bool busy;

  /// 0 to 1 while a compile runs; null otherwise.
  final double? compileFraction;
  final String? compiledPath;
  final AppError? error;

  SeriesView copyWith({
    List<Series>? series,
    bool? busy,
    double? compileFraction,
    bool clearCompile = false,
    String? compiledPath,
    AppError? error,
    bool clearError = false,
  }) =>
      SeriesView(
        series: series ?? this.series,
        busy: busy ?? this.busy,
        compileFraction: clearCompile ? null : (compileFraction ?? this.compileFraction),
        compiledPath: compiledPath ?? this.compiledPath,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Series: a saved bible plus linked episodes (blueprint F164). Series live on the device. A new episode inherits
/// the bible, reusing an approved character costs nothing, and finished episodes compile into one video for free.
class SeriesProvider {
  SeriesProvider(this._store, this._assist, this._render, this._host, this._files, this._style, {String Function()? newId, DateTime Function()? now})
      : _newId = newId ?? (() => const Uuid().v4()),
        _now = now ?? DateTime.now;

  final ProjectStore _store;
  final AssistService _assist;
  final RenderService _render;
  final RenderHost _host;
  final FileService _files;
  final StyleLoader _style;
  final String Function() _newId;
  final DateTime Function() _now;

  final ValueNotifier<SeriesView> view = ValueNotifier<SeriesView>(const SeriesView());

  /// The summary is at most 150 words.
  static const int maxSummaryWords = 150;

  Future<void> load() async {
    try {
      final list = List<Series>.of(await _store.listSeries())..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      view.value = view.value.copyWith(series: list);
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.persistence(detail: '$e'));
    }
  }

  Future<Series?> _get(String id) async {
    for (final s in view.value.series) {
      if (s.id == id) return s;
    }
    return _store.getSeries(id);
  }

  Future<void> _save(Series s) async {
    await _store.saveSeries(s);
    final list = <Series>[for (final x in view.value.series) if (x.id != s.id) x, s]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    view.value = view.value.copyWith(series: list);
  }

  /// Makes a series from a finished project: its shape, style, narrator and approved characters become the bible.
  Future<Series?> createFromProject(String projectId, {String? title}) async {
    try {
      final p = await _store.getProject(projectId);
      if (p == null || p.seriesId != null) return null;
      final chars = <CharacterProfile>[for (final c in await _store.loadCharacters(projectId)) if (c.approved) c];
      final series = Series(
        id: _newId(),
        title: (title ?? p.title).trim(),
        language: p.contentLanguage,
        aspect: p.aspect,
        styleId: p.styleId,
        captionStyle: p.captionStyle,
        narratorVoiceId: p.narratorVoiceId,
        characters: chars,
        episodeIds: <String>[projectId],
      );
      await _save(series);
      await _store.saveProject(p.copyWith(seriesId: series.id, episodeNumber: 1, updatedAt: _now()));
      return series;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.persistence(detail: '$e'));
    }
    return null;
  }

  /// A new episode that inherits the bible. Approved characters come across with their portraits and voices, at no
  /// cost. Returns the new project, which opens on the script screen.
  Future<Project?> addEpisode(String seriesId) async {
    try {
      final s = await _get(seriesId);
      if (s == null) return null;
      final now = _now();
      final id = _newId();
      final number = s.episodeIds.length + 1;
      Future<String?> copyRef(String? ref) async {
        if (ref == null) return null;
        final bytes = await _store.readMedia(ref);
        if (bytes == null) return null;
        final name = ref.split('/').last;
        return _store.putMedia(id, name, bytes);
      }

      final chars = <CharacterProfile>[];
      for (final c in s.characters) {
        final portraits = <String>[];
        for (final r in c.portraitPaths) {
          final copy = await copyRef(r);
          if (copy != null) portraits.add(copy);
        }
        final refs = <String>[];
        for (final r in c.referencePaths) {
          final copy = await copyRef(r);
          if (copy != null) refs.add(copy);
        }
        chars.add(c.copyWith(portraitPaths: portraits, referencePaths: refs));
      }
      final project = Project(
        id: id,
        title: '${s.title} $number'.trim(),
        createdAt: now,
        updatedAt: now,
        contentLanguage: s.language,
        aspect: s.aspect,
        styleId: s.styleId,
        captionStyle: s.captionStyle,
        narratorVoiceId: s.narratorVoiceId,
        seriesId: s.id,
        episodeNumber: number,
      );
      await _store.saveProject(project);
      await _store.saveCharacters(id, chars);
      await _save(s.copyWith(episodeIds: <String>[...s.episodeIds, id]));
      return project;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.persistence(detail: '$e'));
    }
    return null;
  }

  /// The last picture of the previous episode, offered as the opening of the next (a media reference, or null).
  Future<String?> previousLastFrame(String seriesId) async {
    final s = await _get(seriesId);
    if (s == null || s.episodeIds.length < 2) return null;
    final previous = s.episodeIds[s.episodeIds.length - 2];
    final shots = (await _store.loadShots(previous)).where((x) => x.imagePath != null).toList()..sort((a, b) => a.order.compareTo(b.order));
    return shots.isEmpty ? null : shots.last.imagePath;
  }

  Future<bool> setLocations(String seriesId, List<SeriesLocation> locations) async {
    final s = await _get(seriesId);
    if (s == null) return false;
    await _save(s.copyWith(locations: List<SeriesLocation>.unmodifiable(locations)));
    return true;
  }

  /// The person's own edit of the summary. Refused over 150 words.
  Future<bool> editSummary(String seriesId, String text) async {
    final s = await _get(seriesId);
    if (s == null) return false;
    final next = s.copyWith(summary: text.trim());
    if (next.summaryWordCount > maxSummaryWords) {
      view.value = view.value.copyWith(error: const AppError.invalidOutput(retriable: false, detail: 'summary_too_long'));
      return false;
    }
    await _save(next);
    return true;
  }

  /// After an episode: the AI updates the running summary (free). The person can edit it afterwards.
  Future<bool> updateSummaryFrom(String seriesId, String episodeScript) async {
    final s = await _get(seriesId);
    if (s == null) return false;
    try {
      final r = await _assist.updateSummary(
        previousSummary: s.summary,
        episodeScript: episodeScript,
        language: s.language,
        key: 'summary:${_newId()}',
      );
      final next = s.copyWith(summary: r.value.trim());
      if (next.summaryWordCount > maxSummaryWords) return false;
      await _save(next);
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  /// The folder name a series' compiled video is kept under.
  static String compileFolder(String seriesId) => 'series_$seriesId';

  /// Deletes the series and its compiled video. The episodes are separate projects and stay until deleted themselves.
  Future<void> delete(String seriesId) async {
    try {
      await _store.deleteSeries(seriesId);
      try {
        await _files.deleteProject(compileFolder(seriesId));
      } on Object {
        // Nothing was compiled, or it is already gone.
      }
      view.value = view.value.copyWith(series: <Series>[for (final s in view.value.series) if (s.id != seriesId) s]);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.persistence(detail: '$e'));
    }
  }

  /// Joins the episodes into one video on the device, at no cost. [sound] is one background sound for the whole video
  /// (none by default). Returns the finished video's media reference.
  Future<String?> compile(String seriesId, {SoundChoice? sound}) async {
    if (view.value.busy) return null;
    final s = await _get(seriesId);
    if (s == null) return null;
    view.value = view.value.copyWith(busy: true, compileFraction: 0, clearError: true);
    var hosting = false;
    try {
      final plans = <RenderSpec>[];
      for (final episodeId in s.episodeIds) {
        final p = await _store.getProject(episodeId);
        if (p == null) continue;
        final shots = await _store.loadShots(episodeId);
        final clips = await _store.loadClips(episodeId);
        final style = await _style(p.styleId);
        final plan = buildRenderPlan(project: p, shots: shots, clips: clips, style: style);
        if (plan.segments.isNotEmpty) plans.add(plan);
      }
      if (plans.isEmpty) throw const AppError.renderFailed(detail: 'no_episodes_to_compile');
      final spec = joinRenderPlans(plans, sound: sound);
      await _host.keepAlive();
      hosting = true;
      final result = await _render.render(
        spec,
        projectId: compileFolder(s.id),
        onProgress: (p) => view.value = view.value.copyWith(compileFraction: p.fraction.clamp(0.0, 1.0).toDouble()),
      );
      view.value = view.value.copyWith(busy: false, clearCompile: true, compiledPath: result.path);
      return result.path;
    } on AppError catch (e) {
      view.value = view.value.copyWith(busy: false, clearCompile: true, error: e);
    } on ArgumentError catch (e) {
      view.value = view.value.copyWith(busy: false, clearCompile: true, error: AppError.renderFailed(detail: '${e.message}'));
    } on Object catch (e) {
      view.value = view.value.copyWith(busy: false, clearCompile: true, error: AppError.renderFailed(detail: '$e'));
    } finally {
      if (hosting) {
        try {
          await _host.release();
        } on Object {
          // The work is finished or failed already.
        }
      }
    }
    return null;
  }

  void dispose() => view.dispose();
}
