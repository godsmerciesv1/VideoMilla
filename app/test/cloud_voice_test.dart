import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/voice_option.dart';
import 'package:videomilla/platform/shared/cloud_voice_service.dart';

import 'support/fakes.dart';

AppConfig config(Map<String, dynamic> routes, {Map<String, int> costs = const <String, int>{}}) =>
    AppConfig.fromJson(<String, dynamic>{'voice_routes': routes, 'credit_costs': costs});

CloudVoiceService make(http.Client c, FakeStore store, AppConfig cfg, {int ms = 4200, List<String>? mimes}) =>
    CloudVoiceService(makeClient(c, FakeIdentity()), store, config: () => cfg, measureMs: (bytes, mime) async {
      mimes?.add(mime);
      return ms;
    });

void main() {
  group('voices', () {
    final routes = <String, dynamic>{
      'default': <String, dynamic>{'provider': 'google'},
      'en': <String, dynamic>{
        'provider': 'workers_ai',
        'voices': <String, dynamic>{'standard': <String>['luna', 'orion'], 'studio': <String>['studio-a']},
      },
    };

    test('lists the configured standard and studio voices, with the studio price', () async {
      final v = await make(MockClient((r) async => jsonRes(<String, dynamic>{})), FakeStore(), config(routes, costs: <String, int>{'studio_voice_per_9s': 2})).voices('en');
      expect(v.map((x) => x.id), <String>['luna', 'orion', 'studio-a']);
      expect(v.where((x) => x.studio).single.creditPer9s, 2);
      expect(v.first.kind, VoiceKind.cloud);
      expect(v.first.provider, 'workers_ai');
    });

    test('a language with no voice list gets one implicit standard voice and no studio voice', () async {
      final v = await make(MockClient((r) async => jsonRes(<String, dynamic>{})), FakeStore(), config(routes)).voices('ja');
      expect(v.map((x) => x.id), <String>[defaultVoiceId]);
      expect(v.single.studio, isFalse);
    });

    test('the base language is used for a regional locale, and an empty config still works', () async {
      expect((await make(MockClient((r) async => jsonRes(<String, dynamic>{})), FakeStore(), config(routes)).voices('en_GB')).length, 3);
      expect((await make(MockClient((r) async => jsonRes(<String, dynamic>{})), FakeStore(), config(<String, dynamic>{})).voices('fr')).single.id, defaultVoiceId);
    });
  });

  group('synthesize', () {
    test('sends the right fields, saves the audio through the store, and returns its measured length', () async {
      late http.BaseRequest seen;
      final store = FakeStore();
      final mimes = <String>[];
      final svc = make(
        MockClient((req) async {
          seen = req;
          return jsonRes(<String, dynamic>{'audio': base64Encode(<int>[1, 2, 3]), 'mime': 'audio/wav', 'charged': 2});
        }),
        store,
        config(<String, dynamic>{}),
        mimes: mimes,
      );
      final f = await svc.synthesize(text: 'Hello', voiceId: 'studio-a', language: 'en', studio: true, key: 'p1:s1:voice:0', chargeSeconds: 30, projectId: 'p1');
      expect(f.durationMs, 4200);
      expect(f.path, 'p1/voice_p1_s1_voice_0.wav');
      expect(store.media[f.path], Uint8List.fromList(<int>[1, 2, 3]));
      expect(mimes, <String>['audio/wav']);
      final body = bodyOf(seen);
      expect(body['voice'], 'studio-a');
      expect(body['studio'], true);
      expect(body['charge_seconds'], 30);
      expect(body['project_id'], 'p1');
      expect(body.containsKey('preview'), isFalse);
      expect(seen.headers['X-Idempotency-Key'], 'p1:s1:voice:0');
    });

    test('the implicit default voice sends no voice, a preview says so, and a plain call sends no charge', () async {
      late http.BaseRequest seen;
      final svc = make(
        MockClient((req) async {
          seen = req;
          return jsonRes(<String, dynamic>{'audio': base64Encode(<int>[1])});
        }),
        FakeStore(),
        config(<String, dynamic>{}),
      );
      final f = await svc.synthesize(text: 'Hi', voiceId: defaultVoiceId, language: 'es', studio: false, key: 'prev:1:abcdef', preview: true);
      expect(f.path, startsWith('_voice/'));
      final body = bodyOf(seen);
      expect(body.containsKey('voice'), isFalse);
      expect(body['preview'], true);
      expect(body.containsKey('charge_seconds'), isFalse);
    });

    test('a missing, broken or undecodable audio answer is invalid output, never a silent video', () async {
      Future<void> bad(Map<String, dynamic> answer, {int ms = 1000}) => expectLater(
            make(MockClient((r) async => jsonRes(answer)), FakeStore(), config(<String, dynamic>{}), ms: ms)
                .synthesize(text: 'x', voiceId: 'v', language: 'en', studio: false, key: 'key-abcdef'),
            throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.invalidOutput)),
          );
      await bad(<String, dynamic>{});
      await bad(<String, dynamic>{'audio': '!!!not base64!!!'});
      await bad(<String, dynamic>{'audio': base64Encode(<int>[1])}, ms: 0);
    });

    test('server errors keep their code: purchase required is a credits error', () async {
      final svc = make(MockClient((r) async => jsonRes(<String, dynamic>{'error': 'purchase_required'}, 402)), FakeStore(), config(<String, dynamic>{}));
      await expectLater(
        svc.synthesize(text: 'x', voiceId: 'v', language: 'en', studio: false, key: 'key-abcdef'),
        throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'purchase_required')),
      );
    });
  });
}
