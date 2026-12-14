import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/native_render_spec.dart';
import 'package:videomilla/core/models/voice_option.dart';
import 'package:videomilla/core/services/identity_service.dart';
import 'package:videomilla/core/services/voice_service.dart';
import 'package:videomilla/platform/android/android_identity.dart';
import 'package:videomilla/platform/android/android_voice_service.dart';
import 'package:videomilla/platform/android/render_bridge.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';
import 'package:videomilla/platform/shared/kv_identity.dart';

import 'support/fakes.dart';

class MapSecureStore implements SecureTextStore {
  final Map<String, String> data = <String, String>{};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;

  @override
  Future<void> delete(String key) async => data.remove(key);

  @override
  Future<Map<String, String>> readAll() async => Map<String, String>.of(data);
}

class FakeTts implements DeviceTts {
  List<DeviceVoice> installed = const <DeviceVoice>[DeviceVoice(name: 'en-us-x-abc-local', locale: 'en_US')];
  bool succeeds = true;
  bool writesWav = true;
  bool throws = false;
  bool hangs = false;
  final List<String> spoken = <String>[];

  @override
  Future<List<DeviceVoice>> voices() async => installed;

  @override
  Future<bool> synthesizeToFile({required String text, required String path, DeviceVoice? voice, String? locale}) async {
    if (hangs) return Completer<bool>().future;
    if (throws) throw StateError('engine down');
    spoken.add('${voice?.name}:$text');
    if (!succeeds) return false;
    File(path).writeAsBytesSync(writesWav ? silenceWav(1500) : Uint8List.fromList(<int>[1, 2, 3]));
    return true;
  }
}

class FakeCloud implements VoiceService {
  final List<String> calls = <String>[];

