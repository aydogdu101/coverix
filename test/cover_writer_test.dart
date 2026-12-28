// Exercises the cover writer on generated sample videos. Needs ffmpeg on PATH
// (skipped otherwise). Runs the same on macOS and Windows.
import 'dart:io';
import 'dart:typed_data';

import 'package:cover_frame/cover/cover_io.dart';
import 'package:flutter_test/flutter_test.dart';

late Directory dir;

String p(String name) => '${dir.path}${Platform.pathSeparator}$name';

Future<void> ffmpeg(List<String> args) async {
  final r = await Process.run('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', ...args]);
  if (r.exitCode != 0) fail('ffmpeg failed: ${r.stderr}');
}

/// MD5 of every audio/video packet stream, plus any demux errors.
Future<String> packets(String file) async {
  final r = await Process.run(
      'ffmpeg', ['-v', 'error', '-i', file, '-map', '0:V', '-map', '0:a', '-c', 'copy', '-f', 'streamhash', '-hash', 'md5', '-']);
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
      expect(before, contains('#stream#'));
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

  test('WMV is reported as unable to hold a cover', () async {
    final info = await detectContainer(p('t.wmv'));
    expect(info.kind, ContainerKind.unsupported);
    expect(info.formatName, 'WMV');
  }, skip: !hasFfmpeg);
}
