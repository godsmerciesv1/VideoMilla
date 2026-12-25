
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/services/image_service.dart';
import 'package:videomilla/core/services/project_store.dart';

/// Turns a picked picture into a small clean JPEG (512 px, no metadata). Supplied by the platform layer
/// (`prepareReference`), so this file stays free of image libraries.
typedef ReferencePreparer = Future<Uint8List> Function(Uint8List raw);

enum ReferenceOutcome {
  added,

  /// The person chose Stop on the rights warning.
  declined,

  /// Already four references.
  full,

  /// The bytes are not a picture the app can read.
  notAnImage,

  /// The check found a human face (photographs of people are never used as references).
  faceFound,

  /// The check refused the picture for another reason.
  notAllowed,

  /// The check could not run; nothing is kept.
  checkFailed,
}

@immutable
class ReferenceView {
  const ReferenceView({this.refs = const <String>[], this.busy = false, this.last});

  /// Media references of the pictures kept so far (at most four).
  final List<String> refs;
  final bool busy;
  final ReferenceOutcome? last;

  ReferenceView copyWith({List<String>? refs, bool? busy, ReferenceOutcome? last, bool clearLast = false}) =>
      ReferenceView(refs: refs ?? this.refs, busy: busy ?? this.busy, last: clearLast ? null : (last ?? this.last));
}

/// Up to four reference pictures of the person's own art (blueprint F154). Each one is shrunk on the device, then
/// checked by the server; a picture that fails the check is thrown away at once and never kept or reused.
class ReferenceProvider {
  ReferenceProvider(this._store, this._images, this._prepare, {String Function()? newId}) : _newId = newId ?? (() => const Uuid().v4());

  final ProjectStore _store;
  final ImageService _images;
  final ReferencePreparer _prepare;
  final String Function() _newId;

  static const int maxReferences = 4;

  final ValueNotifier<ReferenceView> view = ValueNotifier<ReferenceView>(const ReferenceView());

  /// Starts from references that are already saved (for example a character's).
  void load(List<String> refs) => view.value = ReferenceView(refs: List<String>.of(refs).take(maxReferences).toList());

  /// [confirmRights] shows the rights and impersonation warning (decision D-229). It runs every time, before the
  /// picture is read or sent anywhere.
  Future<ReferenceOutcome> add(Uint8List raw, {required String projectId, required Future<bool> Function() confirmRights}) async {
    if (view.value.refs.length >= maxReferences) return _finish(ReferenceOutcome.full);
    if (!await confirmRights()) return _finish(ReferenceOutcome.declined);
    view.value = view.value.copyWith(busy: true, clearLast: true);
    final Uint8List prepared;
    try {
      prepared = await _prepare(raw);
    } on Object {
      return _finish(ReferenceOutcome.notAnImage);
    }
    final ReferenceVerdict verdict;
    try {
      verdict = await _images.checkReference(prepared);
    } on AppError {
      return _finish(ReferenceOutcome.checkFailed); // fails closed: nothing is kept
    }
    if (verdict.face) return _finish(ReferenceOutcome.faceFound);
    if (!verdict.ok) return _finish(ReferenceOutcome.notAllowed);
    final id = _newId();
    final ref = await _store.putMedia(projectId, 'ref_${id.length > 8 ? id.substring(0, 8) : id}.jpg', prepared);
    view.value = view.value.copyWith(refs: <String>[...view.value.refs, ref], busy: false, last: ReferenceOutcome.added);
    return ReferenceOutcome.added;
  }

  ReferenceOutcome _finish(ReferenceOutcome outcome) {
    view.value = view.value.copyWith(busy: false, last: outcome);
    return outcome;
  }

  Future<void> remove(String ref) async {
    view.value = view.value.copyWith(refs: <String>[for (final r in view.value.refs) if (r != ref) r], clearLast: true);
    try {
      await _store.deleteMedia(ref);
    } on Object {
      // the file stays; it is no longer listed
    }
  }

  void dispose() => view.dispose();
}
