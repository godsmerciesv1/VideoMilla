import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:videomilla/core/services/identity_service.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// An in-memory identity. Registering a device gives `dev1`/`sec1`, then `dev2`/`sec2`, and so on.
class FakeIdentity implements IdentityService {
  FakeIdentity({this.signedIn = false});

  bool signedIn;
  int registered = 0;
  int cleared = 0;
  Device? device;

  @override
  Future<Device> ensureDevice() async {
    if (device == null) {
      registered++;
      device = Device(id: 'dev$registered', secret: 'sec$registered');
    }
    return device!;
  }

  @override
  Future<void> replaceDevice(Device d) async => device = d;

  @override
  Future<void> markSignedIn(bool value) async => signedIn = value;

  @override
  Future<bool> isSignedIn() async => signedIn;

  @override
  Future<void> clear() async {
    cleared++;
    device = null;
    signedIn = false;
  }
}

/// The parts of the store the adapters use: settings and media. Everything else is not needed here.
class FakeStore implements ProjectStore {
  final Map<String, String> meta = <String, String>{};
  final Map<String, Uint8List> media = <String, Uint8List>{};

  @override
  Future<void> writeMeta(String key, String value) async => meta[key] = value;

  @override
  Future<String?> readMeta(String key) async => meta[key];

  @override
  Future<String> putMedia(String projectId, String name, Uint8List bytes) async {
    final ref = '$projectId/$name';
    media[ref] = bytes;
    return ref;
  }

  @override
  Future<Uint8List?> readMedia(String ref) async => media[ref];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

http.Response jsonRes(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: <String, String>{'content-type': 'application/json'});

WorkerClient makeClient(http.Client client, FakeIdentity identity, {List<Duration>? sleeps}) => WorkerClient(
      baseUrl: 'https://api.test',
      identity: identity,
      version: '1.2.3',
      client: client,
      sleep: (Duration d) async => sleeps?.add(d),
    );

Map<String, dynamic> bodyOf(http.BaseRequest request) =>
    jsonDecode((request as http.Request).body) as Map<String, dynamic>;
