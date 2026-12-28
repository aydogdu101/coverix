// Developer tool: exercises the cover reader/writer without the GUI.
//   dart run tool/cover_cli.dart info <video>
//   dart run tool/cover_cli.dart read <video> <out-image>
//   dart run tool/cover_cli.dart write <video> <jpeg>
//   dart run tool/cover_cli.dart interrupt <video> <jpeg> <n>   (simulated crash)
//   dart run tool/cover_cli.dart recover <video>
import 'dart:io';

import 'package:cover_frame/cover/cover_io.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('usage: cover_cli info|read|write <video> [image]');
    exit(64);
  }
  final path = args[1];
  final info = await detectContainer(path);
  final journalDir = '${Directory.systemTemp.path}/cover_frame_journal';
  try {
    switch (args[0]) {
      case 'info':
        final c = await readCover(path, info.kind);
        stdout.writeln('kind=${info.kind.name} reason=${info.reason ?? '-'} '
            'cover=${c == null ? 'none' : '${c.name} ${c.mime} ${c.bytes.length} bytes'}');
      case 'read':
        final c = await readCover(path, info.kind);
        if (c == null) {
          stdout.writeln('no cover');
          exit(1);
        }
        await File(args[2]).writeAsBytes(c.bytes);
      case 'write':
        await writeCover(path, info.kind, await File(args[2]).readAsBytes(), journalDir);
        stdout.writeln('ok');
      case 'interrupt': // interrupt <video> <jpeg> <patches-to-apply>
        await writeCoverInterrupted(
            path, info.kind, await File(args[2]).readAsBytes(), journalDir, int.parse(args[3]));
      case 'recover':
        stdout.writeln(await recoverIfNeeded(path, journalDir) ? 'recovered' : 'nothing to recover');
    }
  } on CoverException catch (e) {
    stderr.writeln('error: $e');
    exit(2);
  }
}
