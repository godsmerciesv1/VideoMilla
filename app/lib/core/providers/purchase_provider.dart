import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/credit_pack.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/wallet_provider.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/purchase_service.dart';
import 'package:videomilla/core/services/web_checkout_service.dart';
import 'package:videomilla/utils/formatters.dart';

/// A pack as shown to the person. [priceLabel] is the store's own localized price on Android. On the web the price is
/// the amount Polar will charge ([priceAmount] in cents), formatted for the person's language by [priceLabelFor]; it
/// is null when Polar did not answer, and then the checkout page shows the price.
@immutable
class PackOffer {
  const PackOffer({required this.productId, required this.credits, required this.channel, this.priceLabel, this.priceAmount, this.priceCurrency});

  final String productId;
  final int credits;
  final Channel channel;
  final String? priceLabel;
  final int? priceAmount;
  final String? priceCurrency;

  /// What to print on the pack card, or null when there is no price to show.
  String? priceLabelFor(String? locale) {
    if (priceLabel != null) return priceLabel;
    final a = priceAmount;
    final c = priceCurrency;
    return (a == null || c == null) ? null : formatPrice(a, c, locale: locale);
  }
}

enum PurchasePhase {
  idle,

  /// Purchases are switched off on the server (the `purchases_enabled` flag).
  unavailable,

  /// The person is not signed in. Sign-in is required to buy.
  needsSignIn,
  starting,

  /// Paid but not confirmed yet (a slow payment method).
  pending,

  /// The server is verifying: the credit has not appeared yet.
  processing,
  credited,
  canceled,
  failed,
}

@immutable
class PurchaseView {
  const PurchaseView({this.packs = const <PackOffer>[], this.phase = PurchasePhase.idle, this.creditsAdded, this.productId, this.error});

  final List<PackOffer> packs;
  final PurchasePhase phase;
  final int? creditsAdded;
  final String? productId;
  final AppError? error;

