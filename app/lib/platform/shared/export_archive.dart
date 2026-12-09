import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';

String _ext(String ref, String fallback) {
  final slash = ref.lastIndexOf('/');
  final dot = ref.lastIndexOf('.');
  return dot > slash && dot < ref.length - 1 ? ref.substring(dot + 1).toLowerCase() : fallback;
}

String _two(int n) => n.toString().padLeft(2, '0');

/// The fallback when a video cannot be rendered (blueprint Section 8, step 11): the approved pictures and their
/// audio in one zip, in shot order, plus a text file with the script. Shots that are not approved are left out.
/// [readMedia] reads a media reference; a missing file is skipped. Returns the zip's bytes.
Future<Uint8List> buildExportArchive({
  required Project project,
  required List<Shot> shots,
  required Future<Uint8List?> Function(String ref) readMedia,
}) async {
  final archive = Archive();
  final script = StringBuffer('${project.title}\n\n');
  final ordered = <Shot>[...shots.where((s) => s.approved)]..sort((a, b) => a.order.compareTo(b.order));

  Future<void> add(String name, String? ref) async {
    if (ref == null || ref.isEmpty) return;
    final bytes = await readMedia(ref);
    if (bytes == null || bytes.isEmpty) return;
    archive.addFile(ArchiveFile.bytes(name, bytes));
  }

  for (var i = 0; i < ordered.length; i++) {
    final s = ordered[i];
    final n = _two(i + 1);
    await add('shot_$n.${_ext(s.imagePath ?? '', 'jpg')}', s.imagePath);
    await add('shot_${n}_narration.${_ext(s.narrationAudioPath ?? '', 'mp3')}', s.narrationAudioPath);
    for (var l = 0; l < s.lines.length; l++) {
      await add('shot_${n}_line_${l + 1}.${_ext(s.lines[l].audioPath ?? '', 'mp3')}', s.lines[l].audioPath);
    }
    script.writeln('Shot $n');
    if (s.narration.isNotEmpty) script.writeln(s.narration);
    for (final line in s.lines) {
      script.writeln('${line.characterId}: ${line.text}');
    }
    script.writeln();
  }
  archive.addFile(ArchiveFile.bytes('script.txt', Uint8List.fromList(utf8.encode(script.toString()))));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
