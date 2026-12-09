import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/platform/shared/export_archive.dart';
import 'package:web/web.dart' as web;

String _mimeFor(String name) {
  final ext = name.contains('.') ? name.substring(name.lastIndexOf('.') + 1).toLowerCase() : '';
  switch (ext) {
    case 'mp4':
      return 'video/mp4';
    case 'zip':
      return 'application/zip';
    case 'mp3':
      return 'audio/mpeg';
    case 'wav':
      return 'audio/wav';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
  }
  return 'application/octet-stream';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// The name a saved file gets: `VideoMilla_20261209_153045.mp4`.
String savedFileName(String mediaPath, DateTime now) {
  final dot = mediaPath.lastIndexOf('.');
  final ext = dot > mediaPath.lastIndexOf('/') && dot >= 0 ? mediaPath.substring(dot + 1) : 'mp4';
  return 'VideoMilla_${now.year}${_two(now.month)}${_two(now.day)}_${_two(now.hour)}${_two(now.minute)}${_two(now.second)}.$ext';
}

/// Files the person can see, on the web (blueprint F125): saving is a download, sharing uses the Web Share API
/// when the browser accepts files (and falls back to a download when it does not). No permission is asked.
class WebFileService implements FileService {
  WebFileService(this._store);

  final ProjectStore _store;

  @override
  Future<int> freeBytes() async {
    try {
      final estimate = await web.window.navigator.storage.estimate().toDart;
      final free = (estimate.quota - estimate.usage).toInt();
      return free < 0 ? 0 : free;
    } on Object {
      return 0; // unknown: the caller treats this as "cannot tell", not as proof of a full disk
    }
  }

  @override
  Future<int> projectBytes(String projectId) => _store.mediaBytes(projectId);

  Future<Uint8List> _bytes(String mediaPath) async {
    final bytes = await _store.readMedia(mediaPath);
    if (bytes == null || bytes.isEmpty) throw const AppError.corrupt(detail: 'missing_media');
    return bytes;
  }

  @override
  Future<String> saveToGallery(String mediaPath) async {
    final bytes = await _bytes(mediaPath);
    final name = savedFileName(mediaPath, DateTime.now());
    final blob = web.Blob(<JSAny>[bytes.toJS].toJS, web.BlobPropertyBag(type: _mimeFor(name)));
    final url = web.URL.createObjectURL(blob);
    final link = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = url
      ..download = name;
    web.document.body?.append(link);
    link.click();
    link.remove();
    Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
    return name;
  }

  @override
  Future<void> share(String mediaPath, {String? mimeType}) async {
    final bytes = await _bytes(mediaPath);
    final name = savedFileName(mediaPath, DateTime.now());
    final file = web.File(<JSAny>[bytes.toJS].toJS, name, web.FilePropertyBag(type: mimeType ?? _mimeFor(name)));
    final data = web.ShareData(files: <web.File>[file].toJS);
    try {
      if (web.window.navigator.canShare(data)) {
        await web.window.navigator.share(data).toDart;
        return;
      }
    } on Object catch (e) {
      if (e.toString().contains('AbortError')) return; // the person closed the share sheet
    }
    await saveToGallery(mediaPath); // the browser cannot share files: download instead
  }

  @override
  Future<void> deleteProject(String projectId) => _store.deleteProject(projectId);

  @override
  Future<String> exportFallback(Project project, List<Shot> shots) async {
    final bytes = await buildExportArchive(project: project, shots: shots, readMedia: _store.readMedia);
    return _store.putMedia(project.id, 'export.zip', bytes);
  }
}
