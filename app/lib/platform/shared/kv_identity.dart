// ignore_for_file: prefer_initializing_formals, use_super_parameters
import 'dart:async';
import 'dart:convert';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/services/identity_service.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';

/// The device credential and the signed-in flag, kept in a [KvBackend] (blueprint F124; the Android keystore
/// version is F134). [register] asks the server for a new anonymous device when none is stored.
///
/// Rules: two calls at once register only one device. If this device was signed in and its credential is gone,
/// it does not quietly become a new anonymous wallet: it raises `sessionEnded` once so the person is asked to
/// sign in, and the next call registers normally.
class KvIdentity implements IdentityService {
  KvIdentity(this._kv, {required Future<Device> Function() register}) : _register = register;

  final KvBackend _kv;
  final Future<Device> Function() _register;
  Future<Device>? _pending;

  static const String _deviceKey = 'device';
  static const String _signedInKey = 'signed_in';

  Future<Device?> _stored() async {
    final text = await _kv.getString(KvStores.identity, _deviceKey);
    if (text == null) return null;
    try {
      final j = jsonDecode(text);
      if (j is Map<String, dynamic> && j['id'] is String && j['secret'] is String) {
        return Device(id: j['id'] as String, secret: j['secret'] as String);
      }
    } on FormatException {
      // unreadable: treated as missing
    }
    return null;
  }

  Future<void> _save(Device d) =>
      _kv.putString(KvStores.identity, _deviceKey, jsonEncode(<String, String>{'id': d.id, 'secret': d.secret}));

  @override
  Future<Device> ensureDevice() async {
    final existing = await _stored();
    if (existing != null) return existing;
    if (await isSignedIn()) {
      await markSignedIn(false);
      throw const AppError.sessionEnded(detail: 'credential_lost');
    }
    return _pending ??= _registerOnce();
  }

  Future<Device> _registerOnce() async {
    try {
      final device = await _register();
      await _save(device);
      return device;
    } finally {
      _pending = null;
    }
  }

  @override
  Future<void> replaceDevice(Device device) => _save(device);

  @override
  Future<void> markSignedIn(bool value) =>
      _kv.putString(KvStores.identity, _signedInKey, value ? '1' : '0');

  @override
  Future<bool> isSignedIn() async => await _kv.getString(KvStores.identity, _signedInKey) == '1';

  @override
  Future<void> clear() async {
    await _kv.delete(KvStores.identity, _deviceKey);
    await _kv.delete(KvStores.identity, _signedInKey);
  }
}
