import 'package:url_launcher/url_launcher.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/services/web_checkout_service.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Implements [WebCheckoutService] over `POST /v1/checkout/polar` (blueprint F121). Registered on the web
/// only, so no code path in the Play app can open a web checkout. Creating a checkout also opens it.
class WebCheckoutAdapter implements WebCheckoutService {
  WebCheckoutAdapter(
    this._client, {
    Future<bool> Function(Uri url)? launch,
    Future<void> Function(Duration)? sleep,
    this.pollEvery = const Duration(seconds: 3),
    this.maxPolls = 10,
  })  : _launch = launch ?? _defaultLaunch,
        _sleep = sleep ?? Future<void>.delayed;

  final WorkerClient _client;
  final Future<bool> Function(Uri url) _launch;
  final Future<void> Function(Duration) _sleep;
  final Duration pollEvery;
  final int maxPolls;

  /// The balance when each checkout was started: the credit has arrived when the balance is above it.
  final Map<String, int> _balanceBefore = <String, int>{};

  static Future<bool> _defaultLaunch(Uri url) => launchUrl(url, webOnlyWindowName: '_self');

  Future<int> _balance() async => readInt((await _client.getJson('/balance'))['balance']);

  @override
  Future<Uri> createCheckout(String productId) async {
    final before = await _balance();
    final json = await _client.postJson('/checkout/polar', <String, dynamic>{'product_id': productId}, retries: 0);
    final url = readString(json['url']);
    final id = readString(json['id']);
    final uri = Uri.tryParse(url);
    if (id.isEmpty || uri == null || !uri.hasScheme) throw const AppError.invalidOutput(detail: 'bad_checkout');
    _balanceBefore[id] = before;
    if (!await _launch(uri)) throw const AppError.offline(detail: 'cannot_open_checkout');
    return uri;
  }

  @override
  Future<CheckoutResult> confirm(String checkoutId) async {
    final before = _balanceBefore[checkoutId];
    if (before == null) return const CheckoutResult(status: CheckoutStatus.failed);
    for (var i = 0; i < maxPolls; i++) {
      final now = await _balance();
      if (now > before) {
        _balanceBefore.remove(checkoutId);
        return CheckoutResult(status: CheckoutStatus.credited, creditsAdded: now - before);
      }
      if (i < maxPolls - 1) await _sleep(pollEvery);
    }
    return const CheckoutResult(status: CheckoutStatus.processing);
  }
}
