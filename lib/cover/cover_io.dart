import 'dart:io';
import 'dart:typed_data';

import 'asf_cover.dart';
import 'cover_types.dart';
import 'in_place_edit.dart';
import 'matroska_cover.dart';
import 'mp4_cover.dart';

export 'cover_types.dart';

const _noCoverFormats = {
  'avi': 'AVI',
  'flv': 'FLV',
  'ts': 'MPEG-TS',
  'm2ts': 'MPEG-TS',
  'mts': 'MPEG-TS',
  'mpg': 'MPEG',
  'mpeg': 'MPEG',
  'vob': 'VOB',
  'rm': 'RealMedia',
  'rmvb': 'RealMedia',
};

bool _eq(List<int> a, int off, List<int> b) {
  if (a.length < off + b.length) return false;
  for (var i = 0; i < b.length; i++) {
    if (a[off + i] != b[i]) return false;
  }
  return true;
}

/// Decides from the file's first bytes whether a cover can be embedded.
Future<ContainerInfo> detectContainer(String path) async {
  final raf = await File(path).open();
  late Uint8List head;
  try {
    head = await raf.read(64);
  } finally {
    await raf.close();
  }
  final ext = path.contains('.') ? path.split('.').last.toLowerCase() : '';
  if (_eq(head, 0, [0x1A, 0x45, 0xDF, 0xA3])) {
    final text = String.fromCharCodes(head);
    if (text.contains('webm')) {
      return ContainerInfo(ContainerKind.unsupported, 'WebM files cannot hold a cover image.', 'WebM');
    }
    return ContainerInfo(ContainerKind.matroska);
  }
  if (_eq(head, 4, 'ftyp'.codeUnits)) {
    if (_eq(head, 8, 'qt  '.codeUnits)) {
      return ContainerInfo(ContainerKind.unsupported, 'QuickTime MOV files are not supported.', 'MOV');
    }
    return ContainerInfo(ContainerKind.mp4);
  }
  if (isAsf(head)) return ContainerInfo(ContainerKind.asf);
  final name = _noCoverFormats[ext];
  return ContainerInfo(
      ContainerKind.unsupported,
      name != null
          ? '$name files cannot hold a cover image. Only MKV, MP4/M4V and WMV can.'
          : 'This file type cannot hold a cover image. Only MKV, MP4/M4V and WMV can.',
      name ?? (ext.isEmpty ? '?' : ext.toUpperCase()));
}

Future<ExistingCover?> readCover(String path, ContainerKind kind) {
  switch (kind) {
    case ContainerKind.matroska:
      return readMatroskaCover(path);
    case ContainerKind.mp4:
      return readMp4Cover(path);
    case ContainerKind.asf:
      return readAsfCover(path);
    case ContainerKind.unsupported:
      return Future.value(null);
  }
}

bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Embeds [jpeg] as the cover of [path] without rewriting audio/video data.
///
/// The edit is journaled in [journalDir]; after writing, the file is read back
/// and, if the cover is not exactly what was written, the file is restored.
///
/// WMV/ASF is the exception: there the file is replaced by a checked new copy
/// with the cover in its header ([onProgress] reports that copy, 0..1), so no
/// program may have the file open while this runs.
Future<void> writeCover(String path, ContainerKind kind, Uint8List jpeg, String journalDir,
    {void Function(double)? onProgress}) async {
  if (kind == ContainerKind.asf) return writeAsfCover(path, jpeg, onProgress: onProgress);
  await rollbackEdit(path, journalDir); // finish any interrupted earlier edit first
  final InPlaceEdit edit;
  switch (kind) {
    case ContainerKind.matroska:
      edit = await planMatroskaCover(path, jpeg);
    case ContainerKind.mp4:
      edit = await planMp4Cover(path, jpeg);
    case ContainerKind.asf:
    case ContainerKind.unsupported:
      throw CoverException('This file type cannot hold a cover image.');
  }
  try {
    await applyEdit(path, edit, journalDir);
    final back = await readCover(path, kind);
    if (back == null || !_same(back.bytes, jpeg)) {
      throw CoverException('Verification failed after writing; the file was restored.');
    }
  } catch (_) {
    await rollbackEdit(path, journalDir);
    rethrow;
  }
  await commitEdit(path, journalDir);
}

/// Test hook: starts an edit and stops after the append plus [patches]
/// overwrites, as if the app had been killed at that point.
Future<void> writeCoverInterrupted(
    String path, ContainerKind kind, Uint8List jpeg, String journalDir, int patches) async {
  final edit =
      kind == ContainerKind.matroska ? await planMatroskaCover(path, jpeg) : await planMp4Cover(path, jpeg);
  await applyEdit(path, edit, journalDir, stopAfterPatches: patches);
}

/// Rolls back an interrupted edit of [path], if there is one.
Future<bool> recoverIfNeeded(String path, String journalDir) => rollbackEdit(path, journalDir);
