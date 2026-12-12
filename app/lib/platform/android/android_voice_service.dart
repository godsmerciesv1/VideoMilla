import 'dart:async';
import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/native_render_spec.dart' show wavDurationMs;
import 'package:videomilla/core/models/voice_option.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/voice_service.dart';

/// A voice installed on the phone.
class DeviceVoice {
  const DeviceVoice({required this.name, required this.locale});
  final String name;
  final String locale;
}

/// The phone's own speech engine. The real one is flutter_tts; tests use a fake.
abstract interface class DeviceTts {
  Future<List<DeviceVoice>> voices();

  /// Speaks [text] into a WAV file at [path]. Returns false when the engine could not do it.
  Future<bool> synthesizeToFile({required String text, required String path, DeviceVoice? voice, String? locale});
}

class FlutterDeviceTts implements DeviceTts {
  FlutterDeviceTts([FlutterTts? tts]) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;

  @override
  Future<List<DeviceVoice>> voices() async {
    final raw = await _tts.getVoices;
    if (raw is! List<Object?>) return const <DeviceVoice>[];
    return <DeviceVoice>[
      for (final v in raw)
        if (v is Map<Object?, Object?> && v['name'] is String && v['locale'] is String)
          DeviceVoice(name: v['name']! as String, locale: v['locale']! as String),
    ];
  }

  @override
  Future<bool> synthesizeToFile({required String text, required String path, DeviceVoice? voice, String? locale}) async {
    await _tts.awaitSynthCompletion(true);
    if (voice != null) {
      await _tts.setVoice(<String, String>{'name': voice.name, 'locale': voice.locale});
    } else if (locale != null) {
      await _tts.setLanguage(locale);
    }
    final result = await _tts.synthesizeToFile(text, path, true);
    return result == 1;
  }
}

/// Languages whose voices always come from the cloud (blueprint Section 6): the phones' own engines are not
/// relied on for them.
const Set<String> cloudOnlyLanguages = <String>{'he', 'bn', 'ur'};

/// Locale tags to look for on the phone, in order of preference, per app language.
const Map<String, List<String>> deviceLocales = <String, List<String>>{
  'en': <String>['en-US', 'en-GB'],
  'pt_BR': <String>['pt-BR'],
  'es': <String>['es-US', 'es-MX', 'es-ES'],
  'hi': <String>['hi-IN'],
  'id': <String>['id-ID'],
  'ar': <String>['ar'],
  'tr': <String>['tr-TR'],
  'ru': <String>['ru-RU'],
  'ja': <String>['ja-JP'],
  'ko': <String>['ko-KR'],
  'de': <String>['de-DE'],
  'fr': <String>['fr-FR'],
  'it': <String>['it-IT'],
  'vi': <String>['vi-VN'],
  'th': <String>['th-TH'],
  'fil': <String>['fil-PH'],
  'zh_Hant': <String>['zh-TW', 'zh-HK'],
};

String _norm(String locale) => locale.replaceAll('_', '-').toLowerCase();

/// Device voice first, cloud second (blueprint F135). A studio voice, a cloud-only language, a language the phone
/// has no voice for, or a failure of the phone's engine all go to the [cloud] service. The device voice is free.
class AndroidVoiceService implements VoiceService {
  AndroidVoiceService({
    required DeviceTts tts,
    required VoiceService cloud,
    required ProjectStore store,
    required Future<Directory> Function() tempDir,
    this.deviceTimeout = const Duration(seconds: 30),
  })  : _tts = tts,
        _cloud = cloud,
        _store = store,
        _tempDir = tempDir;

  final DeviceTts _tts;
  final VoiceService _cloud;
  final ProjectStore _store;
  final Future<Directory> Function() _tempDir;
  final Duration deviceTimeout;

  static const String devicePrefix = 'device:';

  Future<List<DeviceVoice>> _deviceVoicesFor(String language) async {
    if (cloudOnlyLanguages.contains(language.split('_').first)) return const <DeviceVoice>[];
    final wanted = (deviceLocales[language] ?? deviceLocales[language.split('_').first] ?? const <String>[]).map(_norm).toList();
    if (wanted.isEmpty) return const <DeviceVoice>[];
    final all = await _tts.voices();
    final out = <DeviceVoice>[];
    for (final w in wanted) {
      out.addAll(all.where((v) => _norm(v.locale) == w || (w.length == 2 && _norm(v.locale).startsWith('$w-'))));
    }
    return out;
  }

  @override
  Future<List<VoiceOption>> voices(String language) async {
    List<DeviceVoice> device;
    try {
      device = await _deviceVoicesFor(language);
    } on Object {
      device = const <DeviceVoice>[];
    }
    final cloud = await _cloud.voices(language);
    return <VoiceOption>[
      for (final v in device)
        VoiceOption(id: '$devicePrefix${v.name}', kind: VoiceKind.device, language: language, provider: 'device'),
      ...cloud,
    ];
  }

  @override
  Future<VoiceFile> synthesize({
    required String text,
    required String voiceId,
    required String language,
    required bool studio,
    required String key,
    bool preview = false,
    int? chargeSeconds,
    String? projectId,
  }) async {
    Future<VoiceFile> viaCloud() => _cloud.synthesize(
          text: text,
          voiceId: voiceId.startsWith(devicePrefix) ? 'default' : voiceId,
          language: language,
          studio: studio,
          key: key,
          preview: preview,
          chargeSeconds: chargeSeconds,
          projectId: projectId,
        );

    final cloudChosen = voiceId.isNotEmpty && voiceId != 'default' && !voiceId.startsWith(devicePrefix);
    if (studio || cloudChosen) return viaCloud();

    try {
      final candidates = await _deviceVoicesFor(language);
      if (candidates.isEmpty) return await viaCloud();
      DeviceVoice? voice;
      if (voiceId.startsWith(devicePrefix)) {
        final name = voiceId.substring(devicePrefix.length);
        voice = candidates.where((v) => v.name == name).firstOrNull;
      }
      voice ??= candidates.first;
      final file = await _deviceFile(text: text, voice: voice, key: key, projectId: projectId);
      if (file != null) return file;
    } on Object {
      // The phone's engine failed or timed out: the cloud voice below takes over.
    }
    return viaCloud();
  }

  Future<VoiceFile?> _deviceFile({
    required String text,
    required DeviceVoice voice,
    required String key,
    required String? projectId,
  }) async {
    final safe = key.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');
    final dir = await _tempDir();
    await dir.create(recursive: true);
    final temp = File('${dir.path}/tts_$safe.wav');
    try {
      if (await temp.exists()) await temp.delete();
      final ok = await _tts.synthesizeToFile(text: text, path: temp.path, voice: voice).timeout(deviceTimeout);
      if (!ok || !await temp.exists()) return null;
      final bytes = await temp.readAsBytes();
      final ms = wavDurationMs(bytes);
      if (ms == null || ms <= 0) return null; // not a readable WAV: let the cloud voice do it
      final ref = await _store.putMedia(projectId ?? '_voice', 'voice_$safe.wav', bytes);
      return VoiceFile(path: ref, durationMs: ms);
    } on TimeoutException {
      return null;
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}
