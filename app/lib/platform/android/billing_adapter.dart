import 'dart:async';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/credit_pack.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/services/purchase_service.dart';
import 'package:videomilla/platform/android/play_store.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Google Play Billing (blueprint F136), the only Play Billing code in the app.
///
/// A paid purchase is sent to `POST /v1/purchase/play`; the server checks it with Google, credits the wallet once
/// and consumes the purchase. Only after the server confirms does the app complete the purchase with the plugin.
/// A purchase that is paid but not yet credited (the app was closed, the network failed, the wallet was not signed
/// in) stays with Google and is picked up again by [restore], which also runs at launch.
class BillingAdapter implements PurchaseService {
  BillingAdapter(this._client, this._store, {required List<CreditPack> Function() packs}) : _packs = packs {
    _sub = _store.purchases.listen(_onPurchases);
  }

  final WorkerClient _client;
  final PlayStore _store;
  final List<CreditPack> Function() _packs;
  final StreamController<PurchaseUpdate> _updates = StreamController<PurchaseUpdate>.broadcast();
  final Set<String> _inFlight = <String>{};
  StreamSubscription<List<PlayPurchase>>? _sub;

  @override
  Stream<PurchaseUpdate> get updates => _updates.stream;

  @override
  Future<List<PurchaseProduct>> products() async {
    if (!await _store.isAvailable()) throw const AppError.offline(detail: 'play_unavailable');
    final packs = _packs();
    if (packs.isEmpty) return const <PurchaseProduct>[];
    final found = await _store.queryProducts(<String>{for (final p in packs) p.productId});
    final prices = <String, String>{for (final f in found) f.id: f.price};
    return <PurchaseProduct>[
      for (final p in packs)
        if (prices[p.productId] != null) PurchaseProduct(productId: p.productId, credits: p.credits, priceLabel: prices[p.productId]!),
    ];
  }

  @override
  Future<void> purchase(String productId) async {
    if (!await _store.isAvailable()) throw const AppError.offline(detail: 'play_unavailable');
    try {
      await _store.buy(productId);
    } on AppError {
      rethrow;
    } on Object {
      throw AppError.invalidOutput(retriable: false, detail: 'play_buy_failed:$productId');
    }
  }

  @override
  Future<void> restore() async {
    if (!await _store.isAvailable()) return;
    try {
      await _store.restore();
    } on Object {
      // Nothing to restore, or the store is busy: the next launch tries again.
    }
  }

  void _onPurchases(List<PlayPurchase> list) {
    for (final p in list) {
      unawaited(_handle(p));
    }
  }

  Future<void> _handle(PlayPurchase p) async {
    switch (p.state) {
      case PlayState.pending:
        _updates.add(PurchaseUpdate(productId: p.productId, status: PurchaseStatus.pending));
      case PlayState.canceled:
        _updates.add(PurchaseUpdate(productId: p.productId, status: PurchaseStatus.canceled));
      case PlayState.error:
        _updates.add(PurchaseUpdate(
          productId: p.productId,
          status: PurchaseStatus.failed,
          error: AppError.busy(detail: 'play_error:${p.errorCode ?? 'unknown'}'),
        ));
      case PlayState.purchased:
      case PlayState.restored:
        await _verify(p);
    }
  }

  Future<void> _verify(PlayPurchase p) async {
    if (p.token.isEmpty || !_inFlight.add(p.token)) return; // already being verified
    try {
      final json = await _client.postJson(
        '/purchase/play',
        <String, dynamic>{'product_id': p.productId, 'purchase_token': p.token},
        timeout: WorkerTimeouts.standard,
      );
      final status = readString(json['status']);
      if (status == 'pending') {
        _updates.add(PurchaseUpdate(productId: p.productId, status: PurchaseStatus.pending));
        return; // not completed: Google has not settled the payment yet
      }
      if (status != 'credited' && status != 'already_credited') {
        _updates.add(PurchaseUpdate(
          productId: p.productId,
          status: PurchaseStatus.failed,
          error: AppError.invalidOutput(retriable: false, detail: 'purchase_$status'),
        ));
        return;
      }
      try {
        await _store.complete(p);
      } on Object {
        // The server already consumed it; a failed local completion changes nothing for the wallet.
      }
      final credits = status == 'credited' ? readInt(json['credits']) : null;
      _updates.add(PurchaseUpdate(productId: p.productId, status: PurchaseStatus.credited, creditsAdded: credits));
    } on AppError catch (e) {
      // Not completed, so Google keeps the purchase and restore() brings it back.
      _updates.add(PurchaseUpdate(productId: p.productId, status: PurchaseStatus.failed, error: e));
    } finally {
      _inFlight.remove(p.token);
    }
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    await _updates.close();
  }
}
