import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Anti-steering is structural (blueprint Section 10): the Play build has no web checkout object and the web build
/// has no Play Billing. The registries cannot be built on the build machine (they need the phone's plugins), so
/// this scans their source.
void main() {
  // Code only: the doc comments are allowed to explain what is left out.
  String read(String path) => File(path).readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');

  test('the Android registry never builds a web checkout', () {
    final src = read('lib/platform/registry_android.dart');
    expect(src, isNot(contains('WebCheckout')));
    expect(src, isNot(contains('web_checkout')));
    expect(src, isNot(contains('package:web/')));
    expect(src, isNot(contains('polar')));
    expect(src, contains('BillingAdapter'));
    expect(src, isNot(contains('webCheckout:')));
  });

  test('the web registry never builds Play Billing or any Android-only code', () {
    final src = read('lib/platform/registry_web.dart');
    expect(src, isNot(contains('BillingAdapter')));
    expect(src, isNot(contains('play_store')));
    expect(src, isNot(contains('platform/android/')));
    expect(src, isNot(contains('purchase:')));
    expect(src, contains('WebCheckoutAdapter'));
  });

  test('no Android file imports a web-only library, and no web file imports dart:io', () {
    for (final f in Directory('lib/platform/android').listSync().whereType<File>()) {
      final src = f.readAsStringSync();
      expect(src, isNot(contains('dart:js_interop')), reason: f.path);
      expect(src, isNot(contains('package:web/')), reason: f.path);
    }
    for (final f in Directory('lib/platform/web').listSync().whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains("import 'dart:io'")), reason: f.path);
    }
  });

  test('core stays free of platform libraries', () {
    for (final e in Directory('lib/core').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final src = e.readAsStringSync();
      expect(src, isNot(contains("import 'dart:io'")), reason: e.path);
      expect(src, isNot(contains('dart:js_interop')), reason: e.path);
    }
  });
}
