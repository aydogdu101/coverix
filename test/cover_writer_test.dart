// Exercises the cover writer on generated sample videos. Needs ffmpeg on PATH
// (skipped otherwise). Runs the same on macOS and Windows.
import 'dart:io';
import 'dart:typed_data';

import 'package:cover_frame/cover/asf_cover.dart';
import 'package:cover_frame/cover/cancel_flag.dart';
import 'package:cover_frame/cover/convert.dart';
import 'package:cover_frame/cover/cover_io.dart';
import 'package:flutter_test/flutter_test.dart';

late Directory dir;

String p(String name) => '${dir.path}${Platform.pathSeparator}$name';

Future<void> ffmpeg(List<String> args) async {
  final r = await Process.run('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', ...args]);
  if (r.exitCode != 0) fail('ffmpeg failed: ${r.stderr}');
}

/// MD5 of every audio/video packet stream, plus any demux errors.
Future<String> packets(String file, {List<String> filters = const []}) async {
  final r = await Process.run('ffmpeg',
      ['-v', 'error', '-i', file, '-map', '0:V', '-map', '0:a', '-c', 'copy', ...filters, '-f', 'streamhash', '-hash', 'md5', '-']);
  return '${r.stdout}${r.stderr}';
}

Future<void> copy(String from, String to) => File(p(from)).copy(p(to));

