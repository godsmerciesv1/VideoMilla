import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/ledger_math.dart';
import 'package:videomilla/core/models/credit_pack.dart';
import 'package:videomilla/core/models/wallet_state.dart';
import 'package:videomilla/core/services/credits_service.dart';

@immutable
class WalletView {
  const WalletView({this.state = const WalletState.empty(), this.error, this.loaded = false});

  final WalletState state;

  /// The last refresh failed. The balance shown is the last one that was read.
  final AppError? error;

  /// A balance has been read at least once.
  final bool loaded;

  @override
  bool operator ==(Object other) =>
      other is WalletView && other.state == state && other.error == error && other.loaded == loaded;

  @override
  int get hashCode => Object.hash(state, error, loaded);
}

/// The balance, the debt flag and the price preview (blueprint F159).
class WalletProvider {
  WalletProvider(this._credits);

  final CreditsService _credits;
  final ValueNotifier<WalletView> view = ValueNotifier<WalletView>(const WalletView());
  Future<void>? _inFlight;

  int get balance => view.value.state.balance;
  bool get hasDebt => view.value.state.hasDebt;
  bool get everPurchased => view.value.state.everPurchased;

  /// Reads the balance. Calls made while a read is running share it.
  Future<void> refresh() => _inFlight ??= _read().whenComplete(() => _inFlight = null);

  Future<void> _read() async {
    final before = view.value;
    try {
      final state = await _credits.balance();
      view.value = WalletView(state: state, loaded: true);
    } on AppError catch (e) {
      view.value = WalletView(state: before.state, error: e, loaded: before.loaded);
    } on Object catch (e) {
      view.value = WalletView(state: before.state, error: AppError.offline(detail: '$e'), loaded: before.loaded);
    }
  }

  /// What an action will cost and what is left. Spending is blocked while credits are owed.
  CostPreview preview(int cost) => previewCost(cost: cost, balance: balance);

  /// The smallest pack that covers a shortfall, for the sheet that offers one.
  CreditPack? packFor(CostPreview preview, List<CreditPack> packs) =>
      preview.shortBy == 0 ? null : smallestCoveringPack(preview.shortBy, packs);

  void dispose() => view.dispose();
}
