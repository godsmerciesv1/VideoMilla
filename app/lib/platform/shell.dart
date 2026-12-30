import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/media_resolver.dart';
import 'package:videomilla/platform/android/android_shell.dart' if (dart.library.js_interop) 'package:videomilla/platform/web/web_shell.dart' as impl;

/// What the screens need from the device beyond the service contracts, built for one platform.
abstract class ShellPlatform {
  InputPickers get pickers;

  /// An address the video player can open for a stored media reference, or null when there is none.
  Future<Uri?> playable(String ref);

  /// Forgets a playable address after the file behind a reference was made again.
  void forget(String ref);

  /// Reloads the app to pick up a new version. Null where the store does the updating.
  void Function()? get reload;
}

ShellPlatform createShellPlatform(ProjectStore store) => impl.build(store);