void main() {
  final hasFfmpeg = () {
    try {
      return Process.runSync('ffmpeg', ['-version']).exitCode == 0;
    } catch (_) {
      return false;
    }
  }();

  setUpAll(() async {
    if (!hasFfmpeg) return;
    dir = await Directory.systemTemp.createTemp('cover_frame_test');
    await ffmpeg([
      '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=24:duration=4',
      '-f', 'lavfi', '-i', 'sine=frequency=440:duration=4',
      '-c:v', 'mpeg4', '-c:a', 'aac', p('base.mkv'),
    ]);
    await ffmpeg(['-i', p('base.mkv'), '-c', 'copy', p('plain.mp4')]);
    await ffmpeg(['-i', p('base.mkv'), '-c', 'copy', '-movflags', '+faststart', p('fast.mp4')]);
    for (final c in ['red', 'green', 'blue']) {
      await ffmpeg(['-f', 'lavfi', '-i', 'color=c=$c:s=320x180:d=1', '-frames:v', '1', p('$c.jpg')]);
    }
    await File(p('fake.ttf')).writeAsBytes(List.generate(200000, (i) => (i * 31) & 0xFF));
    await ffmpeg([
      '-i', p('base.mkv'), '-c', 'copy',
      '-attach', p('red.jpg'), '-metadata:s:t:0', 'mimetype=image/jpeg', '-metadata:s:t:0', 'filename=cover.jpg',
      '-attach', p('fake.ttf'), '-metadata:s:t:1', 'mimetype=application/x-truetype-font',
      '-metadata:s:t:1', 'filename=fake.ttf', p('withcover.mkv'),
    ]);
    await ffmpeg([
      '-i', p('base.mkv'), '-i', p('red.jpg'), '-map', '0', '-map', '1', '-c', 'copy',
      '-disposition:v:1', 'attached_pic', p('withcover.mp4'),
    ]);
    await ffmpeg(['-i', p('base.mkv'), '-c:v', 'wmv2', '-c:a', 'wmav2', p('t.wmv')]);
    await ffmpeg(['-i', p('base.mkv'), '-c:v', 'mpeg4', '-c:a', 'mp3', p('t.avi')]);
    await ffmpeg(['-i', p('base.mkv'), '-c:v', 'flv', '-c:a', 'mp3', '-ar', '44100', p('t.flv')]);
    // MPEG-TS packages H.264 and AAC differently from MKV (start codes, ADTS).
    await ffmpeg(['-i', p('base.mkv'), '-c:v', 'libx264', '-bf', '2', '-c:a', 'aac', p('t.ts')]);
    await ffmpeg(['-i', p('base.mkv'), '-c:v', 'mpeg2video', '-c:a', 'mp2', p('t.mpg')]);
  });

  tearDownAll(() async {
    if (hasFfmpeg) await dir.delete(recursive: true);
  });

  for (final name in ['base.mkv', 'plain.mp4', 'fast.mp4', 'withcover.mkv', 'withcover.mp4']) {
    test('embeds and replaces a cover without touching packets: $name', () async {
      final work = 'work_$name';
      await copy(name, work);
      final kind = (await detectContainer(p(work))).kind;
      expect(kind, isNot(ContainerKind.unsupported));
      final before = await packets(p(work));
      expect(before, anyOf(contains('#stream#'), contains('MD5='))); // the report's form depends on the ffmpeg version
      final hadCover = name.startsWith('withcover');
      expect((await readCover(p(work), kind)) != null, hadCover);

      for (final c in ['green', 'blue']) {
        final jpeg = await File(p('$c.jpg')).readAsBytes();
        await writeCover(p(work), kind, jpeg, p('journal'));
        expect((await readCover(p(work), kind))!.bytes, jpeg);
      }
      expect(await packets(p(work)), before);
      // ffmpeg must see exactly one cover picture.
      final probe = await Process.run('ffprobe', [
        '-v', 'error', '-show_entries', 'stream=codec_name:stream_disposition=attached_pic', '-of', 'csv=p=0', p(work),
      ]);
      expect('mjpeg,1'.allMatches('${probe.stdout}').length, 1, reason: '${probe.stdout}${probe.stderr}');
    }, skip: !hasFfmpeg);

    test('an edit interrupted at any step stays playable and rolls back exactly: $name', () async {
      final original = await File(p(name)).readAsBytes();
      final before = await packets(p(name));
      final jpeg = Uint8List.fromList(await File(p('green.jpg')).readAsBytes());
      for (var step = 0; step <= 3; step++) {
        final work = 'int${step}_$name';
        await copy(name, work);
        final kind = (await detectContainer(p(work))).kind;
        await writeCoverInterrupted(p(work), kind, jpeg, p('journal'), step);
        expect(await packets(p(work)), before, reason: 'after interruption at step $step');
        expect(await recoverIfNeeded(p(work), p('journal')), isTrue);
        expect(await File(p(work)).readAsBytes(), original, reason: 'rollback after step $step');
      }
    }, skip: !hasFfmpeg);
  }

  test('AVI is reported as unable to hold a cover', () async {
    final info = await detectContainer(p('t.avi'));
    expect(info.kind, ContainerKind.unsupported);
    expect(info.formatName, 'AVI');
  }, skip: !hasFfmpeg);

  test('WMV: embeds and replaces a cover; everything after the header is unchanged', () async {
    await copy('t.wmv', 'cover.wmv');
    final file = p('cover.wmv');
    final info = await detectContainer(file);
    expect(info.kind, ContainerKind.asf);
    expect(await readCover(file, info.kind), isNull);
    final before = await packets(file);
    final lengthBefore = File(file).lengthSync();
    for (final color in ['green', 'red']) {
      final jpeg = Uint8List.fromList(await File(p('$color.jpg')).readAsBytes());
      await writeCover(file, info.kind, jpeg, p('journal'));
      final back = await readCover(file, info.kind);
      expect(back!.bytes, jpeg, reason: color);
      expect(back.mime, 'image/jpeg');
      expect(await packets(file), before, reason: color);
      expect(File('$file.coverix-part').existsSync(), isFalse);
    }
    // Replacing must not pile up pictures: the second cover takes the first one's place.
    final red = File(p('red.jpg')).lengthSync(), green = File(p('green.jpg')).lengthSync();
    expect(File(file).lengthSync() - lengthBefore, lessThan(red + 200));
    expect(green, greaterThan(0));
  }, skip: !hasFfmpeg);

  test('WMV: an interruption before the new copy takes over leaves the original untouched', () async {
    await copy('t.wmv', 'stop.wmv');
    final file = p('stop.wmv');
    final original = File(file).readAsBytesSync();
    final jpeg = Uint8List.fromList(await File(p('green.jpg')).readAsBytes());
    await writeAsfCover(file, jpeg, stopBeforeReplace: true);
    expect(File(file).readAsBytesSync(), original);
    expect(File('$file.coverix-part').existsSync(), isTrue);
    // The next run clears the leftover and completes.
    await writeAsfCover(file, jpeg);
    expect((await readAsfCover(file))!.bytes, jpeg);
    expect(File('$file.coverix-part').existsSync(), isFalse);
  }, skip: !hasFfmpeg);

  test('a cancelled conversion leaves the original and no partial file', () async {
    await copy('t.ts', 'cancel.ts');
    final before = await File(p('cancel.ts')).readAsBytes();
    final cancel = CancelFlag();
    await expectLater(
      convertToMkvWithCover(
        ffmpeg: (await findFfmpeg())!,
        source: p('cancel.ts'),
        jpeg: await File(p('green.jpg')).readAsBytes(),
        journalDir: p('journal'),
        duration: const Duration(seconds: 4),
        // The copy is written by now; stop before it is accepted.
        onProgress: (_) => cancel.cancel(),
        cancel: cancel,
      ),
      throwsA(isA<CoverException>()),
    );
    expect(await File(p('cancel.ts')).readAsBytes(), before);
    expect(await File(p('cancel.mkv')).exists(), isFalse);
    expect(await File(p('cancel.mkv.part')).exists(), isFalse);
  }, skip: !hasFfmpeg);

  test('cancelling ends a running ffmpeg at once', () async {
    await copy('t.ts', 'running.ts');
    // Stands in for a conversion that would take minutes: reads in real time.
    final slow = File(p('slow_ffmpeg.sh'));
    final real = (await findFfmpeg())!;
    await slow.writeAsString('#!/bin/sh\nexec "$real" -stream_loop -1 -re "\$@"\n');
    await Process.run('chmod', ['+x', slow.path]);
    final cancel = CancelFlag();
    final watch = Stopwatch()..start();
    Future<void>.delayed(const Duration(seconds: 1), cancel.cancel);
    await expectLater(
      convertToMkvWithCover(
        ffmpeg: slow.path,
        source: p('running.ts'),
        jpeg: await File(p('green.jpg')).readAsBytes(),
        journalDir: p('journal'),
        cancel: cancel,
      ),
      throwsA(isA<CoverException>()),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    expect(await File(p('running.ts')).exists(), isTrue);
    expect(await File(p('running.mkv.part')).exists(), isFalse);
  }, skip: !hasFfmpeg || Platform.isWindows);

  for (final name in ['t.wmv', 't.avi', 't.flv', 't.ts', 't.mpg']) {
    test('repackages as MKV with cover, keeps packets, deletes the original: $name', () async {
      final work = 'conv_${name.replaceAll('.', '_')}.${name.split('.').last}';
      await copy(name, work);
      // The TS sample is compared in one common packaging, as the app does.
      final filters = name == 't.ts' ? ['-bsf:v', 'h264_metadata', '-bsf:a', 'aac_adtstoasc'] : <String>[];
      final before =
          (await packets(p(work), filters: filters)).split('\n').where((l) => !l.startsWith('#')).join('\n');
      final jpeg = Uint8List.fromList(await File(p('green.jpg')).readAsBytes());
      final out = await convertToMkvWithCover(
          ffmpeg: (await findFfmpeg())!, source: p(work), jpeg: jpeg, journalDir: p('journal'));
      expect(out, mkvPathFor(p(work)));
      expect(await File(p(work)).exists(), isFalse);
      expect(File('$out.part').existsSync(), isFalse);
      expect((await readCover(out, ContainerKind.matroska))!.bytes, jpeg);
      final after = (await packets(out, filters: filters)).split('\n').where((l) => !l.startsWith('#')).join('\n');
      expect(after, before);
    }, skip: !hasFfmpeg);
  }

  test('refuses to convert when the MKV name is taken, and keeps the original', () async {
    await copy('t.wmv', 'taken.wmv');
    await copy('base.mkv', 'taken.mkv');
    final jpeg = Uint8List.fromList(await File(p('green.jpg')).readAsBytes());
    await expectLater(
        convertToMkvWithCover(
            ffmpeg: (await findFfmpeg())!, source: p('taken.wmv'), jpeg: jpeg, journalDir: p('journal')),
        throwsA(isA<CoverException>()));
    expect(await File(p('taken.wmv')).exists(), isTrue);
  }, skip: !hasFfmpeg);
}
