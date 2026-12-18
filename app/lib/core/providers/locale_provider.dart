import 'package:flutter/foundation.dart';
import 'package:videomilla/core/services/project_store.dart';

/// The 20 languages the app can be shown and written in (blueprint Section 6). A language is only offered once it
/// passes its language gate; the server's `languages_enabled` list decides that (see the flags provider).
const List<String> supportedLanguages = <String>[
  'en', 'pt_BR', 'es', 'hi', 'id', 'ar', 'tr', 'ru', 'ja', 'ko', //
  'de', 'he', 'fr', 'it', 'vi', 'th', 'fil', 'bn', 'ur', 'zh_Hant',
];

const Set<String> _rtlLanguages = <String>{'ar', 'he', 'ur'};

/// Whether a language is written right to left (Arabic, Hebrew, Urdu).
bool isRightToLeft(String language) => _rtlLanguages.contains(language);

/// Maps what a phone reports (`pt-BR`, `zh_TW`, `iw`, `fil_PH`, `en-GB`...) to a supported language, or null.
String? matchSupportedLanguage(String tag) {
  final parts = tag.replaceAll('_', '-').split('-').where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return null;
  var lang = parts.first.toLowerCase();
  final rest = <String>[for (final p in parts.skip(1)) p.toLowerCase()];
  lang = switch (lang) {
    'iw' => 'he',
    'in' => 'id',
    'tl' => 'fil',
    _ => lang,
  };
  if (lang == 'zh') {
    // Only Traditional Chinese is offered; Simplified is not.
    return rest.any((p) => p == 'hant' || p == 'tw' || p == 'hk' || p == 'mo') ? 'zh_Hant' : null;
  }
  if (lang == 'pt') return 'pt_BR';
  return supportedLanguages.contains(lang) ? lang : null;
}

@immutable
class LocaleView {
  const LocaleView({this.uiLanguage, this.contentLanguage = 'en', this.systemLanguage = 'en'});

  /// The chosen app language, or null to follow the phone.
  final String? uiLanguage;

  /// The language scripts, narration and captions are written in.
  final String contentLanguage;

  /// What the phone reports (a language tag such as `pt-BR`).
  final String systemLanguage;

  LocaleView copyWith({String? uiLanguage, bool clearUi = false, String? contentLanguage, String? systemLanguage}) => LocaleView(
        uiLanguage: clearUi ? null : (uiLanguage ?? this.uiLanguage),
        contentLanguage: contentLanguage ?? this.contentLanguage,
        systemLanguage: systemLanguage ?? this.systemLanguage,
      );

  @override
  bool operator ==(Object other) =>
      other is LocaleView && other.uiLanguage == uiLanguage && other.contentLanguage == contentLanguage && other.systemLanguage == systemLanguage;

  @override
  int get hashCode => Object.hash(uiLanguage, contentLanguage, systemLanguage);
}

/// The app language and the content language (blueprint F148).
class LocaleProvider {
  LocaleProvider(this._store, {String systemLanguageTag = 'en'}) : view = ValueNotifier<LocaleView>(LocaleView(systemLanguage: systemLanguageTag));

  final ProjectStore _store;
  static const String uiKey = 'ui_language';
  static const String contentKey = 'content_language';

  final ValueNotifier<LocaleView> view;

  /// The language the app is shown in: the choice, else the phone's language, else English.
  String get effectiveUi => view.value.uiLanguage ?? matchSupportedLanguage(view.value.systemLanguage) ?? 'en';

  bool get isRtl => isRightToLeft(effectiveUi);

  /// Tells the provider what the phone's language is (it can change while the app runs).
  void setSystemLanguage(String tag) {
    view.value = view.value.copyWith(systemLanguage: tag); // listeners re-read [effectiveUi]
  }

  Future<void> load() async {
    try {
      final ui = await _store.readMeta(uiKey);
      final content = await _store.readMeta(contentKey);
      final system = view.value.systemLanguage;
      view.value = LocaleView(
        uiLanguage: supportedLanguages.contains(ui) ? ui : null,
        contentLanguage: supportedLanguages.contains(content) ? content! : (matchSupportedLanguage(system) ?? 'en'),
        systemLanguage: system,
      );
    } on Object {
      final system = view.value.systemLanguage;
      view.value = LocaleView(contentLanguage: matchSupportedLanguage(system) ?? 'en', systemLanguage: system);
    }
  }

  /// Picks the app language. Null follows the phone. Returns whether it was saved.
  Future<bool> setUi(String? language) async {
    if (language != null && !supportedLanguages.contains(language)) return false;
    view.value = language == null ? view.value.copyWith(clearUi: true) : view.value.copyWith(uiLanguage: language);
    try {
      await _store.writeMeta(uiKey, language ?? '');
      return true;
    } on Object {
      return false;
    }
  }

  Future<bool> setContent(String language) async {
    if (!supportedLanguages.contains(language)) return false;
    view.value = view.value.copyWith(contentLanguage: language);
    try {
      await _store.writeMeta(contentKey, language);
      return true;
    } on Object {
      return false;
    }
  }

  void dispose() => view.dispose();
}
