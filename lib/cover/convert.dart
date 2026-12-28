import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cover_types.dart';
import 'in_place_edit.dart';
import 'matroska_cover.dart';

/// Finds an ffmpeg executable: next to the app first, then common install
/// locations, then PATH. Returns null when there is none.
Future<String?> findFfmpeg() async {
  final exe = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
  final sep = Platform.pathSeparator;
  final appDir = File(Platform.resolvedExecutable).parent.path;
  final candidates = [
    '$appDir$sep$exe',
    if (Platform.isMacOS) '$appDir$sep..${sep}Resources$sep$exe',
    if (!Platform.isWindows) ...['/opt/homebrew/bin/ffmpeg', '/usr/local/bin/ffmpeg', '/usr/bin/ffmpeg'],
    exe,
  ];
  for (final c in candidates) {
    try {
      if (c != exe && !await File(c).exists()) continue;
      final r = await Process.run(c, ['-version']);
      if (r.exitCode == 0) return c;
    } catch (_) {}
  }
  return null;
}

/// The per-stream "index, size, hash" lines of an ffmpeg streamhash report.
/// Header lines (muxer version, time base, ...) legitimately differ between
/// containers and are ignored.
List<String> _packetLines(String report) => [
      for (final l in const LineSplitter().convert(report))
        if (l.isNotEmpty && !l.startsWith('#')) l.replaceAll(' ', ''),
    ];

String mkvPathFor(String source) {
  final dot = source.lastIndexOf('.');
  final slash = source.lastIndexOf(Platform.pathSeparator);
  return '${dot > slash ? source.substring(0, dot) : source}.mkv';
}

/// Repackages [source] (WMV, AVI, FLV, ...) as an MKV next to it, embeds
/// [jpeg] as its cover, and only then deletes [source].
///
/// Audio and video are copied, not re-encoded. The original is deleted only
/// after the new file's audio/video packets were read back and found
/// identical (MD5 per stream) to the original's and the cover was verified;
/// on any failure the original is left untouched and the partial file removed.
///
/// [onProgress] receives 0..1 while copying. Returns the new file's path.
Future<String> convertToMkvWithCover({
  required String ffmpeg,
  required String source,
  required Uint8List jpeg,
  required String journalDir,
  Duration? duration,
  void Function(double)? onProgress,
}) async {
  final target = mkvPathFor(source);
  if (await File(target).exists() || await Directory(target).exists()) {
    throw CoverException('A file named ${target.split(Platform.pathSeparator).last} already exists next to this video.');
  }
  final part = '$target.part';
  final tmp = await Directory.systemTemp.createTemp('cover_frame_convert');
  final inHash = '${tmp.path}${Platform.pathSeparator}in.txt';
  try {
    // One pass over the source: write the MKV and hash the source packets.
    final proc = await Process.start(ffmpeg, [
      '-nostdin', '-hide_banner', '-v', 'error', '-y', '-progress', 'pipe:1',
      '-i', source,
      '-map', '0:v?', '-map', '0:a?', '-map', '0:s?', '-c', 'copy', '-f', 'matroska', part,
      '-map', '0:v?', '-map', '0:a?', '-c', 'copy', '-f', 'streamhash', '-hash', 'md5', inHash,
    ]);
    final errors = StringBuffer();
    final errDone = proc.stderr.transform(utf8.decoder).forEach(errors.write);
    final outDone = proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).forEach((line) {
      if (onProgress == null || duration == null || duration.inMicroseconds <= 0) return;
      if (line.startsWith('out_time_us=') || line.startsWith('out_time_ms=')) {
        final us = int.tryParse(line.substring(line.indexOf('=') + 1));
        if (us != null && us >= 0) onProgress((us / duration.inMicroseconds).clamp(0.0, 1.0));
      }
    });
    final code = await proc.exitCode;
    await Future.wait([errDone, outDone]);
    if (code != 0) {
      throw CoverException('Could not repackage this file as MKV: ${errors.toString().trim()}');
    }

    // Read the new file back and compare its packets with the source's.
    final check = await Process.run(ffmpeg, [
      '-nostdin', '-hide_banner', '-v', 'error', '-i', part,
      '-map', '0:v?', '-map', '0:a?', '-c', 'copy', '-f', 'streamhash', '-hash', 'md5', '-',
    ]);
    final want = _packetLines(await File(inHash).readAsString());
    final got = _packetLines('${check.stdout}');
    if (check.exitCode != 0 || want.isEmpty || want.length != got.length) {
      throw CoverException('The repackaged file could not be verified; the original was kept.');
    }
    for (var i = 0; i < want.length; i++) {
      if (want[i] != got[i]) {
        throw CoverException(
            'The repackaged file is not identical to the original (stream $i); the original was kept.');
      }
    }

    final edit = await planMatroskaCover(part, jpeg);
    await applyEdit(part, edit, journalDir);
    final back = await readMatroskaCover(part);
    await commitEdit(part, journalDir);
    if (back == null || back.bytes.length != jpeg.length) {
      throw CoverException('The cover could not be verified in the new file; the original was kept.');
    }

    await File(part).rename(target);
  } catch (_) {
    try {
      if (await File(part).exists()) await File(part).delete();
    } catch (_) {}
    rethrow;
  } finally {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  }
  // The new file is complete and verified; only now remove the original.
  try {
    await File(source).delete();
  } catch (e) {
    throw CoverException(
        'The MKV was created, but the original could not be deleted (${e is FileSystemException ? e.osError?.message ?? e.message : e}).');
  }
  return target;
}
