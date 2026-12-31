import 'dart:async';

import 'package:flutter/foundation.dart';

import 'cover/cancel_flag.dart';

/// One cover to be written, with everything needed to do it later.
class CoverJob {
  CoverJob({required this.path, required this.rewrites, required this.converts, required this.run});

  final String path;

  /// True when the whole file is copied (WMV, conversion to MKV). Until such a
  /// job is done no program, the player included, may have the file open.
  final bool rewrites;
  final bool converts;

  /// Does the work and returns the path of the file that holds the cover.
  final Future<String> Function(CoverJob job) run;

  final cancel = CancelFlag();
  final _done = Completer<void>();
  double progress = 0;

  /// Completes when the job has ended, well or badly; never with an error.
  Future<void> get done => _done.future;
}

/// Runs cover jobs in the background, so the next video can be opened while
/// the previous ones are still being written.
///
/// Jobs that copy a whole file run one after another. Writing a cover in place
/// takes a moment, so those jobs have a lane of their own and never wait
/// behind a long copy.
class CoverQueue extends ChangeNotifier {
  CoverQueue({required this.onDone, required this.onFailed});
  final void Function(CoverJob job, String resultPath) onDone;
  final void Function(CoverJob job, Object error) onFailed;

  final _waiting = <CoverJob>[];
  final _running = <CoverJob>[];
  bool _stopped = false;

  /// Jobs not finished yet, the running ones included.
  int get left => _waiting.length + _running.length;

  /// The job to show: the long one if there is one.
  CoverJob? get current {
    for (final j in _running) {
      if (j.rewrites) return j;
    }
    return _running.isEmpty ? null : _running.first;
  }

  /// The unfinished job for [path], if any.
  CoverJob? jobFor(String path) {
    for (final j in [..._running, ..._waiting]) {
      if (j.path == path) return j;
    }
    return null;
  }

  /// Adds [job]; false if the same file already has an unfinished one.
  bool add(CoverJob job) {
    if (_stopped || jobFor(job.path) != null) return false;
    _waiting.add(job);
    _startNext();
    notifyListeners();
    return true;
  }

  void setProgress(CoverJob job, double value) {
    // A copy reports many times a second; the screen shows whole percents.
    final changed = (value * 100).round() != (job.progress * 100).round();
    job.progress = value;
    if (changed) notifyListeners();
  }

  /// Drops the waiting jobs, stops the long one and waits until everything
  /// has been cleaned up. An in-place write is left to finish.
  Future<void> stop() async {
    _stopped = true;
    for (final j in _waiting) {
      j._done.complete();
    }
    _waiting.clear();
    for (final j in _running) {
      if (j.rewrites) j.cancel.cancel();
    }
    await Future.wait([for (final j in _running) j.done]);
  }

  void _startNext() {
    for (final lane in [true, false]) {
      if (_running.any((j) => j.rewrites == lane)) continue;
      final i = _waiting.indexWhere((j) => j.rewrites == lane);
      if (i >= 0) unawaited(_run(_waiting.removeAt(i)));
    }
  }

  Future<void> _run(CoverJob job) async {
    _running.add(job);
    String? result;
    Object? error;
    try {
      result = await job.run(job);
    } catch (e) {
      error = e;
    }
    _running.remove(job);
    job._done.complete();
    _startNext();
    if (_stopped) return;
    notifyListeners();
    result != null ? onDone(job, result) : onFailed(job, error!);
  }
}
