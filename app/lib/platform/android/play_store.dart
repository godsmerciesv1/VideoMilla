import 'dart:async';

import 'package:in_app_purchase/in_app_purchase.dart' as iap;

/// A pack as Google Play lists it.
class StoreProduct {
  const StoreProduct({required this.id, required this.price});
  final String id;

  /// The store's own localized price string.
  final String price;
}

enum PlayState { pending, purchased, restored, canceled, error }

/// One purchase the store reports.
class PlayPurchase {
  const PlayPurchase({required this.productId, required this.token, required this.state, this.errorCode, this.handle});
  final String productId;

  /// The purchase token the server verifies.
  final String token;
  final PlayState state;
  final String? errorCode;

  /// The plugin's own object, handed back to [PlayStore.complete].
  final Object? handle;
}

/// Google Play Billing as the adapter needs it. The real one wraps `in_app_purchase`; tests use a fake.
abstract interface class PlayStore {
  Future<bool> isAvailable();
  Future<List<StoreProduct>> queryProducts(Set<String> ids);

  /// Opens the payment sheet. The result arrives on [purchases]. Auto-consume is off: the server consumes.
  Future<void> buy(String productId);
  Future<void> restore();
  Future<void> complete(PlayPurchase purchase);
  Stream<List<PlayPurchase>> get purchases;
}

class InAppPlayStore implements PlayStore {
  InAppPlayStore([iap.InAppPurchase? plugin]) : _iap = plugin ?? iap.InAppPurchase.instance;

  final iap.InAppPurchase _iap;
  final Map<String, iap.ProductDetails> _details = <String, iap.ProductDetails>{};

  @override
  Future<bool> isAvailable() => _iap.isAvailable();

  @override
  Future<List<StoreProduct>> queryProducts(Set<String> ids) async {
    final response = await _iap.queryProductDetails(ids);
    for (final d in response.productDetails) {
      _details[d.id] = d;
    }
    return <StoreProduct>[for (final d in response.productDetails) StoreProduct(id: d.id, price: d.price)];
  }

  @override
  Future<void> buy(String productId) async {
    var d = _details[productId];
    if (d == null) {
      await queryProducts(<String>{productId});
      d = _details[productId];
    }
    if (d == null) throw StateError('unknown product $productId');
    await _iap.buyConsumable(purchaseParam: iap.PurchaseParam(productDetails: d), autoConsume: false);
  }

  @override
  Future<void> restore() => _iap.restorePurchases();

  @override
  Future<void> complete(PlayPurchase purchase) async {
    final raw = purchase.handle;
    if (raw is iap.PurchaseDetails) await _iap.completePurchase(raw);
  }

  @override
  Stream<List<PlayPurchase>> get purchases => _iap.purchaseStream.map(
        (list) => <PlayPurchase>[
          for (final p in list)
            PlayPurchase(
              productId: p.productID,
              token: p.verificationData.serverVerificationData,
              state: switch (p.status) {
                iap.PurchaseStatus.pending => PlayState.pending,
                iap.PurchaseStatus.purchased => PlayState.purchased,
                iap.PurchaseStatus.restored => PlayState.restored,
                iap.PurchaseStatus.canceled => PlayState.canceled,
                iap.PurchaseStatus.error => PlayState.error,
              },
              errorCode: p.error?.code,
              handle: p,
            ),
        ],
      );
}
