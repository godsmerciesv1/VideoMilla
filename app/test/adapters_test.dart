import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/account_state.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/referral_state.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/services/assist_service.dart';
import 'package:videomilla/core/services/auth_service.dart';
import 'package:videomilla/core/services/clip_service.dart';
import 'package:videomilla/core/services/image_service.dart';
import 'package:videomilla/core/services/web_checkout_service.dart';
import 'package:videomilla/platform/shared/assist_adapter.dart';
import 'package:videomilla/platform/shared/auth_adapter.dart';
import 'package:videomilla/platform/shared/clip_generator_worker.dart';
import 'package:videomilla/platform/shared/credits_adapter.dart';
import 'package:videomilla/platform/shared/image_adapter.dart';
import 'package:videomilla/platform/shared/referral_adapter.dart';
import 'package:videomilla/platform/shared/remote_config_adapter.dart';
import 'package:videomilla/platform/shared/report_adapter.dart';
import 'package:videomilla/platform/shared/sound_adapter.dart';
import 'package:videomilla/platform/shared/structure_adapter.dart';
import 'package:videomilla/platform/shared/web_checkout_adapter.dart';
import 'package:videomilla/platform/shared/wire.dart';

import 'support/fakes.dart';

Map<String, dynamic> _structureJson() => <String, dynamic>{
      'title': 'The Lantern',
      'characters': <Map<String, dynamic>>[
        <String, dynamic>{'id': 'mara', 'name': 'Mara', 'age_band': 'child', 'build': 'small', 'hair': 'black braids', 'skin_tone': 'brown', 'outfit': 'red coat', 'signature': 'lantern', 'expressions': <String>['smile', 'worry']},
      ],
      'scenes': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'sc1',
          'heading': 'Forest',
          'shots': <Map<String, dynamic>>[
            <String, dynamic>{'id': 's1', 'duration_s': 5, 'visual': 'A lantern glows', 'narration': 'Night fell.', 'narration_en': '', 'lines': <dynamic>[], 'motion': 'zoom_in', 'character_ids': <String>[]},
            <String, dynamic>{'id': 's2', 'duration_s': 4.5, 'visual': 'Mara runs', 'narration': '', 'narration_en': 'Wait!', 'lines': <Map<String, dynamic>>[<String, dynamic>{'character_id': 'mara', 'text': 'Wait for me!'}], 'motion': 'animate', 'character_ids': <String>['mara']},
          ],
        },
        <String, dynamic>{
          'id': 'sc2',
          'heading': 'Home',
          'shots': <Map<String, dynamic>>[
            <String, dynamic>{'id': 's3', 'duration_s': 6, 'visual': 'A door', 'narration': 'At last.', 'lines': <dynamic>[], 'motion': 'pan_left', 'character_ids': <String>[]},
          ],
        },
      ],
      'needs_style_change': true,
      'allowed_styles': <String>['storybook', 'flat_vector'],
      'charged': 1,
      'free_remaining': 2,
    };

