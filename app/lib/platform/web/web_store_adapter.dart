import 'dart:async';
import 'dart:js_interop';

import 'package:videomilla/platform/shared/backend_project_store.dart';
import 'package:videomilla/platform/web/indexed_db_backend.dart';
import 'package:web/web.dart' as web;

/// The project store on IndexedDB (blueprint F123). Browser storage can be cleared or evicted, so after opening
/// it asks the browser to keep the data ("persistent storage"). If the browser refuses, nothing breaks; the
/// storage screen shows the quota. Private browsing makes IndexedDB fail, and the store then runs in memory
/// with the warning banner.
class WebProjectStore extends BackendProjectStore {
  WebProjectStore({IndexedDbBackend? backend}) : super(backend ?? IndexedDbBackend());

  @override
  Future<void> open() async {
    await super.open();
    if (!degraded) unawaited(_requestPersistence());
  }

  Future<void> _requestPersistence() async {
    try {
      await web.window.navigator.storage.persist().toDart;
    } on Object {
      // Not supported or refused: the data is simply not protected from eviction.
    }
  }
}
