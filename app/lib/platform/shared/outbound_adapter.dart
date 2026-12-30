import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:videomilla/media_resolver.dart';

/// Opening links and sharing words, the same on Android and the web.
class PluginOutbound implements Outbound {
  const PluginOutbound();

  @override
  Future<bool> open(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      return false;
    }
  }

  @override
  Future<void> shareText(String text) async {
    try {
      await SharePlus.instance.share(ShareParams(text: text));
    } on Object {
      // No share target on this device: nothing to send to.
    }
  }
}
