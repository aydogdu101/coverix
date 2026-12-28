import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One small overwrite inside the existing file.
class Patch {
  Patch(this.offset, this.bytes);
  final int offset;
  final Uint8List bytes;
}

/// A planned change to a file: new data appended at the end, then a few small
/// overwrites that make the appended data the live copy.
///
/// The file stays a valid, playable video after every individual step, and the
/// audio/video payload is never rewritten. Before touching the file a journal
/// with the original bytes is stored locally so an interrupted edit can be
/// rolled back exactly.
class InPlaceEdit {
  InPlaceEdit({required this.originalLength, required this.append, required this.patches});
  final int originalLength;
  final Uint8List append;
  final List<Patch> patches;
}

class StaleFileException implements Exception {
  @override
  String toString() => 'The file changed on disk while preparing the edit.';
}

String _journalName(String targetPath) {
  // FNV-1a, enough to give each target its own journal file.
  var h = 0xcbf29ce484222325;
  for (final c in utf8.encode(targetPath)) {
    h ^= c;
    h = (h * 0x100000001b3) & 0x7FFFFFFFFFFFFFFF;
  }
  return '${h.toRadixString(16)}.journal.json';
}

File journalFile(String journalDir, String targetPath) =>
    File('$journalDir${Platform.pathSeparator}${_journalName(targetPath)}');

/// Applies [edit]. [stopAfterPatches] exists only for tests: it simulates an
/// interruption after the append and that many patches, leaving the journal.
Future<void> applyEdit(String path, InPlaceEdit edit, String journalDir, {int? stopAfterPatches}) async {
  final raf = await File(path).open(mode: FileMode.append);
  try {
    if (await raf.length() != edit.originalLength) throw StaleFileException();

    final originals = <Map<String, Object>>[];
    for (final p in edit.patches) {
      await raf.setPosition(p.offset);
      final orig = await raf.read(p.bytes.length);
      if (orig.length != p.bytes.length) throw StaleFileException();
      originals.add({'offset': p.offset, 'bytes': base64.encode(orig)});
    }
    await Directory(journalDir).create(recursive: true);
    final jf = journalFile(journalDir, path);
    final jraf = await jf.open(mode: FileMode.write);
    await jraf.writeString(jsonEncode({
      'path': path,
      'originalLength': edit.originalLength,
      'patches': originals,
    }));
    await jraf.flush();
    await jraf.close();

    await raf.setPosition(edit.originalLength);
    await raf.writeFrom(edit.append);
    await raf.flush();
    var done = 0;
    for (final p in edit.patches) {
      if (stopAfterPatches != null && done >= stopAfterPatches) break;
      await raf.setPosition(p.offset);
      await raf.writeFrom(p.bytes);
      done++;
    }
    await raf.flush();
  } finally {
    await raf.close();
  }
}

/// Marks an edit as complete. Call only after the result was verified.
Future<void> commitEdit(String path, String journalDir) async {
  final jf = journalFile(journalDir, path);
  if (await jf.exists()) await jf.delete();
}

/// Restores [path] to its state before an unfinished edit. Returns true when a
/// journal existed and the file was restored.
Future<bool> rollbackEdit(String path, String journalDir) async {
  final jf = journalFile(journalDir, path);
  if (!await jf.exists()) return false;
  final j = jsonDecode(await jf.readAsString()) as Map<String, dynamic>;
  if (j['path'] != path) return false;
  final originalLength = j['originalLength'] as int;
  final raf = await File(path).open(mode: FileMode.append);
  try {
    if (await raf.length() < originalLength) {
      throw StateError('File is shorter than before the edit; cannot roll back.');
    }
    for (final p in (j['patches'] as List).cast<Map<String, dynamic>>()) {
      await raf.setPosition(p['offset'] as int);
      await raf.writeFrom(base64.decode(p['bytes'] as String));
    }
    await raf.flush();
    await raf.truncate(originalLength);
    await raf.flush();
  } finally {
    await raf.close();
  }
  await jf.delete();
  return true;
}

Future<Uint8List> readAt(RandomAccessFile raf, int offset, int length) async {
  await raf.setPosition(offset);
  final out = await raf.read(length);
  return out;
}