  PurchaseView copyWith({
    List<PackOffer>? packs,
    PurchasePhase? phase,
    int? creditsAdded,
    String? productId,
    AppError? error,
    bool clearError = false,
  }) =>
      PurchaseView(
        packs: packs ?? this.packs,
        phase: phase ?? this.phase,
        creditsAdded: creditsAdded ?? this.creditsAdded,
        productId: productId ?? this.productId,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Buying credits behind one interface (blueprint F160): Play Billing on Android, Polar checkout on the web.
/// Exactly one of the two services is given, so the Play app has no object that can open a web checkout.
class PurchaseProvider {
  PurchaseProvider({
    PurchaseService? purchase,
    WebCheckoutService? webCheckout,
    required this._wallet,
    required this._flags,
    required this._store,
    required this._requireSignIn,
    Future<void> Function(Duration)? sleep,
    this.pollEvery = const Duration(seconds: 3),
    this.maxPolls = 10,
  })  : assert((purchase == null) != (webCheckout == null), 'exactly one purchase path'),
        _purchase = purchase,
        _web = webCheckout,
        _sleep = sleep ?? Future<void>.delayed {
    _sub = _purchase?.updates.listen(_onUpdate);
  }

  final PurchaseService? _purchase;
  final WebCheckoutService? _web;
  final WalletProvider _wallet;
  final FlagsProvider _flags;
  final ProjectStore _store;
  final Future<bool> Function() _requireSignIn;
  final Future<void> Function(Duration) _sleep;
  final Duration pollEvery;
  final int maxPolls;
  StreamSubscription<PurchaseUpdate>? _sub;

  static const String baselineKey = 'checkout_balance_before';

  final ValueNotifier<PurchaseView> view = ValueNotifier<PurchaseView>(const PurchaseView());

  bool get isWeb => _web != null;

  /// The packs for this platform: five on Android, three on the web. The other platform's packs are never shown.
  Future<void> load() async {
    try {
      final List<PackOffer> offers;
      final p = _purchase;
      if (p != null) {
        final products = await p.products();
        offers = <PackOffer>[for (final x in products) PackOffer(productId: x.productId, credits: x.credits, channel: Channel.play, priceLabel: x.priceLabel)];
      } else {
        offers = <PackOffer>[for (final x in _flags.config.value.packsPolar) PackOffer(productId: x.productId, credits: x.credits, channel: Channel.polar, priceAmount: x.priceAmount, priceCurrency: x.priceCurrency)];
      }
      offers.sort((a, b) => a.credits.compareTo(b.credits));
      view.value = view.value.copyWith(packs: offers);
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(error: AppError.offline(detail: '$e'));
    }
  }

  /// The packs as credit packs, for the "smallest pack that covers it" suggestion.
  List<CreditPack> get asCreditPacks => <CreditPack>[for (final o in view.value.packs) CreditPack(productId: o.productId, credits: o.credits, channel: o.channel)];

  /// Starts a purchase. Needs a signed-in account, so a signed-out person is sent to sign-in first (a purchase made
  /// on an unverified wallet could be refunded by the store before it is credited).
  Future<void> buy(String productId) async {
    final phase = view.value.phase;
    if (phase == PurchasePhase.starting || phase == PurchasePhase.pending || phase == PurchasePhase.processing) return;
    if (!_flags.purchasesEnabled) {
      view.value = view.value.copyWith(phase: PurchasePhase.unavailable, productId: productId);
      return;
    }
    if (!await _requireSignIn()) {
      view.value = view.value.copyWith(phase: PurchasePhase.needsSignIn, productId: productId);
      return;
    }
    view.value = view.value.copyWith(phase: PurchasePhase.starting, productId: productId, clearError: true);
    try {
      final p = _purchase;
      if (p != null) {
        await p.purchase(productId);
        // The result arrives on the updates stream.
      } else {
        await _wallet.refresh();
        await _store.writeMeta(baselineKey, '${_wallet.balance}');
        await _web!.createCheckout(productId);
        view.value = view.value.copyWith(phase: PurchasePhase.processing);
      }
    } on AppError catch (e) {
      view.value = view.value.copyWith(phase: PurchasePhase.failed, error: e);
    } on Object catch (e) {
      view.value = view.value.copyWith(phase: PurchasePhase.failed, error: AppError.offline(detail: '$e'));
    }
  }

  void _onUpdate(PurchaseUpdate u) {
    switch (u.status) {
      case PurchaseStatus.pending:
        view.value = view.value.copyWith(phase: PurchasePhase.pending, productId: u.productId);
      case PurchaseStatus.credited:
        view.value = view.value.copyWith(phase: PurchasePhase.credited, productId: u.productId, creditsAdded: u.creditsAdded);
        unawaited(_wallet.refresh());
      case PurchaseStatus.canceled:
        view.value = view.value.copyWith(phase: PurchasePhase.canceled, productId: u.productId);
      case PurchaseStatus.failed:
        view.value = view.value.copyWith(phase: PurchasePhase.failed, productId: u.productId, error: u.error ?? const AppError.offline(detail: 'purchase_failed'));
    }
  }

  /// Re-checks purchases that were paid but not credited (also run at launch). Android only.
  Future<void> restore() async {
    try {
      await _purchase?.restore();
    } on Object {
      // A failed re-check is tried again at the next launch.
    }
  }

  /// The person came back from the web checkout. The page was left for the checkout, so the app may have restarted
  /// and forgotten what it was waiting for: the balance before the checkout was saved, and the credit has arrived
  /// when the balance is above it.
  Future<void> confirmReturn(String checkoutId) async {
    final web = _web;
    if (web == null) return;
    view.value = view.value.copyWith(phase: PurchasePhase.processing, clearError: true);
    try {
      final r = await web.confirm(checkoutId);
      if (r.status == CheckoutStatus.credited) {
        view.value = view.value.copyWith(phase: PurchasePhase.credited, creditsAdded: r.creditsAdded);
        await _wallet.refresh();
        await _store.writeMeta(baselineKey, '');
        return;
      }
      if (r.status == CheckoutStatus.canceled) {
        view.value = view.value.copyWith(phase: PurchasePhase.canceled);
        return;
      }
    } on Object {
      // Fall through to the saved balance.
    }
    final saved = int.tryParse(await _store.readMeta(baselineKey) ?? '');
    if (saved == null) {
      await _wallet.refresh();
      view.value = view.value.copyWith(phase: PurchasePhase.processing);
      return;
    }
    for (var i = 0; i < maxPolls; i++) {
      await _wallet.refresh();
      if (_wallet.balance > saved) {
        view.value = view.value.copyWith(phase: PurchasePhase.credited, creditsAdded: _wallet.balance - saved);
        await _store.writeMeta(baselineKey, '');
        return;
      }
      if (i < maxPolls - 1) await _sleep(pollEvery);
    }
    view.value = view.value.copyWith(phase: PurchasePhase.processing);
  }

  void dismiss() => view.value = view.value.copyWith(phase: PurchasePhase.idle, clearError: true);

  Future<void> dispose() async {
    await _sub?.cancel();
    view.dispose();
  }
}
