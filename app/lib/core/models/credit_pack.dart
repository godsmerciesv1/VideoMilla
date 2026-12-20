import 'package:flutter/foundation.dart';

import 'json_helpers.dart';

/// Where a pack is sold.
enum Channel { play, polar }

/// One credit pack. A price is never typed into the app. On Android it comes from the store; on the web the Worker
/// reads it from Polar and sends it as `display_price`, so it is always the current price Polar will charge. A pack
/// with no price (Polar did not answer) is shown by its credits alone and the checkout page shows the price.
@immutable
class CreditPack {
  const CreditPack({
    required this.productId,
    required this.credits,
    required this.channel,
    this.tierLabel = '',
    this.priceAmount,
    this.priceCurrency,
  });

  /// Reads one entry of `packs_play` / `packs_polar` from the Worker config.
  factory CreditPack.fromJson(Map<String, dynamic> json, {required Channel channel}) => CreditPack(
        productId: requireString(json, 'product_id', model: 'CreditPack'),
        credits: readInt(json['credits']),
        channel: channel,
        tierLabel: readString(json['tier_label']),
        priceAmount: _price(json)?.$1,
        priceCurrency: _price(json)?.$2,
      );

  /// `display_price: {amount, currency}`, amount in the smallest currency unit. Anything malformed is no price.
  static (int, String)? _price(Map<String, dynamic> json) {
    final m = readMap(json['display_price']);
    final amount = m['amount'];
    final currency = m['currency'];
    if (amount is! int || amount <= 0 || currency is! String || currency.length != 3) return null;
    return (amount, currency.toLowerCase());
  }

  /// Play product ID, or the Polar product ID.
  final String productId;
  final int credits;
  final Channel channel;

  /// Optional name from config, for example a tier name.
  final String tierLabel;

  /// The price in the smallest currency unit (cents), when the Worker sent one.
  final int? priceAmount;

  /// Lower-case currency code, for example `usd`.
  final String? priceCurrency;

  CreditPack copyWith({String? productId, int? credits, Channel? channel, String? tierLabel, int? priceAmount, String? priceCurrency}) => CreditPack(
        productId: productId ?? this.productId,
        credits: credits ?? this.credits,
        channel: channel ?? this.channel,
        tierLabel: tierLabel ?? this.tierLabel,
        priceAmount: priceAmount ?? this.priceAmount,
        priceCurrency: priceCurrency ?? this.priceCurrency,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'product_id': productId,
        'credits': credits,
        'tier_label': tierLabel,
        if (priceAmount != null && priceCurrency != null) 'display_price': <String, dynamic>{'amount': priceAmount, 'currency': priceCurrency},
      };

  @override
  bool operator ==(Object other) =>
      other is CreditPack &&
      other.productId == productId &&
      other.credits == credits &&
      other.channel == channel &&
      other.tierLabel == tierLabel &&
      other.priceAmount == priceAmount &&
      other.priceCurrency == priceCurrency;

  @override
  int get hashCode => Object.hash(productId, credits, channel, tierLabel, priceAmount, priceCurrency);
}
