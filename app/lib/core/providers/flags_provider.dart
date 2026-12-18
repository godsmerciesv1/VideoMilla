import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/services/remote_config_service.dart';

/// The server's flags and numbers (blueprint F149): which languages are on, what actions cost, and the kill
/// switches. The app keeps working on its last good copy when the server cannot be reached.
class FlagsProvider {
  FlagsProvider(this._remote);

  final RemoteConfigService _remote;

  final ValueNotifier<AppConfig> config = ValueNotifier<AppConfig>(const AppConfig());

  /// Set when the server says this app is too old (HTTP 426). The app shows its update screen.
  final ValueNotifier<bool> updateRequired = ValueNotifier<bool>(false);

  /// The last problem fetching the configuration, or null.
  final ValueNotifier<AppError?> error = ValueNotifier<AppError?>(null);

  /// Reads the cached copy at once, then asks the server.
  Future<void> load() async {
    config.value = _remote.current;
    await refresh();
  }

  Future<void> refresh() async {
    try {
      config.value = await _remote.fetch();
      error.value = null;
    } on AppError catch (e) {
      error.value = e;
      if (e.messageKey == 'errorUpdateRequired') updateRequired.value = true;
      config.value = _remote.current;
    }
  }

  bool flag(String name, {bool fallback = false}) => config.value.flags[name] ?? fallback;

  bool get purchasesEnabled => flag('purchases_enabled');
  bool get cartoonMeEnabled => flag('cartoon_me_enabled');
  bool get googleSignInEnabled => flag('google_signin_enabled');

  /// What an action costs in credits (`picture`, `portrait`, `character_sheet`, `clip_per_second`...). The
  /// blueprint's values are the defaults before the first fetch.
  int creditCost(String action) => config.value.creditCosts[action] ?? _defaultCosts[action] ?? 0;

  static const Map<String, int> _defaultCosts = <String, int>{
    'analysis_free_per_project': 3,
    'analysis': 1,
    'character_sheet': 4,
    'portrait': 1,
    'picture': 1,
    'clip_per_second': 2,
    'studio_voice_per_9s': 1,
    'studio_voice_min': 2,
    'series_new_character': 4,
    'series_reuse_character': 0,
  };

  /// Languages the server has switched on. Before the first fetch only English is offered.
  List<String> get enabledLanguages {
    final list = config.value.languagesEnabled;
    return list.isEmpty ? const <String>['en'] : list;
  }

  bool isLanguageEnabled(String language) => enabledLanguages.contains(language);

  void dispose() {
    config.dispose();
    updateRequired.dispose();
    error.dispose();
  }
}
