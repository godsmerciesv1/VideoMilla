import 'package:flutter/foundation.dart';
import 'package:videomilla/core/services/project_store.dart';

/// Light, dark, or whatever the phone is set to. (Not Flutter's Material `ThemeMode`: the app uses no Material.)
enum AppThemeMode { system, light, dark }

/// The theme choice (blueprint F147). Remembered in the store's small settings area.
class ThemeProvider {
  ThemeProvider(this._store);

  final ProjectStore _store;
  static const String metaKey = 'theme_mode';

  final ValueNotifier<AppThemeMode> mode = ValueNotifier<AppThemeMode>(AppThemeMode.system);

  Future<void> load() async {
    try {
      final saved = await _store.readMeta(metaKey);
      mode.value = AppThemeMode.values.firstWhere((m) => m.name == saved, orElse: () => AppThemeMode.system);
    } on Object {
      mode.value = AppThemeMode.system;
    }
  }

  /// Applies the choice at once. Returns whether it was saved, so the screen can say so if it was not.
  Future<bool> set(AppThemeMode value) async {
    mode.value = value;
    try {
      await _store.writeMeta(metaKey, value.name);
      return true;
    } on Object {
      return false;
    }
  }

  void dispose() => mode.dispose();
}
