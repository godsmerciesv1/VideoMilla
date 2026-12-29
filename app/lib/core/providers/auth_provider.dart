import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/account_state.dart';
import 'package:videomilla/core/services/auth_service.dart';

@immutable
class AuthView {
  const AuthView({
    this.account = const AccountState.anonymous(),
    this.busy = false,
    this.pendingEmail,
    this.codeSentAt,
    this.devices = const <SignedInDevice>[],
    this.signInRequested = false,
    this.sessionEnded = false,
    this.error,
  });

  final AccountState account;
  final bool busy;

  /// The address a login email was sent to, while the person types the code.
  final String? pendingEmail;
  final DateTime? codeSentAt;
  final List<SignedInDevice> devices;

  /// A screen asked for sign-in (before a purchase, for example): the sign-in sheet should be open.
  final bool signInRequested;

  /// The sheet was opened because this device was signed out elsewhere ("You were signed out").
  final bool sessionEnded;
  final AppError? error;

  bool get signedIn => account.signedIn;

  AuthView copyWith({
    AccountState? account,
    bool? busy,
    String? pendingEmail,
    DateTime? codeSentAt,
    bool clearPending = false,
    List<SignedInDevice>? devices,
    bool? signInRequested,
    bool? sessionEnded,
    AppError? error,
    bool clearError = false,
  }) =>
      AuthView(
        account: account ?? this.account,
        busy: busy ?? this.busy,
        pendingEmail: clearPending ? null : (pendingEmail ?? this.pendingEmail),
        codeSentAt: clearPending ? null : (codeSentAt ?? this.codeSentAt),
        devices: devices ?? this.devices,
        signInRequested: signInRequested ?? this.signInRequested,
        sessionEnded: sessionEnded ?? this.sessionEnded,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Accounts and sign-in (blueprint F305). Anonymous until the first purchase; sign-in is required to buy.
class AuthProvider {
  AuthProvider(this._service, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final AuthService _service;
  final DateTime Function() _now;
  final ValueNotifier<AuthView> view = ValueNotifier<AuthView>(const AuthView());
  Completer<bool>? _waiting;

  /// A login email can be asked for again after this long.
  static const Duration resendAfter = Duration(seconds: 30);

  bool get signedIn => view.value.signedIn;

  bool get canResend {
    final at = view.value.codeSentAt;
    return at != null && _now().difference(at) >= resendAfter;
  }

  static bool looksLikeEmail(String s) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]{2,}$').hasMatch(s.trim());

  static bool looksLikeCode(String s) => RegExp(r'^\d{6}$').hasMatch(s.trim());

  Future<void> load() async {
    try {
      final a = await _service.account();
      view.value = view.value.copyWith(account: a);
    } on Object {
      // An anonymous device may have no account to read. That is the normal case.
    }
  }

  /// Before any purchase: true when signed in. Otherwise the sign-in sheet is requested and this waits for the
  /// outcome (true after a sign-in, false if the person closes the sheet).
  Future<bool> requireSignIn() {
    if (signedIn) return Future<bool>.value(true);
    final w = _waiting ??= Completer<bool>();
    view.value = view.value.copyWith(signInRequested: true, clearError: true);
    return w.future;
  }

  /// The person closed the sign-in sheet.
  void cancelSignIn() {
    view.value = view.value.copyWith(signInRequested: false, sessionEnded: false, clearPending: true, clearError: true);
    _finishWaiting(false);
  }

  void _finishWaiting(bool ok) {
    final w = _waiting;
    _waiting = null;
    if (w != null && !w.isCompleted) w.complete(ok);
  }

  /// Called with any error a service raised. A signed-out device opens the sign-in sheet with a short message.
  /// No new wallet is made behind the person's back.
  void noteError(Object error) {
    if (error is AppError && error.kind == ErrorKind.session) {
      view.value = view.value.copyWith(
        account: const AccountState.anonymous(),
        devices: const <SignedInDevice>[],
        signInRequested: true,
        sessionEnded: true,
      );
    }
  }

  Future<bool> requestEmail(String email, {required String language, String? referralCode}) async {
    final address = email.trim().toLowerCase();
    if (!looksLikeEmail(address)) {
      view.value = view.value.copyWith(error: const AppError.badCode(detail: 'email_format'));
      return false;
    }
    if (view.value.busy) return false;
    view.value = view.value.copyWith(busy: true, clearError: true);
    try {
      await _service.requestEmail(email: address, language: language, referralCode: referralCode);
      view.value = view.value.copyWith(busy: false, pendingEmail: address, codeSentAt: _now());
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(busy: false, error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(busy: false, error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  Future<bool> verifyCode(String code) async {
    final email = view.value.pendingEmail;
    if (email == null) return false;
    if (!looksLikeCode(code)) {
      view.value = view.value.copyWith(error: const AppError.badCode(detail: 'code_format'));
      return false;
    }
    return _signIn(() => _service.verifyCode(email: email, code: code.trim()));
  }

  /// The link from the login email, on the web (`#/auth?token=...`).
  Future<bool> verifyToken(String token) => _signIn(() => _service.verifyToken(token));

  Future<bool> signInWithGoogle() => _signIn(_service.signInWithGoogle);

  Future<bool> _signIn(Future<AccountState> Function() call) async {
    if (view.value.busy) return false;
    view.value = view.value.copyWith(busy: true, clearError: true);
    try {
      final a = await call();
      view.value = view.value.copyWith(
        account: a,
        busy: false,
        signInRequested: false,
        sessionEnded: false,
        clearPending: true,
      );
      _finishWaiting(true);
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(busy: false, error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(busy: false, error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  /// This device gets a fresh anonymous wallet; the account is untouched.
  /// The magic link's token, after the person has tapped to confirm (decision D-166).
  Future<bool> verifyToken(String token) => _signIn(() => _service.verifyToken(token));

  Future<bool> signOut() async {
    try {
      await _service.signOut();
      view.value = view.value.copyWith(account: const AccountState.anonymous(), devices: const <SignedInDevice>[], clearError: true);
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  Future<bool> deleteAccount() async {
    try {
      await _service.deleteAccount();
      view.value = view.value.copyWith(account: const AccountState.anonymous(), devices: const <SignedInDevice>[], clearError: true);
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  Future<void> loadDevices() async {
    try {
      final d = await _service.devices();
      view.value = view.value.copyWith(devices: d);
    } on AppError catch (e) {
      noteError(e);
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.offline(detail: '$e'));
    }
  }

  /// Cartoon Me consent. True once the server has recorded it.
  Future<bool> attestAdult() async {
    try {
      await _service.attestAdult();
      view.value = view.value.copyWith(account: view.value.account.copyWith(cartoonMeAttested: true));
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  Future<bool> removeDevice(String id) async {
    try {
      await _service.removeDevice(id);
      await loadDevices();
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  void dispose() {
    _finishWaiting(false);
    view.dispose();
  }
}