  @override
  Future<List<VoiceOption>> voices(String language) async =>
      <VoiceOption>[VoiceOption(id: 'wavenet-a', kind: VoiceKind.cloud, language: language, provider: 'google')];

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
    calls.add('$voiceId|$studio|$preview|$chargeSeconds');
    return const VoiceFile(path: 'cloud/ref.mp3', durationMs: 4000);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('render bridge', () {
    test('events are parsed from the channel maps', () {
      expect(RenderEvent.parse(<Object?, Object?>{'type': 'group', 'index': 2, 'path': '/g'}), isA<GroupDone>().having((e) => e.index, 'index', 2));
      final p = RenderEvent.parse(<Object?, Object?>{'type': 'progress', 'fraction': 1.7, 'groupIndex': 1});
      expect((p! as RenderProgressEvent).fraction, 1.0);
      expect(RenderEvent.parse(<Object?, Object?>{'type': 'done', 'path': '/o', 'durationMs': 9000}), isA<RenderDone>().having((e) => e.durationMs, 'ms', 9000));
      expect(RenderEvent.parse(<Object?, Object?>{'type': 'error', 'code': 'x', 'message': 'y'}), isA<RenderErrorEvent>().having((e) => e.code, 'code', 'x'));
      expect(RenderEvent.parse(<Object?, Object?>{'type': 'timeout'}), isA<RenderTimeout>());
    });

    test('unknown or malformed events are ignored', () {
      expect(RenderEvent.parse(<Object?, Object?>{'type': 'mystery'}), isNull);
      expect(RenderEvent.parse('text'), isNull);
      expect(RenderEvent.parse(null), isNull);
    });

    test('the method calls use the agreed names and arguments', () async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('videomilla/render');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'supportedAbis':
            return <String>['arm64-v8a', 'armeabi-v7a'];
          case 'freeBytes':
            return 123456;
          case 'hasHardwareEncoder':
            return true;
          case 'saveToGallery':
            return 'VideoMilla_1.mp4';
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      final bridge = MethodChannelRenderBridge();
      await bridge.startService();
      await bridge.startRender('/c/spec.json');
      await bridge.cancel();
      await bridge.stopService();
      expect(await bridge.supportedAbis(), <String>['arm64-v8a', 'armeabi-v7a']);
      expect(await bridge.freeBytes(), 123456);
      expect(await bridge.hasHardwareEncoder(), isTrue);
      expect(await bridge.saveToGallery('/m/a.mp4', 'a.mp4'), 'VideoMilla_1.mp4');
      expect(<String>[for (final c in calls) c.method], <String>['startService', 'startRender', 'cancel', 'stopService', 'supportedAbis', 'freeBytes', 'hasHardwareEncoder', 'saveToGallery']);
      expect(calls[0].arguments, <String, Object?>{'preparing': 'Getting ready', 'rendering': 'Rendering your video'});
      expect(calls[1].arguments, <String, Object?>{'specPath': '/c/spec.json'});
      expect(calls.last.arguments, <String, Object?>{'path': '/m/a.mp4', 'displayName': 'a.mp4'});
    });
  });

  group('keystore identity', () {
    test('only text is stored, and keys are listed by prefix', () async {
      final store = MapSecureStore();
      final kv = SecureKvBackend(store);
      await kv.putString(KvStores.identity, 'device', '{}');
      await kv.putString(KvStores.identity, 'signed_in', '1');
      await kv.putString(KvStores.meta, 'other', 'x');
      expect(await kv.getString(KvStores.identity, 'device'), '{}');
      expect((await kv.keys(KvStores.identity)).toList()..sort(), <String>['device', 'signed_in']);
      expect(await kv.keys(KvStores.identity, prefix: 'sig'), <String>['signed_in']);
      await kv.delete(KvStores.identity, 'device');
      expect(await kv.getString(KvStores.identity, 'device'), isNull);
      await expectLater(kv.getBytes(KvStores.blobs, 'x'), throwsUnsupportedError);
      await expectLater(kv.putBytes(KvStores.blobs, 'x', Uint8List(1)), throwsUnsupportedError);
    });

    test('the credential is registered once and then reused', () async {
      var registered = 0;
      final id = KvIdentity(SecureKvBackend(MapSecureStore()), register: () async {
        registered++;
        return Device(id: 'dev$registered', secret: 'sec$registered');
      });
      final a = await Future.wait(<Future<Device>>[id.ensureDevice(), id.ensureDevice()]);
      expect(registered, 1);
      expect(a[0].id, a[1].id);
      expect((await id.ensureDevice()).id, 'dev1');
    });

    test('a signed-in device that lost its credential is sent to sign-in, not given a new wallet', () async {
      final store = MapSecureStore();
      var registered = 0;
      final id = KvIdentity(SecureKvBackend(store), register: () async {
        registered++;
        return Device(id: 'dev$registered', secret: 's');
      });
      await id.ensureDevice();
      await id.markSignedIn(true);
      store.data.remove('identity/device');
      await expectLater(id.ensureDevice(), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.session)));
      expect(registered, 1);
      expect((await id.ensureDevice()).id, 'dev2'); // the next call registers normally
    });
  });

  group('voice service', () {
    late Directory temp;
    late FakeTts tts;
    late FakeCloud cloud;
    late FakeStore store;
    late AndroidVoiceService service;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('vm_voice_');
      tts = FakeTts();
      cloud = FakeCloud();
      store = FakeStore();
      service = AndroidVoiceService(
        tts: tts,
        cloud: cloud,
        store: store,
        tempDir: () async => temp,
        deviceTimeout: const Duration(milliseconds: 200),
      );
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    Future<VoiceFile> say({String language = 'en', String voice = 'default', bool studio = false, bool preview = false}) => service.synthesize(
          text: 'Hello there',
          voiceId: voice,
          language: language,
          studio: studio,
          key: 'k1:shot-1',
          preview: preview,
          chargeSeconds: 30,
          projectId: 'p1',
        );

    test('the phone speaks first, the file is stored and its length is read', () async {
      final f = await say();
      expect(f.path, 'p1/voice_k1_shot-1.wav');
      expect(f.durationMs, 1500);
      expect(store.media.containsKey('p1/voice_k1_shot-1.wav'), isTrue);
      expect(tts.spoken.single, 'en-us-x-abc-local:Hello there');
      expect(cloud.calls, isEmpty);
      expect(temp.listSync(), isEmpty); // the temporary file is removed
    });

    test('a chosen device voice is used by name', () async {
      tts.installed = const <DeviceVoice>[DeviceVoice(name: 'a', locale: 'en_US'), DeviceVoice(name: 'b', locale: 'en_US')];
      await say(voice: 'device:b');
      expect(tts.spoken.single, startsWith('b:'));
    });

    test('a studio voice goes to the cloud with the charge length', () async {
      final f = await say(studio: true);
      expect(f.path, 'cloud/ref.mp3');
      expect(cloud.calls.single, 'default|true|false|30');
      expect(tts.spoken, isEmpty);
    });

    test('a cloud voice chosen by id goes to the cloud', () async {
      await say(voice: 'wavenet-a');
      expect(cloud.calls.single, startsWith('wavenet-a|'));
    });

    test('Hebrew, Bengali and Urdu always use the cloud', () async {
      for (final lang in <String>['he', 'bn', 'ur']) {
        await say(language: lang);
      }
      expect(cloud.calls, hasLength(3));
      expect(tts.spoken, isEmpty);
    });

    test('a language the phone has no voice for uses the cloud', () async {
      await say(language: 'ja');
      expect(cloud.calls, hasLength(1));
    });

    test('a failing, hanging, throwing or non-wav engine falls back to the cloud', () async {
      tts.succeeds = false;
      await say();
      tts.succeeds = true;
      tts.throws = true;
      await say();
      tts.throws = false;
      tts.writesWav = false;
      await say();
      tts.writesWav = true;
      tts.hangs = true;
      await say();
      expect(cloud.calls, hasLength(4));
      expect(store.media, isEmpty);
    });

    test('a preview is sent to the cloud as a preview when the phone cannot do it', () async {
      tts.installed = const <DeviceVoice>[];
      await say(preview: true);
      expect(cloud.calls.single, 'default|false|true|30');
    });

    test('voices lists the phone voices first, then the cloud ones', () async {
      final v = await service.voices('en');
      expect(<String>[for (final o in v) o.id], <String>['device:en-us-x-abc-local', 'wavenet-a']);
      expect(v.first.kind, VoiceKind.device);
      expect(v.last.kind, VoiceKind.cloud);
      expect((await service.voices('he')).single.kind, VoiceKind.cloud);
    });
  });
}
