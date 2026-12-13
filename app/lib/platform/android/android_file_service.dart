import 'dart:io';

import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/platform/android/android_store_adapter.dart';
import 'package:videomilla/platform/android/native_renderer.dart';
import 'package:videomilla/platform/android/render_bridge.dart';
import 'package:videomilla/platform/shared/export_archive.dart';

/// Opens the system share sheet for one file. The only place the share plugin is used.
abstract interface class SharePort {
  Future<void> shareFile(String path, {String? mimeType});
}

class SharePlusPort implements SharePort {
  const SharePlusPort();

  @override
  Future<void> shareFile(String path, {String? mimeType}) async {
    await SharePlus.instance.share(ShareParams(files: <XFile>[XFile(path, mimeType: mimeType)]));
  }
}

/// Files the person can see (blueprint F138): save to the gallery, share, free space, delete, and the
/// pictures-and-audio export. Media lives under the app's documents folder (see [AndroidProjectStore]).
class AndroidFileService implements FileService {
  AndroidFileService({
    required this.store,
    required this.media,
    required this.bridge,
    required this.cacheDir,
    this.sharePort = const SharePlusPort(),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ProjectStore store;
  final MediaPaths media;
  final RenderBridge bridge;
  final Future<Directory> Function() cacheDir;
  final SharePort sharePort;
  final DateTime Function() _now;

  @override
  Future<int> freeBytes() => bridge.freeBytes();

  @override
  Future<int> projectBytes(String projectId) async {
    final files = media.mediaFiles;
    if (files == null) return 0;
    var total = 0;
    for (final key in await files.keys(prefix: '$projectId/')) {
      total += await files.sizeOf(key);
    }
    return total;
  }

  Future<String> _existingPath(String ref) async {
    final path = media.mediaPath(ref);
    if (path == null || !await File(path).exists()) throw const AppError.persistence(detail: 'media_missing');
    return path;
  }

  /// `VideoMilla_20261120_153045.mp4`
  static String galleryName(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return 'VideoMilla_${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}.mp4';
  }

  @override
  Future<String> saveToGallery(String mediaPath) async {
    final path = await _existingPath(mediaPath);
    try {
      return await bridge.saveToGallery(path, galleryName(_now()));
    } on PlatformException catch (e) {
      // Below Android 10 the gallery cannot be written without a storage permission, which the app never asks for.
      throw AppError.persistence(detail: e.code);
    }
  }

  static String? mimeFor(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.zip')) return 'application/zip';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    return null;
  }

  @override
  Future<void> share(String mediaPath, {String? mimeType}) async {
    final path = await _existingPath(mediaPath);
    await sharePort.shareFile(path, mimeType: mimeType ?? mimeFor(path));
  }

  @override
  Future<void> deleteProject(String projectId) async {
    await store.deleteProject(projectId);
    final dir = Directory('${(await cacheDir()).path}/render/${NativeRenderer.safeName(projectId)}');
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  @override
  Future<String> exportFallback(Project project, List<Shot> shots) async {
    final bytes = await buildExportArchive(project: project, shots: shots, readMedia: store.readMedia);
    return store.putMedia(project.id, 'export.zip', bytes);
  }
}
