import 'dart:io';
import 'dart:typed_data';

/// A folder of binary files addressed by a relative key such as `projectId/picture_1.jpg` (blueprint F133:
/// "media as files under the app documents directory"). Keys cannot climb out of the folder.
class MediaFiles {
  MediaFiles(this.root);

  final Directory root;

  /// Whether [key] is a safe relative path: no empty parts, no `.` or `..`, no backslash, colon or NUL.
  static bool isSafeKey(String key) {
    if (key.isEmpty || key.startsWith('/') || key.contains('\\') || key.contains('\u0000') || key.contains(':')) return false;
    for (final part in key.split('/')) {
      if (part.isEmpty || part == '.' || part == '..') return false;
    }
    return true;
  }

  File _file(String key) {
    if (!isSafeKey(key)) throw ArgumentError.value(key, 'key', 'unsafe media key');
    return File('${root.path}/$key');
  }

  /// The absolute path of [key]'s file (the file may not exist yet). The native renderer reads it.
  String pathFor(String key) => _file(key).path;

  Future<void> put(String key, Uint8List bytes) async {
    final file = _file(key);
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.part');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path); // a crash never leaves a half-written file under the real name
  }

  Future<Uint8List?> get(String key) async {
    final file = _file(key);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  Future<bool> exists(String key) => _file(key).exists();

  Future<void> delete(String key) async {
    final file = _file(key);
    if (await file.exists()) await file.delete();
  }

  /// Keys that start with [prefix], as relative paths.
  Future<List<String>> keys({String prefix = ''}) async {
    if (!await root.exists()) return <String>[];
    final base = root.path.endsWith('/') ? root.path : '${root.path}/';
    final out = <String>[];
    await for (final e in root.list(recursive: true, followLinks: false)) {
      if (e is! File || e.path.endsWith('.part')) continue;
      final key = e.path.substring(base.length);
      if (key.startsWith(prefix)) out.add(key);
    }
    return out;
  }

  Future<int> sizeOf(String key) async {
    final file = _file(key);
    return await file.exists() ? file.length() : 0;
  }
}