void main() {
  group('structure', () {
    test('parseStructure turns the Worker answer into characters, scenes and shots', () {
      final r = parseStructure(_structureJson());
      expect(r.title, 'The Lantern');
      expect(r.characters.single.name, 'Mara');
      expect(r.characters.single.ageBand, AgeBand.child);
      expect(r.characters.single.skinTone, 'brown');
      expect(r.scenes.map((s) => s.id), <String>['sc1', 'sc2']);
      expect(r.scenes.first.shotIds, <String>['s1', 's2']);
      expect(r.shots.map((s) => s.order), <int>[0, 1, 2]); // order runs across scenes
      expect(r.shots[0].durationMs, 5000);
      expect(r.shots[1].durationMs, 4500);
      expect(r.shots[0].narrationEn, isNull); // blank means none
      expect(r.shots[1].narrationEn, 'Wait!');
      expect(r.shots[1].lines.single, isA<SpeakerLine>());
      expect(r.shots[1].lines.single.characterId, 'mara');
      expect(r.shots[1].motion, MotionKind.animate);
      expect(r.shots[2].motion, MotionKind.panLeft);
      expect(r.needsStyleChange, isTrue);
      expect(r.allowedStyles, <StyleId>[StyleId.storybook, StyleId.flatVector]);
      expect(r.charged, 1);
      expect(r.freeRemaining, 2);
    });

    test('the request uses the Worker field names, and a blank brief is left out', () async {
      late http.BaseRequest seen;
      final adapter = StructureAdapter(makeClient(
        MockClient((req) async {
          seen = req;
          return jsonRes(_structureJson());
        }),
        FakeIdentity(),
      ));
      await adapter.structure(
        script: 'Once upon a time there was a lantern in the forest at night.',
        language: 'pt_BR',
        styleId: StyleId.flatVector,
        targetLengthS: 30,
        projectId: 'p1',
        key: 'p1:structure:0',
        brief: const Brief(genre: 'fable', characterNotes: 'a brave girl'),
      );
      final body = bodyOf(seen);
      expect(body['style'], 'flat_vector');
      expect(body['target_length_s'], 30);
      expect(body['project_id'], 'p1');
      expect(body['brief'], <String, dynamic>{'genre': 'fable', 'characters': 'a brave girl'});
      expect(seen.headers['X-Idempotency-Key'], 'p1:structure:0');

      await StructureAdapter(makeClient(
        MockClient((req) async {
          seen = req;
          return jsonRes(_structureJson());
        }),
        FakeIdentity(),
      )).structure(script: 'x', language: 'en', styleId: StyleId.comic, targetLengthS: 15, projectId: 'p1', key: 'p1:structure:1');
      expect(bodyOf(seen).containsKey('brief'), isFalse);
    });

    test('an out-of-credit answer is a credits error carrying the code', () async {
      final adapter = StructureAdapter(makeClient(MockClient((req) async => jsonRes(<String, dynamic>{'error': 'purchase_required'}, 402)), FakeIdentity()));
      await expectLater(
        adapter.structure(script: 'x', language: 'en', styleId: StyleId.comic, targetLengthS: 15, projectId: 'p1', key: 'p1:structure:2'),
        throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'purchase_required')),
      );
    });
  });

  group('image', () {
    final character = characterFromWire(<String, dynamic>{'id': 'c1', 'name': 'Mara', 'age_band': 'child', 'hair': 'braids', 'outfit': 'coat'});

    test('a picture goes up as multipart with a meta field and numbered references, and comes back as bytes', () async {
      late http.Request seen;
      final adapter = ImageAdapter(makeClient(
        MockClient((req) async {
          seen = req;
          return jsonRes(<String, dynamic>{'image': base64Encode(<int>[1, 2, 3]), 'mime': 'image/jpeg', 'charged': 1});
        }),
        FakeIdentity(),
      ));
      final bytes = await adapter.generate(ImageRequest(
        prompt: 'Mara runs',
        styleId: StyleId.watercolor,
        width: 720,
        height: 1280,
        key: 'p1:s1:picture:0',
        projectId: 'p1',
        kind: JobKind.portrait,
        characters: <CharacterProfile>[character],
        references: <Uint8List>[Uint8List.fromList(<int>[7]), Uint8List.fromList(<int>[8])],
      ));
      expect(bytes, <int>[1, 2, 3]);
      expect(seen.headers['content-type'], startsWith('multipart/form-data'));
      expect(seen.headers['X-Idempotency-Key'], 'p1:s1:picture:0');
      expect(seen.body, contains('name="ref0"'));
      expect(seen.body, contains('name="ref1"'));
      expect(seen.body, isNot(contains('name="ref2"')));
      final metaStart = seen.body.indexOf('{');
      final meta = jsonDecode(seen.body.substring(metaStart, seen.body.indexOf('}\r\n', metaStart) + 1)) as Map<String, dynamic>;
      expect(meta['style'], 'watercolor');
      expect(meta['kind'], 'portrait');
      expect(meta['aspect'], '9:16');
      expect(meta['project_id'], 'p1');
    });

    test('more than four references are cut to four, and a landscape picture asks for 16:9', () async {
      late http.Request seen;
      final adapter = ImageAdapter(makeClient(
        MockClient((req) async {
          seen = req;
          return jsonRes(<String, dynamic>{'image': base64Encode(<int>[1])});
        }),
        FakeIdentity(),
      ));
      await adapter.generate(ImageRequest(
        prompt: 'x',
        styleId: StyleId.comic,
        width: 1280,
        height: 720,
        key: 'p1:s1:picture:1',
        projectId: 'p1',
        references: List<Uint8List>.generate(6, (i) => Uint8List.fromList(<int>[i])),
      ));
      expect(seen.body, contains('name="ref3"'));
      expect(seen.body, isNot(contains('name="ref4"')));
      expect(seen.body, contains('"aspect":"16:9"'));
    });

    test('a flagged output is moderation with its own code, so the app can show the right message', () async {
      final adapter = ImageAdapter(makeClient(MockClient((req) async => jsonRes(<String, dynamic>{'error': 'output_flagged'}, 422)), FakeIdentity()));
      await expectLater(
        adapter.generate(const ImageRequest(prompt: 'x', styleId: StyleId.comic, width: 720, height: 1280, key: 'p1:s1:picture:2', projectId: 'p1')),
        throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.moderation).having((e) => e.detail, 'detail', 'output_flagged')),
      );
    });

    test('an answer with no picture is invalid output', () async {
      final adapter = ImageAdapter(makeClient(MockClient((req) async => jsonRes(<String, dynamic>{'charged': 1})), FakeIdentity()));
      await expectLater(
        adapter.generate(const ImageRequest(prompt: 'x', styleId: StyleId.comic, width: 720, height: 1280, key: 'p1:s1:picture:3', projectId: 'p1')),
        throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'no_image')),
      );
    });

    test('the reference check sends the picture and the mode, and reads the verdict', () async {
      late http.BaseRequest seen;
      final adapter = ImageAdapter(makeClient(
        MockClient((req) async {
          seen = req;
          return jsonRes(<String, dynamic>{'ok': false, 'face': true});
        }),
        FakeIdentity(),
      ));
      final v = await adapter.checkReference(Uint8List.fromList(<int>[1, 2]));
      expect(v.face, isTrue);
      expect(v.ok, isFalse);
      expect(bodyOf(seen)['mode'], 'reference');
      expect(bodyOf(seen)['image'], base64Encode(<int>[1, 2]));
      await adapter.checkReference(Uint8List.fromList(<int>[1]), selfMode: true);
      expect(bodyOf(seen)['mode'], 'self');
    });
  });

  group('clips', () {
    test('clipStateFromWire covers every state the Worker uses', () {
      expect(clipStateFromWire('queued'), ClipState.queued);
      expect(clipStateFromWire('running'), ClipState.running);
      expect(clipStateFromWire('ready'), ClipState.ready);
      expect(clipStateFromWire('failed_retriable'), ClipState.failedRetriable);
      expect(clipStateFromWire('failed_terminal'), ClipState.failedTerminal);
      expect(clipStateFromWire('failed'), ClipState.failedTerminal);
      expect(clipStateFromWire('capped'), ClipState.failedTerminal);
    });

    test('submit sends the project, aspect and language the Worker needs; a talking clip sends audio, not seconds', () async {
      late http.BaseRequest seen;
      final gen = ClipGeneratorWorker(
        makeClient(
          MockClient((req) async {
            seen = req;
            return jsonRes(<String, dynamic>{
              'jobs': <Map<String, dynamic>>[
                <String, dynamic>{'key': 'p1:s1:clip:0', 'shot_id': 's1', 'credits': 10},
                <String, dynamic>{'key': 'p1:s2:clip:0', 'shot_id': 's2', 'credits': 6},
              ],
            });
          }),
          FakeIdentity(),
        ),
        FakeStore(),
      );
      final jobs = await gen.submit(
        <ClipRequest>[
          ClipRequest(shotId: 's1', key: 'p1:s1:clip:0', firstFrame: Uint8List.fromList(<int>[1]), prompt: 'wave', seconds: 5),
          ClipRequest(shotId: 's2', key: 'p1:s2:clip:0', firstFrame: Uint8List.fromList(<int>[2]), prompt: 'talk', seconds: 4, lineAudio: Uint8List.fromList(<int>[9]), talking: true),
        ],
        projectId: 'p1',
        aspect: AspectOption.landscape,
        language: 'en',
        n: 6,
        k: 2,
        confirmHigh: true,
      );
      expect(jobs.map((j) => j.credits), <int>[10, 6]);
      final body = bodyOf(seen);
      expect(body['project_id'], 'p1');
      expect(body['aspect'], '16:9');
      expect(body['language'], 'en');
      expect(body['n'], 6);
      expect(body['confirm_high'], true);
      expect(body['confirm_all'], false);
      final clips = body['clips'] as List<dynamic>;
      final first = clips[0] as Map<String, dynamic>;
      final second = clips[1] as Map<String, dynamic>;
      expect(first['seconds'], 5);
      expect(first.containsKey('audio'), isFalse);
      expect(first['first_frame'], base64Encode(<int>[1]));
      expect(second.containsKey('seconds'), isFalse);
      expect(second['audio'], base64Encode(<int>[9]));
      expect(seen.headers['X-Idempotency-Key'], 'p1:s1:clip:0');
    });

    test('status maps states and turns a failure into a clip error carrying the reason', () async {
      final gen = ClipGeneratorWorker(
        makeClient(
          MockClient((req) async {
            expect(req.url.queryParameters['keys'], 'a,b');
            return jsonRes(<String, dynamic>{
              'clips': <Map<String, dynamic>>[
                <String, dynamic>{'key': 'a', 'state': 'ready'},
                <String, dynamic>{'key': 'b', 'state': 'failed_terminal', 'error': 'provider_failed'},
              ],
            });
          }),
          FakeIdentity(),
        ),
        FakeStore(),
      );
      final s = await gen.status(<String>['a', 'b']);
      expect(s[0].state, ClipState.ready);
      expect(s[0].error, isNull);
      expect(s[1].state, ClipState.failedTerminal);
      expect(s[1].error?.kind, ErrorKind.clip);
      expect(s[1].error?.detail, 'provider_failed');
      expect(await gen.status(const <String>[]), isEmpty);
    });

    test('more than fifteen keys are asked for in groups', () async {
      final sizes = <int>[];
      final gen = ClipGeneratorWorker(
        makeClient(
          MockClient((req) async {
            sizes.add(req.url.queryParameters['keys']!.split(',').length);
            return jsonRes(<String, dynamic>{'clips': <dynamic>[]});
          }),
          FakeIdentity(),
        ),
        FakeStore(),
      );
      await gen.status(List<String>.generate(20, (i) => 'k$i'));
      expect(sizes, <int>[15, 5]);
    });

    test('a download is saved through the store and its reference is returned; ack posts the key', () async {
      final store = FakeStore();
      late http.BaseRequest ackSeen;
      final gen = ClipGeneratorWorker(
        makeClient(
          MockClient.streaming((req, body) async {
            if (req.url.path == '/v1/clip/file') {
              return http.StreamedResponse(Stream<List<int>>.value(<int>[1, 2, 3]), 200, contentLength: 3);
            }
            ackSeen = req;
            return http.StreamedResponse(Stream<List<int>>.value(utf8.encode('{"ok":true}')), 200);
          }),
          FakeIdentity(),
        ),
        store,
      );
      final ref = await gen.download('k1', projectId: 'p1');
      expect(ref, 'p1/clip_k1.mp4');
      expect(store.media[ref], <int>[1, 2, 3]);
      await gen.ack('k1');
      expect(ackSeen.url.path, '/v1/ack');
    });
  });

  group('credits, assist, report', () {
    test('balance and config are parsed from the Worker answers', () async {
      final credits = CreditsAdapter(makeClient(
        MockClient((req) async {
          if (req.url.path == '/v1/balance') return jsonRes(<String, dynamic>{'balance': 42, 'owed': 3, 'ever_purchased': true, 'support_id': 'ABCD2345'});
          return jsonRes(<String, dynamic>{'version': 7, 'flags': <String, dynamic>{'cartoon_me_enabled': false}, 'languages_enabled': <String>['en']});
        }),
        FakeIdentity(),
      ));
      final w = await credits.balance();
      expect(w.balance, 42);
      expect(w.owed, 3);
      final c = await credits.config();
      expect(c.version, 7);
      expect(c.languagesEnabled, <String>['en']);
    });

    test('ideas, script, character and summary use the right kinds, and parse their results', () async {
      final seen = <Map<String, dynamic>>[];
      final assist = AssistAdapter(makeClient(
        MockClient((req) async {
          final body = bodyOf(req);
          seen.add(body);
          switch (body['kind']) {
            case 'ideas':
              return jsonRes(<String, dynamic>{'result': <Map<String, dynamic>>[<String, dynamic>{'title': 'T', 'line': 'L'}], 'charged': 0, 'free_remaining': 2});
            case 'script':
              return jsonRes(<String, dynamic>{'result': 'A longer script.', 'charged': 1});
            case 'character':
              return jsonRes(<String, dynamic>{'result': <String, dynamic>{'name': 'Tom', 'age_band': 'adult', 'hair': 'grey'}});
            default:
              return jsonRes(<String, dynamic>{'result': 'Summary.'});
          }
        }),
        FakeIdentity(),
      ));
      final ideas = await assist.ideas(const Brief(tone: 'warm'), language: 'en', projectId: 'p1', key: 'k-ideas-1');
      expect(ideas.value.single.title, 'T');
      expect(ideas.freeRemaining, 2);
      expect(seen[0]['brief'], <String, dynamic>{'tone': 'warm'});

      final script = await assist.improveScript(script: 'Short.', mode: ScriptImprovement.fitLength, language: 'en', projectId: 'p1', key: 'k-script-1', targetLengthS: 30);
      expect(script.value, 'A longer script.');
      expect(script.charged, 1);
      expect(seen[1]['mode'], 'fit_length');
      expect(seen[1]['target_length_s'], 30);

      final ch = await assist.buildCharacter('a grey old man', language: 'en', styleId: StyleId.comic, projectId: 'p1', key: 'k-char-1');
      expect(ch.value.name, 'Tom');
      expect(ch.value.id, 'k-char-1'); // the key stands in when the Worker sends no id
      expect(seen[2]['style'], 'comic');

      final sum = await assist.updateSummary(previousSummary: 'Before.', episodeScript: 'Now.', language: 'en', key: 'k-sum-1');
      expect(sum.value, 'Summary.');
      expect(seen[3].containsKey('project_id'), isFalse);
    });

    test('every improvement has a distinct Worker name', () {
      expect(ScriptImprovement.values.map(improvementWire).toSet().length, ScriptImprovement.values.length);
    });

    test('an empty script answer is invalid output', () async {
      final assist = AssistAdapter(makeClient(MockClient((req) async => jsonRes(<String, dynamic>{'result': ''})), FakeIdentity()));
      await expectLater(
        assist.improveScript(script: 'x', mode: ScriptImprovement.simplify, language: 'en', projectId: 'p1', key: 'k-script-2'),
        throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'empty_result')),
      );
    });

    test('a report posts its kind and reference', () async {
      late http.BaseRequest seen;
      await ReportAdapter(makeClient(
        MockClient((req) async {
          seen = req;
          return jsonRes(<String, dynamic>{'ok': true}, 201);
        }),
        FakeIdentity(),
      )).submit('picture', 'shot-42');
      expect(bodyOf(seen), <String, dynamic>{'kind': 'picture', 'ref': 'shot-42'});
    });
  });

  group('remote config', () {
    test('a good answer is used and cached; offline later uses the cache; with no cache the defaults apply', () async {
      final store = FakeStore();
      var online = true;
      final adapter = RemoteConfigAdapter(
        makeClient(
          MockClient((req) async {
            if (!online) throw http.ClientException('offline');
            return jsonRes(<String, dynamic>{'version': 9, 'languages_enabled': <String>['en', 'fr']});
          }),
          FakeIdentity(),
        ),
        store,
      );
      expect((await adapter.fetch()).version, 9);
      expect(store.meta.containsKey(remoteConfigMetaKey), isTrue);

      online = false;
      final fresh = RemoteConfigAdapter(makeClient(MockClient((req) async => throw http.ClientException('offline')), FakeIdentity()), store);
      expect((await fresh.fetch()).languagesEnabled, <String>['en', 'fr']);

      final empty = RemoteConfigAdapter(makeClient(MockClient((req) async => throw http.ClientException('offline')), FakeIdentity()), FakeStore());
      expect((await empty.fetch()).version, empty.current.version);
    });

    test('update required is not hidden by the cache', () async {
      final adapter = RemoteConfigAdapter(
        makeClient(MockClient((req) async => jsonRes(<String, dynamic>{'error': 'update_required'}, 426)), FakeIdentity()),
        FakeStore(),
      );
      await expectLater(adapter.fetch(), throwsA(isA<AppError>()));
    });
  });

  group('web checkout', () {
    test('creating a checkout opens it, and confirm reports the credit once the balance rises', () async {
      var balance = 10;
      Uri? opened;
      final adapter = WebCheckoutAdapter(
        makeClient(
          MockClient((req) async {
            if (req.url.path == '/v1/balance') return jsonRes(<String, dynamic>{'balance': balance});
            expect(bodyOf(req)['product_id'], 'prod_1');
            return jsonRes(<String, dynamic>{'url': 'https://checkout.example/pay/abc', 'id': 'chk1'});
          }),
          FakeIdentity(),
        ),
        launch: (u) async {
          opened = u;
          return true;
        },
        sleep: (d) async => balance = 170, // the webhook lands while we wait
      );
      final uri = await adapter.createCheckout('prod_1');
      expect(uri.host, 'checkout.example');
      expect(opened, uri);
      final result = await adapter.confirm('chk1');
      expect(result.status, CheckoutStatus.credited);
      expect(result.creditsAdded, 160);
    });

    test('if the credit never shows, confirm says it is still processing; an unknown checkout fails', () async {
      final adapter = WebCheckoutAdapter(
        makeClient(
          MockClient((req) async {
            if (req.url.path == '/v1/balance') return jsonRes(<String, dynamic>{'balance': 10});
            return jsonRes(<String, dynamic>{'url': 'https://checkout.example/pay/abc', 'id': 'chk1'});
          }),
          FakeIdentity(),
        ),
        launch: (u) async => true,
        sleep: (d) async {},
        maxPolls: 3,
      );
      await adapter.createCheckout('prod_1');
      expect((await adapter.confirm('chk1')).status, CheckoutStatus.processing);
      expect((await adapter.confirm('nope')).status, CheckoutStatus.failed);
    });

    test('a checkout that cannot be opened is an error, and a malformed answer is invalid output', () async {
      final ok = MockClient((req) async => req.url.path == '/v1/balance' ? jsonRes(<String, dynamic>{'balance': 1}) : jsonRes(<String, dynamic>{'url': 'https://x.example/a', 'id': 'c'}));
      await expectLater(WebCheckoutAdapter(makeClient(ok, FakeIdentity()), launch: (u) async => false).createCheckout('p'), throwsA(isA<AppError>()));
      final bad = MockClient((req) async => req.url.path == '/v1/balance' ? jsonRes(<String, dynamic>{'balance': 1}) : jsonRes(<String, dynamic>{'url': 'nonsense', 'id': ''}));
      await expectLater(WebCheckoutAdapter(makeClient(bad, FakeIdentity()), launch: (u) async => true).createCheckout('p'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'bad_checkout')));
    });
  });

  group('sign-in', () {
    Map<String, dynamic> account() => <String, dynamic>{'signed_in': true, 'email': 'a@b.example', 'method': 'email', 'devices': 2, 'referral_code': 'ABCD2345', 'cartoon_me_attested': true};

    test('a good code signs in: the account is parsed with the Worker field names and the flag is set', () async {
      late http.BaseRequest seen;
      final identity = FakeIdentity();
      final auth = AuthAdapter(
        makeClient(
          MockClient((req) async {
            seen = req;
            return jsonRes(account());
          }),
          identity,
        ),
        identity,
      );
      final s = await auth.verifyCode(email: ' A@B.example ', code: ' 123456 ');
      expect(identity.signedIn, isTrue);
      expect(s.signedIn, isTrue);
      expect(s.deviceCount, 2);
      expect(s.cartoonMeAttested, isTrue);
      expect(s.referralCode, 'ABCD2345');
      expect(bodyOf(seen), <String, dynamic>{'email': 'A@B.example', 'code': '123456'});
    });

    test('a wrong code is badCode and does not mark the device signed in; a link token uses the same route', () async {
      final identity = FakeIdentity();
      final bad = AuthAdapter(makeClient(MockClient((req) async => jsonRes(<String, dynamic>{'error': 'invalid_code'}, 400)), identity), identity);
      await expectLater(bad.verifyCode(email: 'a@b.example', code: '000000'), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.badCode)));
      expect(identity.signedIn, isFalse);

      late http.BaseRequest seen;
      final good = AuthAdapter(
        makeClient(
          MockClient((req) async {
            seen = req;
            return jsonRes(account());
          }),
          identity,
        ),
        identity,
      );
      await good.verifyToken('tok123');
      expect(seen.url.path, '/v1/auth/email/verify');
      expect(bodyOf(seen), <String, dynamic>{'token': 'tok123'});
    });

    test('requesting an email sends the language and a trimmed referral code only when there is one', () async {
      final bodies = <Map<String, dynamic>>[];
      final identity = FakeIdentity();
      final auth = AuthAdapter(
        makeClient(
          MockClient((req) async {
            bodies.add(bodyOf(req));
            return jsonRes(<String, dynamic>{'sent': true});
          }),
          identity,
        ),
        identity,
      );
      await auth.requestEmail(email: 'a@b.example', language: 'ar');
      await auth.requestEmail(email: 'a@b.example', language: 'ar', referralCode: ' ABCD2345 ');
      expect(bodies[0].containsKey('referral_code'), isFalse);
      expect(bodies[1]['referral_code'], 'ABCD2345');
      expect(bodies[0]['language'], 'ar');
    });

    test('Google: no source or a cancelled sign-in is an error; a token is posted as id_token', () async {
      final identity = FakeIdentity();
      final client = makeClient(MockClient((req) async => jsonRes(account())), identity);
      await expectLater(AuthAdapter(client, identity).signInWithGoogle(), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'google_unavailable')));
      await expectLater(AuthAdapter(client, identity, google: _Token(null)).signInWithGoogle(), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'cancelled')));

      late http.BaseRequest seen;
      final ok = AuthAdapter(
        makeClient(
          MockClient((req) async {
            seen = req;
            return jsonRes(account());
          }),
          identity,
        ),
        identity,
        google: _Token('g-token'),
      );
      expect((await ok.signInWithGoogle()).signedIn, isTrue);
      expect(bodyOf(seen), <String, dynamic>{'id_token': 'g-token'});
    });

    test('account() reads signed-out and signed-in answers and keeps the device flag in step', () async {
      final identity = FakeIdentity(signedIn: true);
      var out = true;
      final auth = AuthAdapter(makeClient(MockClient((req) async => jsonRes(out ? <String, dynamic>{'signed_in': false} : account())), identity), identity);
      expect((await auth.account()).signedIn, isFalse);
      expect(identity.signedIn, isFalse);
      out = false;
      expect((await auth.account()).signedIn, isTrue);
      expect(identity.signedIn, isTrue);
    });

    test('sign out clears the flag; delete clears the stored device; devices and removal use the Worker names', () async {
      final seen = <String>[];
      final identity = FakeIdentity(signedIn: true);
      late Map<String, dynamic> removeBody;
      final auth = AuthAdapter(
        makeClient(
          MockClient((req) async {
            seen.add('${req.method} ${req.url.path}');
            if (req.url.path == '/v1/me/devices') {
              return jsonRes(<String, dynamic>{
                'devices': <Map<String, dynamic>>[<String, dynamic>{'id': 'd1', 'platform': 'android', 'last_seen': 1700000000, 'current': true}],
              });
            }
            if (req.url.path == '/v1/me/devices/remove') removeBody = bodyOf(req);
            return jsonRes(<String, dynamic>{'ok': true});
          }),
          identity,
        ),
        identity,
      );
      final devices = await auth.devices();
      expect(devices.single.isCurrent, isTrue);
      expect(devices.single.lastSeen.millisecondsSinceEpoch, 1700000000 * 1000);
      await auth.removeDevice('d2');
      expect(removeBody, <String, dynamic>{'device_id': 'd2'});
      await auth.signOut();
      expect(identity.signedIn, isFalse);
      identity.signedIn = true;
      await auth.deleteAccount();
      expect(seen, contains('DELETE /v1/me'));
      expect(identity.cleared, 1);
    });
  });

  group('referral', () {
    test('the summary uses the Worker field names; the share text carries the code and the home page only', () async {
      final referral = ReferralAdapter(
        makeClient(
          MockClient((req) async => jsonRes(<String, dynamic>{'code': 'ABCD2345', 'referred': 4, 'applied': false, 'pending_credits': 16, 'settled_credits': 32})),
          FakeIdentity(),
        ),
        siteBase: 'https://videomilla.example',
      );
      final s = await referral.summary();
      expect(s.code, 'ABCD2345');
      expect(s.referredCount, 4);
      expect(s.pendingCredits, 16);
      expect(s.settledCredits, 32);
      final text = await referral.shareText();
      expect(text, contains('ABCD2345'));
      expect(text, contains('https://videomilla.example'));
      expect(text.toLowerCase(), isNot(contains('buy')));
      expect(text.toLowerCase(), isNot(contains('checkout')));
    });

    test('applying a code posts it trimmed', () async {
      late http.BaseRequest seen;
      await ReferralAdapter(
        makeClient(
          MockClient((req) async {
            seen = req;
            return jsonRes(<String, dynamic>{'applied': true});
          }),
          FakeIdentity(),
        ),
        siteBase: 'https://x.example',
      ).apply(' ABCD2345 ');
      expect(bodyOf(seen), <String, dynamic>{'code': 'ABCD2345'});
    });
  });

  group('models read the Worker field names', () {
    test('AccountState and ReferralState accept the Worker names and the older names', () {
      expect(AccountState.fromJson(<String, dynamic>{'signed_in': true, 'devices': 3, 'cartoon_me_attested': true}).deviceCount, 3);
      expect(AccountState.fromJson(<String, dynamic>{'signed_in': true, 'device_count': 4}).deviceCount, 4);
      expect(ReferralState.fromJson(<String, dynamic>{'referred': 2}).referredCount, 2);
      expect(ReferralState.fromJson(<String, dynamic>{'referred_count': 5}).referredCount, 5);
      expect(ReferralState.fromJson(<String, dynamic>{'applied': true}).appliedCode, isNotNull);
      expect(ReferralState.fromJson(<String, dynamic>{'applied': false}).appliedCode, isNull);
    });
  });

  group('sounds', () {
    final manifest = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'rain', 'title': 'Soft rain', 'kind': 'ambient', 'seconds': 60, 'file': 'rain.mp3'},
    ];

    SoundAdapter make(http.Client c, FakeStore store, {Future<PickedAudio?> Function()? pick}) =>
        SoundAdapter(store, siteBase: 'https://videomilla.example/', client: c, pickFile: pick);

    test('the library reads a list or an object, caches it, and falls back to the cache offline', () async {
      final store = FakeStore();
      expect((await make(MockClient((req) async => http.Response(jsonEncode(manifest), 200)), store).library()).single.id, 'rain');
      expect((await make(MockClient((req) async => http.Response(jsonEncode(<String, dynamic>{'tracks': manifest}), 200)), FakeStore()).library()).single.id, 'rain');
      expect((await make(MockClient((req) async => throw http.ClientException('offline')), store).library()).single.id, 'rain');
      expect(await make(MockClient((req) async => throw http.ClientException('offline')), FakeStore()).library(), isEmpty);
    });

    test('a track is downloaded once with progress, saved through the store, and then served from the cache', () async {
      final store = FakeStore();
      var downloads = 0;
      final progress = <double>[];
      final sounds = make(
        MockClient.streaming((req, body) async {
          if (req.url.path.endsWith('manifest.json')) return http.StreamedResponse(Stream<List<int>>.value(utf8.encode(jsonEncode(manifest))), 200);
          downloads++;
          return http.StreamedResponse(Stream<List<int>>.fromIterable(<List<int>>[<int>[1, 2], <int>[3, 4]]), 200, contentLength: 4);
        }),
        store,
      );
      final ref = await sounds.fetchTrack('rain', onProgress: progress.add);
      expect(store.media[ref], <int>[1, 2, 3, 4]);
      expect(progress.last, 1);
      expect(await sounds.cachedPath('rain'), ref);
      await sounds.fetchTrack('rain');
      expect(downloads, 1);
      expect(await sounds.cachedPath('other'), isNull);
    });

    test('an unknown track is an error', () async {
      final sounds = make(MockClient((req) async => http.Response(jsonEncode(manifest), 200)), FakeStore());
      await expectLater(sounds.fetchTrack('nope'), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'unknown_track')));
    });

    test('a picked file is kept on the device; empty or oversized files and a cancelled pick are handled', () async {
      final store = FakeStore();
      final client = MockClient((req) async => http.Response('', 404));
      expect(await make(client, store, pick: () async => PickedAudio(name: 'my song (1).mp3', bytes: Uint8List.fromList(<int>[1, 2]))).pickUserFile(), '_sounds/user_my_song__1_.mp3');
      expect(await make(client, store, pick: () async => null).pickUserFile(), isNull);
      await expectLater(make(client, store, pick: () async => PickedAudio(name: 'a.mp3', bytes: Uint8List(0))).pickUserFile(), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'empty_audio')));
      await expectLater(make(client, store, pick: () async => PickedAudio(name: 'a.mp3', bytes: Uint8List(maxUserAudioBytes + 1))).pickUserFile(), throwsA(isA<AppError>().having((e) => e.detail, 'detail', 'too_large')));
    });
  });
}

class _Token implements GoogleIdTokenSource {
  _Token(this.token);
  final String? token;

  @override
  Future<String?> idToken() async => token;
}
