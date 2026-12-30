import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:videomilla/core/services/project_store.dart';

/// Turns stored media references into things the screens can show (closes L-23 a for pictures).
abstract class MediaResolver {
  ImageProvider? image(String? ref);

  /// Forget a cached picture that is about to be redrawn under the same name.
  void evict(String? ref);

  /// An address a video player can open, or null when this build cannot give one.
  Future<Uri?> uri(String ref);
}

/// Pictures come straight from the project store. Playable addresses differ per platform, so `main.dart` supplies
/// [playable].
class StoreMediaResolver implements MediaResolver {
  StoreMediaResolver(this._store, {this.playable, this.onEvict});

  final ProjectStore _store;
  final Future<Uri?> Function(String ref)? playable;

  /// Tells the platform to drop a playable address it made for a reference.
  final void Function(String ref)? onEvict;

  @override
  ImageProvider? image(String? ref) => ref == null || ref.isEmpty ? null : StoreImage(_store, ref);

  @override
  void evict(String? ref) {
    final provider = image(ref);
    if (provider != null) provider.evict();
    if (ref != null && ref.isNotEmpty) onEvict?.call(ref);
  }

  @override
  Future<Uri?> uri(String ref) async => playable?.call(ref);
}

@immutable
class StoreImage extends ImageProvider<StoreImage> {
  const StoreImage(this.store, this.ref);

  final ProjectStore store;
  final String ref;

  @override
  Future<StoreImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture<StoreImage>(this);

  @override
  ImageStreamCompleter loadImage(StoreImage key, ImageDecoderCallback decode) => MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await store.readMedia(ref);
    if (bytes == null) throw StateError('missing picture');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is StoreImage && other.ref == ref && identical(other.store, store);

  @override
  int get hashCode => Object.hash(ref, identityHashCode(store));
}

/// File choosing, which needs platform plugins. `main.dart` supplies the real one; it must delete any copy the
/// system picker left behind (a Cartoon Me photo is not kept).
abstract class InputPickers {
  /// One photo or drawing, or null when cancelled.
  Future<Uint8List?> pickPicture();

  /// The text of a `.txt` file, or null when cancelled.
  Future<String?> pickTextFile();
}

class NoPickers implements InputPickers {
  const NoPickers();

  @override
  Future<Uint8List?> pickPicture() async => null;

  @override
  Future<String?> pickTextFile() async => null;
}

/// Leaving the app: opening a web page or mail link, and sharing a line of text. `main.dart` supplies the real one.
abstract class Outbound {
  Future<void> open(Uri uri);
  Future<void> shareText(String text);
}

class NoOutbound implements Outbound {
  const NoOutbound();

  @override
  Future<void> open(Uri uri) async {}

  @override
  Future<void> shareText(String text) async {}
}
