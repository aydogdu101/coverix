import 'dart:io';

import 'cover_types.dart';

/// Lets a long job be stopped from outside: it ends the helper process that is
/// running and makes the job fail at its next [check], so that the job's own
/// clean-up runs and the original file stays as it was.
class CancelFlag {
  bool _cancelled = false;
  Process? _process;

  bool get cancelled => _cancelled;

  /// Ends the helper at once: asked politely, ffmpeg may go on for a while, and
  /// what it was writing is thrown away anyway.
  void cancel() {
    _cancelled = true;
    _process?.kill(ProcessSignal.sigkill);
  }

  void check() {
    if (_cancelled) throw CoverException('Stopped before it was finished; the original was kept.');
  }

  /// Makes [process] the one that [cancel] ends.
  void watch(Process process) {
    _process = process;
    if (_cancelled) process.kill(ProcessSignal.sigkill);
  }
}
