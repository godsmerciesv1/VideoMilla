import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/credit_pack.dart';
import 'package:videomilla/utils/formatters.dart';

void main() {
  group('CreditPack display price', () {
    CreditPack parse(Map<String, dynamic> m) => CreditPack.fromJson(<String, dynamic>{'product_id': 'p', 'credits': 160, ...m}, channel: Channel.polar);

    test('reads the price the Worker sends', () {
      final p = parse(<String, dynamic>{'display_price': <String, dynamic>{'amount': 499, 'currency': 'USD'}});
      expect(p.priceAmount, 499);
      expect(p.priceCurrency, 'usd');
    });

    test('a missing or malformed price is no price, and never breaks the pack', () {
      for (final bad in <Object?>[null, 'x', <String, dynamic>{}, <String, dynamic>{'amount': 0, 'currency': 'usd'}, <String, dynamic>{'amount': 4.5, 'currency': 'usd'}, <String, dynamic>{'amount': 499, 'currency': 'dollars'}, <String, dynamic>{'amount': '499', 'currency': 'usd'}]) {
        final p = parse(<String, dynamic>{'display_price': bad});
        expect(p.priceAmount, isNull, reason: '$bad');
        expect(p.credits, 160);
      }
    });

    test('the price survives a round trip and takes part in equality', () {
      final p = parse(<String, dynamic>{'display_price': <String, dynamic>{'amount': 999, 'currency': 'usd'}});
      expect(CreditPack.fromJson(p.toJson(), channel: Channel.polar), p);
      expect(p, isNot(parse(<String, dynamic>{})));
      expect(p.copyWith(priceAmount: 1999).priceAmount, 1999);
      expect(parse(<String, dynamic>{}).toJson().containsKey('display_price'), isFalse);
    });

    test('the config reads the web prices', () {
      final c = AppConfig.fromJson(<String, dynamic>{
        'packs_polar': <Map<String, dynamic>>[
          <String, dynamic>{'product_id': 'a', 'credits': 160, 'display_price': <String, dynamic>{'amount': 499, 'currency': 'usd'}},
          <String, dynamic>{'product_id': 'b', 'credits': 350},
        ],
      });
      expect(c.packsPolar.first.priceAmount, 499);
      expect(c.packsPolar.last.priceAmount, isNull);
    });
  });

  group('formatPrice', () {
    test('dollars from cents', () {
      expect(formatPrice(499, 'usd', locale: 'en'), '\$4.99');
      expect(formatPrice(1999, 'USD', locale: 'en'), '\$19.99');
    });

    test('follows the language', () {
      final de = formatPrice(499, 'eur', locale: 'de');
      expect(de, contains('4,99'));
      expect(de, contains('€'));
    });

    test('a currency with no decimals is not divided', () {
      expect(formatPrice(500, 'jpy', locale: 'ja'), contains('500'));
      expect(formatPrice(500, 'jpy', locale: 'ja'), isNot(contains('5.00')));
    });
  });
}
