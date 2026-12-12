import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/credit_pack.dart';
import 'package:videomilla/core/services/purchase_service.dart';
import 'package:videomilla/platform/android/billing_adapter.dart';
import 'package:videomilla/platform/android/play_store.dart';

import 'support/fakes.dart';

class FakePlayStore implements PlayStore {
  final StreamController<List<PlayPurchase>> controller = StreamController<List<PlayPurchase>>.broadcast();
  bool available = true;
  Map<String, String> prices = <String, String>{'p.credits_160': r'$4.99', 'p.credits_350': r'$9.99'};
  final List<String> bought = <String>[];
  final List<PlayPurchase> completed = <PlayPurchase>[];
  int restores = 0;
  bool completeThrows = false;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<List<StoreProduct>> queryProducts(Set<String> ids) async => <StoreProduct>[
        for (final e in prices.entries)
          if (ids.contains(e.key)) StoreProduct(id: e.key, price: e.value),
      ];

  @override
  Future<void> buy(String productId) async => bought.add(productId);

  @override
  Future<void> restore() async => restores++;

  @override
  Future<void> complete(PlayPurchase purchase) async {
    if (completeThrows) throw StateError('complete failed');
    completed.add(purchase);
  }

  @override
  Stream<List<PlayPurchase>> get purchases => controller.stream;
}

const List<CreditPack> packs = <CreditPack>[
  CreditPack(productId: 'p.credits_160', credits: 160, channel: Channel.play),
  CreditPack(productId: 'p.credits_350', credits: 350, channel: Channel.play),
  CreditPack(productId: 'p.credits_750', credits: 750, channel: Channel.play),
];

PlayPurchase paid(String token, {PlayState state = PlayState.purchased, String product = 'p.credits_160'}) =>
    PlayPurchase(productId: product, token: token, state: state);

