import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/platform/shared/device_registration.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

import 'support/fakes.dart';

void main() {
  group('mapWorkerError (decision D-120: the code decides, not only the status)', () {
    test('moderation and flagged output are both moderation, with the code kept', () {
      expect(mapWorkerError(422, 'output_flagged').kind, ErrorKind.moderation);
      expect(mapWorkerError(422, 'output_flagged').detail, 'output_flagged');
      expect(mapWorkerError(422, 'moderation_blocked').kind, ErrorKind.moderation);
      expect(mapWorkerError(422, '').kind, ErrorKind.moderation);
    });

    test('402 codes are credits', () {
      for (final code in <String>['purchase_required', 'insufficient_credits', 'debt']) {
        final e = mapWorkerError(402, code);
        expect(e.kind, ErrorKind.credits);
        expect(e.detail, code);
      }
    });

    test('busy-like codes are busy and retriable, whatever the status', () {
      for (final entry in <MapEntry<int, String>>[
        const MapEntry<int, String>(503, 'busy'),
        const MapEntry<int, String>(429, 'rate_limited'),
        const MapEntry<int, String>(429, 'daily_limit'),
        const MapEntry<int, String>(503, 'check_unavailable'),
      ]) {
        final e = mapWorkerError(entry.key, entry.value);
        expect(e.kind, ErrorKind.busy);
        expect(e.retriable, isTrue);
      }
    });

    test('a bad sign-in code is badCode; invalid model output is retriable', () {
      expect(mapWorkerError(400, 'invalid_code').kind, ErrorKind.badCode);
      final bad = mapWorkerError(502, 'invalid_output');
      expect(bad.kind, ErrorKind.invalidOutput);
      expect(bad.retriable, isTrue);
    });

    test('other 5xx are offline and retriable; other 4xx are not retriable', () {
      final server = mapWorkerError(500, 'internal');
      expect(server.kind, ErrorKind.offline);
      expect(server.retriable, isTrue);
      final client = mapWorkerError(409, 'refunded');
      expect(client.kind, ErrorKind.invalidOutput);
      expect(client.retriable, isFalse);
      expect(client.detail, 'refunded');
      expect(mapWorkerError(400, '').detail, '400');
    });

    test('426 means update required', () {
      final e = mapWorkerError(426, 'update_required');
      expect(isUpdateRequired(e), isTrue);
      expect(isUpdateRequired(mapWorkerError(500, '')), isFalse);
    });
  });

  group('requests', () {
    test('every call carries the device credential, the app version and the idempotency key', () async {
      late http.BaseRequest seen;
      final identity = FakeIdentity();
      final client = makeClient(
        MockClient((req) async {
          seen = req;
          return jsonRes(<String, dynamic>{'ok': true});
        }),
        identity,
      );
      await client.postJson('/structure', <String, dynamic>{'a': 1}, key: 'proj1:shot1:picture:0');
      expect(seen.url.toString(), 'https://api.test/v1/structure');
      expect(seen.headers['Authorization'], 'Device dev1.sec1');
      expect(seen.headers['X-App-Version'], '1.2.3');
      expect(seen.headers['X-Idempotency-Key'], 'proj1:shot1:picture:0');
      expect(bodyOf(seen), <String, dynamic>{'a': 1});
    });

    test('a trailing slash on the base address is harmless, and query values are encoded', () async {
      late Uri seen;
      final identity = FakeIdentity();
      final client = WorkerClient(
        baseUrl: 'https://api.test/',
        identity: identity,
        version: '1',
        client: MockClient((req) async {
          seen = req.url;
          return jsonRes(<String, dynamic>{});
        }),
      );
      await client.getJson('/clip/status', query: <String, String>{'keys': 'a,b'});
      expect(seen.path, '/v1/clip/status');
      expect(seen.queryParameters['keys'], 'a,b');
    });

    test('an empty base address fails clearly instead of calling a wrong address', () async {
      final client = WorkerClient(baseUrl: '', identity: FakeIdentity(), version: '1', client: MockClient((req) async => jsonRes(<String, dynamic>{})));
      expect(
        client.getJson('/balance'),
        throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'api_base_missing')),
      );
    });

    test('an answer that is not a JSON object is invalid output', () async {
      final client = makeClient(MockClient((req) async => http.Response('<html>', 200)), FakeIdentity());
      expect(client.getJson('/balance'), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.invalidOutput)));
    });
  });

  group('401', () {
    test('a device that never signed in is registered again, once, and the call succeeds', () async {
      final identity = FakeIdentity();
      final client = makeClient(
        MockClient((req) async {
          if (req.headers['Authorization'] == 'Device dev1.sec1') return jsonRes(<String, dynamic>{'error': 'unauthorized'}, 401);
          return jsonRes(<String, dynamic>{'balance': 5});
        }),
        identity,
      );
      final res = await client.getJson('/balance');
      expect(res['balance'], 5);
      expect(identity.cleared, 1);
      expect(identity.registered, 2);
    });

    test('a device that was signed in raises sessionEnded and never gets a new wallet', () async {
      final identity = FakeIdentity(signedIn: true);
      final client = makeClient(MockClient((req) async => jsonRes(<String, dynamic>{'error': 'unauthorized'}, 401)), identity);
      await expectLater(client.getJson('/balance'), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.session)));
      expect(identity.cleared, 0);
      expect(identity.registered, 1);
    });

    test('a second 401 after registering again gives up', () async {
      final identity = FakeIdentity();
      var calls = 0;
      final client = makeClient(
        MockClient((req) async {
          calls++;
          return jsonRes(<String, dynamic>{'error': 'unauthorized'}, 401);
        }),
        identity,
      );
      await expectLater(client.getJson('/balance'), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.session)));
      expect(calls, 2);
      expect(identity.cleared, 1);
    });
  });

  group('retries', () {
    test('a keyed paid call retries a 500 twice, waiting 2 s then 8 s, and then succeeds', () async {
      var calls = 0;
      final sleeps = <Duration>[];
      final client = makeClient(
        MockClient((req) async {
          calls++;
          return calls < 3 ? jsonRes(<String, dynamic>{'error': 'internal'}, 500) : jsonRes(<String, dynamic>{'ok': true});
        }),
        FakeIdentity(),
        sleeps: sleeps,
      );
      final res = await client.postJson('/image', <String, dynamic>{}, key: 'abcdefgh1');
      expect(res['ok'], true);
      expect(calls, 3);
      expect(sleeps, const <Duration>[Duration(seconds: 2), Duration(seconds: 8)]);
    });

    test('a call without a key is not repeated, because repeating could do the work twice', () async {
      var calls = 0;
      final client = makeClient(
        MockClient((req) async {
          calls++;
          return jsonRes(<String, dynamic>{'error': 'internal'}, 500);
        }),
        FakeIdentity(),
      );
      await expectLater(client.postJson('/auth/email/request', <String, dynamic>{}), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.offline)));
      expect(calls, 1);
    });

    test('a dropped connection is offline after the retries are used', () async {
      var calls = 0;
      final client = makeClient(
        MockClient((req) async {
          calls++;
          throw http.ClientException('no network');
        }),
        FakeIdentity(),
      );
      await expectLater(client.getJson('/balance'), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.offline)));
      expect(calls, 3);
    });

    test('a busy or flagged answer is never retried', () async {
      var calls = 0;
      final client = makeClient(
        MockClient((req) async {
          calls++;
          return jsonRes(<String, dynamic>{'error': 'busy'}, 503);
        }),
        FakeIdentity(),
      );
      await expectLater(client.postJson('/image', <String, dynamic>{}, key: 'abcdefgh1'), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.busy)));
      expect(calls, 1);
    });

    test('409 in_progress waits and asks again', () async {
      var calls = 0;
      final sleeps = <Duration>[];
      final client = makeClient(
        MockClient((req) async {
          calls++;
          return calls < 3 ? jsonRes(<String, dynamic>{'error': 'in_progress'}, 409) : jsonRes(<String, dynamic>{'ok': true});
        }),
        FakeIdentity(),
        sleeps: sleeps,
      );
      expect((await client.postJson('/image', <String, dynamic>{}, key: 'abcdefgh1'))['ok'], true);
      expect(sleeps.length, 2);
    });

    test('426 is not retried and is recognised', () async {
      var calls = 0;
      final client = makeClient(
        MockClient((req) async {
          calls++;
          return jsonRes(<String, dynamic>{'error': 'update_required'}, 426);
        }),
        FakeIdentity(),
      );
      await expectLater(client.getJson('/balance'), throwsA(isA<AppError>().having(isUpdateRequired, 'updateRequired', true)));
      expect(calls, 1);
    });
  });

  group('downloadBytes', () {
    test('a dropped connection resumes with a Range request instead of starting again', () async {
      final ranges = <String?>[];
      var call = 0;
      final client = makeClient(
        MockClient.streaming((req, body) async {
          ranges.add(req.headers['Range']);
          call++;
          if (call == 1) {
            Stream<List<int>> first() async* {
              yield <int>[1, 2, 3];
              throw http.ClientException('connection lost');
            }

            return http.StreamedResponse(first(), 200, contentLength: 6);
          }
          return http.StreamedResponse(Stream<List<int>>.value(<int>[4, 5, 6]), 206, headers: <String, String>{'content-range': 'bytes 3-5/6'}, contentLength: 3);
        }),
        FakeIdentity(),
      );
      final bytes = await client.downloadBytes('/clip/file', query: <String, String>{'key': 'k1'});
      expect(bytes, <int>[1, 2, 3, 4, 5, 6]);
      expect(ranges, <String?>[null, 'bytes=3-']);
    });

    test('if the server ignores the range and sends everything, the download restarts cleanly', () async {
      var call = 0;
      final client = makeClient(
        MockClient.streaming((req, body) async {
          call++;
          if (call == 1) {
            Stream<List<int>> first() async* {
              yield <int>[9, 9];
              throw http.ClientException('lost');
            }

            return http.StreamedResponse(first(), 200, contentLength: 4);
          }
          return http.StreamedResponse(Stream<List<int>>.value(<int>[1, 2, 3, 4]), 200, contentLength: 4);
        }),
        FakeIdentity(),
      );
      expect(await client.downloadBytes('/clip/file'), <int>[1, 2, 3, 4]);
    });

    test('a short download is an error, not a silently broken file', () async {
      final client = makeClient(
        MockClient.streaming((req, body) async => http.StreamedResponse(Stream<List<int>>.value(<int>[1, 2]), 200, contentLength: 5)),
        FakeIdentity(),
      );
      await expectLater(client.downloadBytes('/clip/file'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'incomplete_download')));
    });

    test('an error answer is mapped by its code, and progress is reported', () async {
      final client = makeClient(
        MockClient.streaming((req, body) async => http.StreamedResponse(Stream<List<int>>.value(utf8.encode('{"error":"not_ready"}')), 409)),
        FakeIdentity(),
      );
      await expectLater(client.downloadBytes('/clip/file'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'not_ready')));

      final progress = <int>[];
      final ok = makeClient(
        MockClient.streaming((req, body) async => http.StreamedResponse(Stream<List<int>>.fromIterable(<List<int>>[<int>[1, 2], <int>[3]]), 200, contentLength: 3)),
        FakeIdentity(),
      );
      await ok.downloadBytes('/clip/file', onProgress: (received, total) => progress.add(received));
      expect(progress, <int>[2, 3]);
    });
  });

  group('registerAnonymousDevice', () {
    test('returns the credential the server issued, sending no credential of its own', () async {
      late http.BaseRequest seen;
      final device = await registerAnonymousDevice(
        baseUrl: 'https://api.test',
        platform: 'android',
        version: '1.0.0',
        client: MockClient((req) async {
          seen = req;
          return jsonRes(<String, dynamic>{'deviceId': 'abc', 'secret': 'def', 'balance': 0}, 201);
        }),
      );
      expect(device.id, 'abc');
      expect(device.secret, 'def');
      expect(seen.url.path, '/v1/session');
      expect(seen.headers.containsKey('Authorization'), isFalse);
      expect(bodyOf(seen), <String, dynamic>{'platform': 'android'});
    });

    test('a rate limit or a broken answer is an error, never a made-up device', () async {
      await expectLater(
        registerAnonymousDevice(baseUrl: 'https://api.test', platform: 'web', version: '1', client: MockClient((req) async => jsonRes(<String, dynamic>{'error': 'rate_limited'}, 429))),
        throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.busy)),
      );
      await expectLater(
        registerAnonymousDevice(baseUrl: 'https://api.test', platform: 'web', version: '1', client: MockClient((req) async => jsonRes(<String, dynamic>{'deviceId': ''}, 201))),
        throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'bad_session')),
      );
    });
  });
}
