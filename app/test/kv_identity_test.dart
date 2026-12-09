import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/services/identity_service.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';
import 'package:videomilla/platform/shared/kv_identity.dart';

void main() {
  late MemoryKvBackend kv;
  var registered = 0;
  late KvIdentity identity;

  setUp(() {
    kv = MemoryKvBackend();
    registered = 0;
    identity = KvIdentity(kv, register: () async {
      registered++;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return Device(id: 'dev$registered', secret: 'sec$registered');
    });
  });

  test('the first call registers a device, and later calls reuse it', () async {
    final a = await identity.ensureDevice();
    final b = await identity.ensureDevice();
    expect(a.id, 'dev1');
    expect(b.id, 'dev1');
    expect(registered, 1);
  });

  test('many calls at once register only one device', () async {
    final all = await Future.wait(<Future<Device>>[for (var i = 0; i < 10; i++) identity.ensureDevice()]);
    expect(registered, 1);
    expect(all.map((d) => d.id).toSet(), <String>{'dev1'});
  });

  test('the credential survives a new instance over the same storage', () async {
    await identity.ensureDevice();
    final again = KvIdentity(kv, register: () async => throw StateError('must not register'));
    expect((await again.ensureDevice()).secret, 'sec1');
  });

  test('a failed registration is not remembered, so the next call tries again', () async {
    var fail = true;
    final flaky = KvIdentity(kv, register: () async {
      if (fail) throw const AppError.offline();
      return const Device(id: 'ok', secret: 'ok');
    });
    await expectLater(flaky.ensureDevice(), throwsA(isA<AppError>()));
    fail = false;
    expect((await flaky.ensureDevice()).id, 'ok');
  });

  test('the signed-in flag is stored, and clear forgets the device and the flag', () async {
    await identity.ensureDevice();
    expect(await identity.isSignedIn(), isFalse);
    await identity.markSignedIn(true);
    expect(await identity.isSignedIn(), isTrue);
    await identity.clear();
    expect(await identity.isSignedIn(), isFalse);
    expect((await identity.ensureDevice()).id, 'dev2');
  });

  test('a signed-in device that lost its credential does not quietly become a new wallet', () async {
    await identity.ensureDevice();
    await identity.markSignedIn(true);
    await kv.delete(KvStores.identity, 'device');
    await expectLater(identity.ensureDevice(), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.session)));
    expect(registered, 1);
    expect(await identity.isSignedIn(), isFalse);
    expect((await identity.ensureDevice()).id, 'dev2'); // after the sign-in prompt, a normal anonymous device
  });

  test('an unreadable stored credential is treated as missing', () async {
    await kv.putString(KvStores.identity, 'device', '{not json');
    expect((await identity.ensureDevice()).id, 'dev1');
  });

  test('replaceDevice stores the new credential', () async {
    await identity.replaceDevice(const Device(id: 'x', secret: 'y'));
    expect((await identity.ensureDevice()).id, 'x');
    expect(registered, 0);
  });
}
