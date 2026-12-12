import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:videomilla/platform/shared/device_registration.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';
import 'package:videomilla/platform/shared/kv_identity.dart';

/// Text storage the identity needs. The real one is the Android keystore (flutter_secure_storage); tests use a map.
abstract interface class SecureTextStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<Map<String, String>> readAll();
}

class FlutterSecureTextStore implements SecureTextStore {
  FlutterSecureTextStore([FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _s;

  @override
  Future<String?> read(String key) => _s.read(key: key);

  @override
  Future<void> write(String key, String value) => _s.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _s.delete(key: key);

  @override
  Future<Map<String, String>> readAll() => _s.readAll();
}

/// A [KvBackend] over secure text storage. Only text is supported: the identity keeps nothing else.
class SecureKvBackend implements KvBackend {
  SecureKvBackend(this._store);

  final SecureTextStore _store;

  String _k(String store, String key) => '$store/$key';

  @override
  Future<void> open() async {}

  @override
  Future<String?> getString(String store, String key) => _store.read(_k(store, key));

  @override
  Future<void> putString(String store, String key, String value) => _store.write(_k(store, key), value);

  @override
  Future<void> delete(String store, String key) => _store.delete(_k(store, key));

  @override
  Future<List<String>> keys(String store, {String prefix = ''}) async {
    final head = '$store/';
    return <String>[
      for (final k in (await _store.readAll()).keys)
        if (k.startsWith(head) && k.substring(head.length).startsWith(prefix)) k.substring(head.length),
    ];
  }

  @override
  Future<Uint8List?> getBytes(String store, String key) async => throw UnsupportedError('secure storage holds text only');

  @override
  Future<void> putBytes(String store, String key, Uint8List value) async => throw UnsupportedError('secure storage holds text only');
}

/// The device credential and the signed-in flag in the Android keystore (blueprint F134). Nothing else secret is
/// stored. If the credential is lost while the device was signed in, [KvIdentity] raises `sessionEnded` instead
/// of quietly starting a new wallet.
class AndroidIdentity extends KvIdentity {
  AndroidIdentity({required String baseUrl, required String version, SecureTextStore? store})
      : super(
          SecureKvBackend(store ?? FlutterSecureTextStore()),
          register: () => registerAnonymousDevice(baseUrl: baseUrl, platform: 'android', version: version),
        );
}
