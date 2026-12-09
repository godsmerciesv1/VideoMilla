import 'package:videomilla/platform/shared/device_registration.dart';
import 'package:videomilla/platform/shared/kv_identity.dart';
import 'package:videomilla/platform/web/indexed_db_backend.dart';

/// The device credential and the signed-in flag in browser storage (blueprint F124). Browser storage is weaker
/// than the Android keystore, so nothing secret beyond the device credential is kept here.
class WebIdentity extends KvIdentity {
  WebIdentity({required String baseUrl, required String version, IndexedDbBackend? backend})
      : super(
          backend ?? IndexedDbBackend(),
          register: () => registerAnonymousDevice(baseUrl: baseUrl, platform: 'web', version: version),
        );
}
