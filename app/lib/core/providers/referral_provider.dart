import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/referral_state.dart';
import 'package:videomilla/core/services/referral_service.dart';

@immutable
class ReferralView {
  const ReferralView({this.state = const ReferralState(), this.busy = false, this.error, this.applied = false});

  final ReferralState state;
  final bool busy;
  final AppError? error;

  /// A code was accepted in this session.
  final bool applied;
}

/// The referral code, counts, applying a code and the neutral share text (blueprint F306).
class ReferralProvider {
  ReferralProvider(this._service);

  final ReferralService _service;
  final ValueNotifier<ReferralView> view = ValueNotifier<ReferralView>(const ReferralView());

  /// Codes use A to Z (no I or O) and 2 to 9, eight symbols.
  static String normalize(String input) => input.replaceAll(RegExp(r'[\s-]+'), '').toUpperCase();

  static bool looksValid(String input) => RegExp(r'^[A-HJ-NP-Z2-9]{8}$').hasMatch(normalize(input));

  Future<void> load() async {
    try {
      final s = await _service.summary();
      view.value = ReferralView(state: s, applied: view.value.applied);
    } on AppError catch (e) {
      view.value = ReferralView(state: view.value.state, error: e, applied: view.value.applied);
    } on Object catch (e) {
      view.value = ReferralView(state: view.value.state, error: AppError.offline(detail: '$e'), applied: view.value.applied);
    }
  }

  /// Applies a code typed by a new account. A badly formed code is refused without asking the server.
  Future<bool> apply(String code) async {
    if (view.value.busy) return false;
    if (!looksValid(code)) {
      view.value = ReferralView(state: view.value.state, error: const AppError.badCode(detail: 'referral_format'));
      return false;
    }
    view.value = ReferralView(state: view.value.state, busy: true);
    try {
      await _service.apply(normalize(code));
      view.value = ReferralView(state: view.value.state, applied: true);
      await load();
      return true;
    } on AppError catch (e) {
      view.value = ReferralView(state: view.value.state, error: e);
    } on Object catch (e) {
      view.value = ReferralView(state: view.value.state, error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  /// The share sentence. Null when the server could not give it.
  Future<String?> shareText() async {
    try {
      return await _service.shareText();
    } on Object {
      return null;
    }
  }

  void dispose() => view.dispose();
}
