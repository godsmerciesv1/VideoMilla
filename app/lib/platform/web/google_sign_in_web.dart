import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:videomilla/core/services/auth_service.dart';
import 'package:web/web.dart' as web;

const String _gsiScript = 'https://accounts.google.com/gsi/client';

/// Sign in with Google on the web through Google Identity Services (blueprint F303). It shows Google's own
/// prompt and returns the ID token, which the Worker verifies. [clientId] is the web OAuth client id from the
/// Google Cloud project. With no client id, or if the person dismisses the prompt, it returns null.
///
/// Unproven until gate G16: it needs the real client id, and the prompt's behaviour differs by browser.
class GoogleSignInWeb implements GoogleIdTokenSource {
  GoogleSignInWeb({required this.clientId, this.timeout = const Duration(seconds: 90)});

  final String clientId;
  final Duration timeout;
  Future<void>? _script;

  Future<void> _loadScript() => _script ??= () {
        final done = Completer<void>();
        final script = web.document.createElement('script') as web.HTMLScriptElement
          ..src = _gsiScript
          ..setAttribute('async', '');
        script.onload = ((web.Event _) {
          if (!done.isCompleted) done.complete();
        }).toJS;
        script.onerror = ((web.Event _) {
          if (!done.isCompleted) done.completeError(StateError('google script blocked'));
        }).toJS;
        web.document.head?.append(script);
        return done.future;
      }();

  @override
  Future<String?> idToken() async {
    if (clientId.isEmpty) return null;
    try {
      await _loadScript();
    } on Object {
      _script = null;
      return null;
    }
    final result = Completer<String?>();
    try {
      final accounts = globalContext.getProperty<JSObject>('google'.toJS).getProperty<JSObject>('accounts'.toJS);
      final id = accounts.getProperty<JSObject>('id'.toJS);
      final config = JSObject()
        ..setProperty('client_id'.toJS, clientId.toJS)
        ..setProperty('cancel_on_tap_outside'.toJS, false.toJS)
        ..setProperty(
          'callback'.toJS,
          ((JSObject response) {
            final credential = response.getProperty<JSString?>('credential'.toJS);
            if (!result.isCompleted) result.complete(credential?.toDart);
          }).toJS,
        );
      id.callMethod<JSAny?>('initialize'.toJS, config);
      id.callMethod<JSAny?>(
        'prompt'.toJS,
        ((JSObject moment) {
          try {
            final hidden = moment.callMethod<JSBoolean>('isNotDisplayed'.toJS).toDart || moment.callMethod<JSBoolean>('isSkippedMoment'.toJS).toDart;
            if (hidden && !result.isCompleted) result.complete(null);
          } on Object {
            // Newer browsers report moments differently; the timeout below covers a prompt that never answers.
          }
        }).toJS,
      );
    } on Object {
      return null;
    }
    return result.future.timeout(timeout, onTimeout: () => null);
  }
}
