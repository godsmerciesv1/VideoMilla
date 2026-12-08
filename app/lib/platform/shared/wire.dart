import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/series.dart';

/// How the app's models travel to and from the Worker (decision D-120). The app uses camelCase and enum names;
/// the Worker uses snake_case and its own ids.

/// The brief as the Worker reads it. The app calls the last field `characterNotes`; the Worker calls it
/// `characters`. Blank fields are left out.
Map<String, dynamic> briefToWire(Brief brief) => <String, dynamic>{
      if (brief.genre.trim().isNotEmpty) 'genre': brief.genre.trim(),
      if (brief.tone.trim().isNotEmpty) 'tone': brief.tone.trim(),
      if (brief.setting.trim().isNotEmpty) 'setting': brief.setting.trim(),
      if (brief.characterNotes.trim().isNotEmpty) 'characters': brief.characterNotes.trim(),
    };

/// The look of one character, as the picture route and the structuring route read it.
Map<String, dynamic> characterToWire(CharacterProfile c) => <String, dynamic>{
      'name': c.name,
      'age_band': c.ageBand.name,
      'build': c.build,
      'hair': c.hair,
      'skin_tone': c.skinTone,
      'outfit': c.outfit,
      'signature': c.signature,
    };

/// What a series tells the structuring route: its running summary and its recurring characters.
Map<String, dynamic> seriesToWire(Series s) => <String, dynamic>{
      if (s.summary.trim().isNotEmpty) 'summary': s.summary.trim(),
      'characters': <Map<String, dynamic>>[
        for (final c in s.characters) <String, dynamic>{'name': c.name, 'age_band': c.ageBand.name},
      ],
    };

/// A character the Worker made (structuring or the character builder). The Worker's id is kept when it has one.
CharacterProfile characterFromWire(Map<String, dynamic> json, {String? fallbackId}) => CharacterProfile(
      id: readString(json['id'], fallbackId ?? ''),
      name: readString(json['name']),
      ageBand: enumFromName(AgeBand.values, json['age_band'], orElse: AgeBand.adult),
      build: readString(json['build']),
      hair: readString(json['hair']),
      skinTone: readString(json['skin_tone']),
      outfit: readString(json['outfit']),
      signature: readString(json['signature']),
      expressions: readStringList(json['expressions']),
    );

/// `9:16` or `16:9` from a picture's size.
String aspectFromSize(int width, int height) => width > height ? '16:9' : '9:16';
