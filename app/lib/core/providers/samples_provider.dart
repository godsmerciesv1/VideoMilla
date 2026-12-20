import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';

/// One sample video from the website's `samples/manifest.json`.
@immutable
class Sample {
  const Sample({
    required this.id,
    required this.title,
    required this.style,
    required this.language,
    required this.aspect,
    required this.seconds,
    required this.poster,
    required this.src,
    required this.script,
  });

  factory Sample.fromJson(Map<String, dynamic> json) => Sample(
        id: requireString(json, 'id', model: 'Sample'),
        title: readString(json['title']),
        style: styleIdFromWire(json['style']),
        language: readString(json['language'], 'en'),
        aspect: _aspectFrom(json['aspect']),
        seconds: readInt(json['seconds'], 30),
        poster: readString(json['poster']),
        src: readString(json['src']),
        script: readString(json['script']),
      );

  static AspectOption _aspectFrom(Object? v) {
    final s = '$v'.toLowerCase();
    return (s == 'landscape' || s == '16:9') ? AspectOption.landscape : AspectOption.portrait;
  }

  final String id;
  final String title;
  final StyleId style;
  final String language;
  final AspectOption aspect;
  final int seconds;

  /// Addresses as written in the manifest (relative to the site).
  final String poster;
  final String src;

  /// The script this sample was made from (10 to 450 words). Empty hides "Make one like this".
  final String script;

  bool get canRemake => script.trim().isNotEmpty;
}

/// Fetches a page of text. Supplied by the app, so this file uses no network library.
typedef TextFetcher = Future<String> Function(Uri url);

@immutable
class SamplesView {
  const SamplesView({this.samples = const <Sample>[], this.loaded = false});

  final List<Sample> samples;
  final bool loaded;
}

/// The sample list (blueprint F162). An empty or failed manifest gives an empty list, and the screens then
/// collapse the sample area to nothing.
class SamplesProvider {
  SamplesProvider(this._fetch, this._siteBase, this._current);

  final TextFetcher _fetch;
  final String _siteBase;
  final CurrentProjectProvider _current;
  final ValueNotifier<SamplesView> view = ValueNotifier<SamplesView>(const SamplesView());

  Uri get manifestUrl => Uri.parse('${_siteBase.replaceAll(RegExp(r'/+$'), '')}/samples/manifest.json');

  /// The address of a file named in the manifest.
  Uri resolve(String path) => path.startsWith('http') ? Uri.parse(path) : manifestUrl.resolve(path.replaceFirst(RegExp(r'^/+'), '/'));

  Future<void> load() async {
    try {
      final decoded = jsonDecode(await _fetch(manifestUrl));
      final list = decoded is List<dynamic> ? decoded : const <dynamic>[];
      final samples = <Sample>[];
      for (final item in list) {
        if (item is! Map<String, dynamic>) continue;
        try {
          samples.add(Sample.fromJson(item));
        } on Object {
          continue; // one bad entry does not hide the others
        }
      }
      view.value = SamplesView(samples: List<Sample>.unmodifiable(samples), loaded: true);
    } on Object {
      view.value = const SamplesView(loaded: true);
    }
  }

  /// "Make one like this": a new project with the sample's script, language, style, aspect and length. Nothing is
  /// spent. Null when the sample has no script.
  Future<Project?> makeOneLike(Sample sample) async {
    if (!sample.canRemake) return null;
    final created = await _current.createNew(
      language: sample.language,
      style: sample.style,
      aspect: sample.aspect,
      targetLengthS: sample.seconds.clamp(5, 90).toInt(),
    );
    _current.update((p) => p.copyWith(scriptText: sample.script.trim()));
    await _current.flush();
    return _current.project ?? created;
  }

  void dispose() => view.dispose();
}
