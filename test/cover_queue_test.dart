import 'dart:async';

import 'package:cover_frame/cover_queue.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late CoverQueue queue;
  late List<String> log;
  late Map<String, Completer<String>> work;

  CoverJob job(String path, {bool rewrites = true}) => CoverJob(
        path: path,
        rewrites: rewrites,
        converts: rewrites,
        run: (job) async {
          log.add('start $path');
          final result = await (work[path] = Completer<String>()).future;
          job.cancel.check();
          return result;
        },
      );

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    log = [];
    work = {};
    queue = CoverQueue(
      onDone: (j, result) => log.add('done $result'),
      onFailed: (j, e) => log.add('failed ${j.path}'),
    );
  });

  test('long jobs run one after another and are counted', () async {
    queue.add(job('a'));
    queue.add(job('b'));
    queue.add(job('c'));
    expect(log, ['start a']);
    expect(queue.left, 3);
    expect(queue.current!.path, 'a');

    work['a']!.complete('a2');
    await settle();
    expect(log, ['start a', 'start b', 'done a2']);
    expect(queue.left, 2);
  });

  test('a failed job does not stop the ones behind it', () async {
    queue.add(job('a'));
    queue.add(job('b'));
    work['a']!.completeError('no');
    await settle();
    expect(log, ['start a', 'start b', 'failed a']);
    work['b']!.complete('b');
    await settle();
    expect(queue.left, 0);
  });

  test('an in-place write does not wait behind a long copy', () async {
    queue.add(job('long'));
    queue.add(job('quick', rewrites: false));
    expect(log, ['start long', 'start quick']);
    expect(queue.current!.path, 'long');
  });

  test('a file has at most one unfinished job', () async {
    expect(queue.add(job('a')), isTrue);
    expect(queue.add(job('b')), isTrue);
    expect(queue.add(job('a')), isFalse);
    expect(queue.add(job('b', rewrites: false)), isFalse);
    work['a']!.complete('a');
    await settle();
    expect(queue.add(job('a')), isTrue);
  });

  test('stopping drops waiting jobs, cancels the long one, lets an in-place write finish', () async {
    final long = job('long'), quick = job('quick', rewrites: false);
    queue.add(long);
    queue.add(quick);
    queue.add(job('waiting'));
    var stopped = false;
    unawaited(queue.stop().then((_) => stopped = true));
    expect(long.cancel.cancelled, isTrue);
    expect(quick.cancel.cancelled, isFalse);
    work['long']!.complete('x');
    await settle();
    expect(stopped, isFalse);
    work['quick']!.complete('x');
    await settle();
    expect(stopped, isTrue);
    expect(log, ['start long', 'start quick']);
    expect(queue.add(job('late')), isFalse);
  });
}