void main() {
  late FakePlayStore store;
  late List<http.Request> requests;
  late List<http.Response> replies;
  late BillingAdapter adapter;
  late List<PurchaseUpdate> updates;

  Future<void> settle() => pumpEventQueue(times: 100);

  setUp(() {
    store = FakePlayStore();
    requests = <http.Request>[];
    replies = <http.Response>[];
    final client = makeClient(
      MockClient((req) async {
        requests.add(req);
        return replies.isEmpty ? jsonRes(<String, dynamic>{'status': 'credited', 'credits': 160}) : replies.removeAt(0);
      }),
      FakeIdentity(signedIn: true),
    );
    adapter = BillingAdapter(client, store, packs: () => packs);
    updates = <PurchaseUpdate>[];
    adapter.updates.listen(updates.add);
  });

  tearDown(() async => adapter.dispose());

  group('products', () {
    test('lists the packs the store knows, with the store price', () async {
      final list = await adapter.products();
      expect(<String>[for (final p in list) p.productId], <String>['p.credits_160', 'p.credits_350']);
      expect(list.first.priceLabel, r'$4.99');
      expect(list.first.credits, 160);
    });

    test('an unavailable store is an offline error', () async {
      store.available = false;
      await expectLater(adapter.products(), throwsA(isA<AppError>().having((e) => e.kind, 'kind', ErrorKind.offline)));
    });
  });

  group('buying', () {
    test('purchase opens the store sheet for that product', () async {
      await adapter.purchase('p.credits_350');
      expect(store.bought, <String>['p.credits_350']);
    });

    test('an unavailable store refuses', () async {
      store.available = false;
      await expectLater(adapter.purchase('p.credits_350'), throwsA(isA<AppError>()));
      expect(store.bought, isEmpty);
    });
  });

  group('a paid purchase', () {
    test('is verified by the server, completed, and reported as credited', () async {
      store.controller.add(<PlayPurchase>[paid('tok1')]);
      await settle();
      expect(requests, hasLength(1));
      expect(requests.single.url.path, endsWith('/purchase/play'));
      expect(bodyOf(requests.single), <String, dynamic>{'product_id': 'p.credits_160', 'purchase_token': 'tok1'});
      expect(store.completed.single.token, 'tok1');
      expect(updates.single.status, PurchaseStatus.credited);
      expect(updates.single.creditsAdded, 160);
    });

    test('one already credited is completed too, with no new credits', () async {
      replies.add(jsonRes(<String, dynamic>{'status': 'already_credited', 'consumed': true}));
      store.controller.add(<PlayPurchase>[paid('tok2', state: PlayState.restored)]);
      await settle();
      expect(store.completed, hasLength(1));
      expect(updates.single.status, PurchaseStatus.credited);
      expect(updates.single.creditsAdded, isNull);
    });

    test('a pending payment is not completed', () async {
      replies.add(jsonRes(<String, dynamic>{'status': 'pending'}, 202));
      store.controller.add(<PlayPurchase>[paid('tok3')]);
      await settle();
      expect(updates.single.status, PurchaseStatus.pending);
      expect(store.completed, isEmpty);
    });

    test('a server failure is not completed, so Google keeps it for the next restore', () async {
      replies.addAll(List<http.Response>.generate(4, (_) => jsonRes(<String, dynamic>{'error': 'unavailable'}, 503)));
      store.controller.add(<PlayPurchase>[paid('tok4')]);
      await settle();
      expect(updates.single.status, PurchaseStatus.failed);
      expect(updates.single.error, isNotNull);
      expect(store.completed, isEmpty);
    });

    test('an unexpected server answer is a failure that cannot be retried', () async {
      replies.add(jsonRes(<String, dynamic>{'status': 'wrong_product'}));
      store.controller.add(<PlayPurchase>[paid('tok5')]);
      await settle();
      expect(updates.single.status, PurchaseStatus.failed);
      expect(updates.single.error!.retriable, isFalse);
      expect(store.completed, isEmpty);
    });

    test('the same token twice in one delivery is sent once', () async {
      store.controller.add(<PlayPurchase>[paid('dup'), paid('dup')]);
      await settle();
      expect(requests, hasLength(1));
      expect(updates, hasLength(1));
    });

    test('a failing local completion does not undo the credit', () async {
      store.completeThrows = true;
      store.controller.add(<PlayPurchase>[paid('tok6')]);
      await settle();
      expect(updates.single.status, PurchaseStatus.credited);
    });

    test('two different purchases are both verified', () async {
      replies.add(jsonRes(<String, dynamic>{'status': 'credited', 'credits': 160}));
      replies.add(jsonRes(<String, dynamic>{'status': 'credited', 'credits': 350}));
      store.controller.add(<PlayPurchase>[paid('a'), paid('b', product: 'p.credits_350')]);
      await settle();
      expect(requests, hasLength(2));
      expect(updates.map((u) => u.status).toSet(), <PurchaseStatus>{PurchaseStatus.credited});
    });
  });

  group('other states', () {
    test('canceled, pending and error are reported without calling the server', () async {
      store.controller.add(<PlayPurchase>[
        paid('c', state: PlayState.canceled),
        paid('p', state: PlayState.pending),
        const PlayPurchase(productId: 'p.credits_160', token: '', state: PlayState.error, errorCode: 'billing_unavailable'),
      ]);
      await settle();
      expect(requests, isEmpty);
      expect(<PurchaseStatus>[for (final u in updates) u.status], <PurchaseStatus>[PurchaseStatus.canceled, PurchaseStatus.pending, PurchaseStatus.failed]);
      expect(updates.last.error!.detail, 'play_error:billing_unavailable');
    });

    test('a purchase with no token is ignored', () async {
      store.controller.add(<PlayPurchase>[paid('')]);
      await settle();
      expect(requests, isEmpty);
      expect(updates, isEmpty);
    });
  });

  group('restore', () {
    test('asks the store, and is quiet when the store is unavailable', () async {
      await adapter.restore();
      expect(store.restores, 1);
      store.available = false;
      await adapter.restore();
      expect(store.restores, 1);
    });
  });
}
