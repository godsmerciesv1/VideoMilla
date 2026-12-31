import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/media_resolver.dart';
import 'package:videomilla/platform/shared/text_file.dart';
import 'package:videomilla/platform/shell.dart';
import 'package:web/web.dart' as web;

ShellPlatform build(ProjectStore store) => WebShell(store);

class WebShell implements ShellPlatform {
  WebShell(this._store);

  final ProjectStore _store;
  final Map<String, Future<Uri?>> _urls = <String, Future<Uri?>>{};

  @override
  final InputPickers pickers = const WebPickers();

  @override
  Future<Uri?> playable(String ref) => _urls[ref] ??= _make(ref);

  Future<Uri?> _make(String ref) async {
    final bytes = await _store.readMedia(ref);
    if (bytes == null) {
      unawaited(_urls.remove(ref));
      return null;
    }
    final blob = web.Blob(<JSAny>[bytes.toJS].toJS);
    return Uri.parse(web.URL.createObjectURL(blob));
  }

  @override
  void forget(String ref) {
    final old = _urls.remove(ref);
    if (old != null) unawaited(_revoke(old));
  }

  Future<void> _revoke(Future<Uri?> address) async {
    final url = await address;
    if (url != null) web.URL.revokeObjectURL(url.toString());
  }

  @override
  void Function()? get reload => () => web.window.location.reload();
}

class WebPickers implements InputPickers {
  const WebPickers();

  @override
  Future<Uint8List?> pickPicture() async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2048, maxHeight: 2048);
      return await picked?.readAsBytes();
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
