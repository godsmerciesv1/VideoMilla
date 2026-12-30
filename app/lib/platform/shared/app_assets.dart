import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/style_preset.dart';

const String stylesAsset = 'assets/styles/styles.json';
const String templatesAsset = 'assets/templates/character_templates.json';

/// The style from the bundled list `{"styles": [...]}`. Until that file exists (batch p7a), or if it cannot be
/// read, a plain style with no grade is used so a render still works.
Future<StylePreset> loadStyle(StyleId id, {AssetBundle? bundle}) async {
  try {
    final json = jsonDecode(await (bundle ?? rootBundle).loadString(stylesAsset)) as Map<String, dynamic>;
    for (final raw in json['styles'] as List<dynamic>) {
      final preset = StylePreset.fromJson(raw as Map<String, dynamic>);
      if (preset.id == id) return preset;
    }
  } on Object {
    // Fall through to the plain style.
  }
  return StylePreset(id: id, name: id.name, styleText: '');
}

Future<String> loadTemplatesJson() => rootBundle.loadString(templatesAsset);

/// Downloads a small text file (the sample list on the website).
Future<String> fetchText(Uri url, {http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final res = await c.get(url).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) throw StateError('http ${res.statusCode}');
    return utf8.decode(res.bodyBytes);
  } finally {
    if (client == null) c.close();
  }
}
