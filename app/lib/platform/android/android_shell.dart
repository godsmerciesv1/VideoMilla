import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/media_resolver.dart';
import 'package:videomilla/platform/android/android_store_adapter.dart';
import 'package:videomilla/platform/shared/text_file.dart';
import 'package:videomilla/platform/shell.dart';

ShellPlatform build(ProjectStore store) => AndroidShell(store);

class AndroidShell implements ShellPlatform {
  AndroidShell(this._store);

  final ProjectStore _store;

  @override
  final InputPickers pickers = const AndroidPickers();

  @override
  Future<Uri?> playable(String ref) async {
    final store = _store;
    if (store is! MediaPaths) return null;
    final path = (store as MediaPaths).mediaPath(ref);
    return path == null || !File(path).existsSync() ? null : Uri.file(path);
  }

  @override
  void forget(String ref) {}

  @override
  void Function()? get reload => null;
}

/// The system photo picker and file picker. Neither needs a permission.
class AndroidPickers implements InputPickers {
  const AndroidPickers();

  @override
  Future<Uint8List?> pickPicture() async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2048, maxHeight: 2048);
      if (picked == null) return null;
      final bytes = await picked.readAsBytes();
      // The picker leaves a copy in the cache. The picture may be of a person, so it is not kept.
      try {
        await File(picked.path).delete();
      } on Object {
        // Already gone.
      }
      return bytes;
    } on Object {
      return null;
    }
  }

  @override
  Future<String?> pickTextFile() async {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: <String>['txt']);
    if (file == null) return null;
    return decodeScriptFile(await file.readAsBytes());
  }
}
