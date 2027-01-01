import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import 'backdrop.dart';
import 'cover/convert.dart';
import 'cover/cover_io.dart';
import 'cover_queue.dart';
import 'crop_dialog.dart';
import 'strings.dart';
import 'window_buttons.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // Keep the accessibility tree available so the controls can be reached by
  // assistive tools and UI automation.
  SemanticsBinding.instance.ensureSemantics();
  runApp(CoverFrameApp(initialPath: args.isNotEmpty ? args.first : null));
}

class CoverFrameApp extends StatelessWidget {
  const CoverFrameApp({super.key, this.initialPath});
  final String? initialPath;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Coverix',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF4D6FD6), brightness: Brightness.dark),
        scaffoldBackgroundColor: const Color(0xFF080A18),
        useMaterial3: true,
      ),
      // Right to left for Arabic, Persian and Urdu (the language follows the system).
      builder: (context, child) => Directionality(
        textDirection: S.direction,
        // The window buttons lie above every page and dialog, so the window can
        // always be closed.
        child: Platform.isWindows
            ? Stack(children: [
                Positioned.fill(child: child!),
                const Positioned(top: 0, right: 0, child: WindowButtons()),
              ])
            : child!,
      ),
      home: HomePage(initialPath: initialPath),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.initialPath});
  final String? initialPath;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // Set COVER_FRAME_DEBUG=1 to print mpv's log to stdout.
  static final bool _debug = Platform.environment.containsKey('COVER_FRAME_DEBUG');
  late final Player _player = Player(
    configuration: PlayerConfiguration(logLevel: _debug ? MPVLogLevel.debug : MPVLogLevel.error),
  );
  late final VideoController _video;
  final _focus = FocusNode();
  final _videoKey = GlobalKey();
  static const _window = MethodChannel('cover_frame/window');
  final _subs = <StreamSubscription<dynamic>>[];

  String? _path;
  ContainerInfo? _container;
  ExistingCover? _cover;
  String? _coverError;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  bool _dragOver = false;
  bool _busy = false;
  double? _scrubValue;
  bool _scrubSeekRunning = false;
  double? _scrubPending;
  int _openToken = 0;
  String? _ffmpeg;
  late final _queue = CoverQueue(onDone: _jobDone, onFailed: _jobFailed);
  late final AppLifecycleListener _lifecycle;
  bool _askingToQuit = false;

  /// Videos dropped together that have not had their turn in the window yet.
  final _upNext = <String>[];

  @override
  void initState() {
    super.initState();
    // The video surface must exist before any file is loaded: a file opened
    // without it plays with no picture ("No render context set").
    _video = VideoController(_player);
    _subs.add(_player.stream.position.listen((p) {
      if (_scrubValue == null) setState(() => _position = p);
    }));
    _subs.add(_player.stream.duration.listen((d) => setState(() => _duration = d)));
    _subs.add(_player.stream.playing.listen((p) => setState(() => _playing = p)));
    if (_debug) {
      // ignore: avoid_print
      _subs.add(_player.stream.log.listen((l) => print('mpv [${l.prefix}] ${l.level}: ${l.text.trimRight()}')));
    }
    _queue.addListener(() {
      if (mounted) setState(() {});
    });
    _lifecycle = AppLifecycleListener(onExitRequested: _exitRequested);
    findFfmpeg().then((f) {
      if (mounted) setState(() => _ffmpeg = f);
    });
    _window.setMethodCallHandler((call) async {
      if (call.method == 'open' && call.arguments is String) await _open(call.arguments as String);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      String? initial = widget.initialPath;
      try {
        initial ??= await _window.invokeMethod<String>('initialFile');
      } catch (_) {} // no native bridge on this platform
      if (initial != null && initial != _path) await _open(initial);
    });
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _lifecycle.dispose();
    _player.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<String> _journalDir() async {
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}${Platform.pathSeparator}journal';
  }

  Future<void> _open(String path) async {
    final job = _queue.jobFor(path);
    if (job != null && job.rewrites) {
      _toast(S.stillWorking);
      return;
    }
    final token = ++_openToken;
    setState(() {
      _path = path;
      _container = null;
      _cover = null;
      _coverError = null;
      _position = Duration.zero;
      _duration = Duration.zero;
    });
    // Playback starts first; everything about the cover is looked up alongside.
    unawaited(_player.open(Media(path), play: true));
    _focus.requestFocus();
    // A drop leaves the source app (Finder/Explorer) in front; come forward so
    // the video is drawn and the controls respond right away.
    unawaited(_window.invokeMethod<void>('activate').catchError((Object _) {}));
    try {
      // A cover being written right now is no interrupted edit: let it finish.
      await job?.done;
      final recovered = await recoverIfNeeded(path, await _journalDir());
      final info = await detectContainer(path);
      final cover = await readCover(path, info.kind);
      if (token != _openToken || !mounted) return;
      setState(() {
        _container = info;
        _cover = cover;
      });
      if (recovered) _toast(S.recovered);
    } catch (e) {
      if (token != _openToken || !mounted) return;
      setState(() {
        _container = ContainerInfo(ContainerKind.unsupported, e.toString());
        _coverError = e.toString();
      });
    }
  }

  /// Opens the system file chooser, starting in the folder of the current
  /// video so the next file is one click away.
  Future<void> _pickFile() async {
    final current = _path;
    final file = await openFile(initialDirectory: current == null ? null : File(current).parent.path);
    if (file != null) await _open(file.path);
    _focus.requestFocus();
  }

  /// Takes the videos dropped together: the first is opened, the others wait
  /// and follow one by one as each cover is handed to the queue.
  void _openDropped(List<String> paths) {
    if (paths.isEmpty) return;
    final sorted = [...paths]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    setState(() {
      _upNext
        ..clear()
        ..addAll(sorted.skip(1));
    });
    unawaited(_open(sorted.first));
  }

  /// Opens the next waiting video, if any; also the way to pass one over.
  void _openNext() {
    if (_upNext.isEmpty) return;
    final next = _upNext.first;
    setState(() => _upNext.removeAt(0));
    unawaited(_open(next));
  }

  void _toast(String text, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        width: 460,
        backgroundColor: error ? const Color(0xFF8B2A2A) : null,
        duration: Duration(seconds: error ? 8 : 3),
      ));
  }

  bool get _canConvert => _container?.kind == ContainerKind.unsupported && _ffmpeg != null;

  /// For containers that cannot hold a cover: repackage as MKV (no
  /// re-encoding), embed the frame, then delete the original.
  Future<void> _convertAndSetCover() async {
    final path = _path;
    final ffmpeg = _ffmpeg;
    if (path == null || ffmpeg == null || _busy || _queue.jobFor(path) != null) return;
    setState(() => _busy = true);
    try {
      await _player.pause();
      final captured = await _captureFrame();
      if (captured == null || captured.isEmpty) {
        _toast(S.captureFailed, error: true);
        return;
      }
      if (!mounted) return;
      final frame = await showCropDialog(context, captured);
      if (frame == null) return;
      final sep = Platform.pathSeparator;
      final oldName = path.split(sep).last;
      final newName = mkvPathFor(path).split(sep).last;
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(S.convertTitle),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(S.convertBody(oldName, newName)),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: Image.memory(frame, fit: BoxFit.contain),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(S.cancel)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(S.convert)),
          ],
        ),
      );
      if (ok != true) return;
      final journalDir = await _journalDir();
      final duration = _duration;
      await _enqueue(CoverJob(
        path: path,
        rewrites: true,
        converts: true,
        run: (job) => convertToMkvWithCover(
          ffmpeg: ffmpeg,
          source: path,
          jpeg: frame,
          journalDir: journalDir,
          duration: duration,
          onProgress: (v) => _queue.setProgress(job, v),
          cancel: job.cancel,
        ),
      ));
    } finally {
      if (mounted) setState(() => _busy = false);
      _focus.requestFocus();
    }
  }

  Future<void> _setCover() async {
    final path = _path;
    final info = _container;
    if (path == null || info == null || info.kind == ContainerKind.unsupported || _busy) return;
    if (_queue.jobFor(path) != null) return;
    setState(() => _busy = true);
    try {
      await _player.pause();
      final captured = await _captureFrame();
      if (captured == null || captured.isEmpty) {
        _toast(S.captureFailed, error: true);
        return;
      }
      if (!mounted) return;
      final frame = await showCropDialog(context, captured);
      if (frame == null) return;
      final old = _cover;
      if (old != null) {
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (_) => _ReplaceDialog(oldCover: old.bytes, newCover: frame),
        );
        if (ok != true) return;
      }
      final journalDir = await _journalDir();
      await _enqueue(CoverJob(
        path: path,
        // A WMV is replaced by a new copy with the cover in it.
        rewrites: info.kind == ContainerKind.asf,
        converts: false,
        run: (job) async {
          await writeCover(path, info.kind, frame, journalDir, onProgress: (v) {
            job.cancel.check();
            _queue.setProgress(job, v);
          });
          return path;
        },
      ));
    } catch (e) {
      _toast('${S.writeFailed} $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
      _focus.requestFocus();
    }
  }

  /// Hands [job] to the queue. A job that replaces or deletes the file needs
  /// it closed (Windows insists), so the window is then ready for the next one.
  Future<void> _enqueue(CoverJob job) async {
    if (job.rewrites && _path == job.path) {
      ++_openToken;
      await _player.stop();
      if (!mounted) return;
      setState(() {
        _path = null;
        _container = null;
        _cover = null;
        _coverError = null;
      });
    }
    if (!_queue.add(job)) return;
    if (job.rewrites) _toast(S.queued);
    _openNext();
  }

  Future<void> _jobDone(CoverJob job, String result) async {
    unawaited(_window.invokeMethod<void>('fileChanged', result).catchError((Object _) {}));
    final name = result.split(Platform.pathSeparator).last;
    _toast(job.converts
        ? S.converted(name)
        : _path == job.path
            ? S.embedded
            : '$name: ${S.embedded}');
    if (_path != result) return;
    // Show what the file really holds now.
    try {
      final info = await detectContainer(result);
      final cover = await readCover(result, info.kind);
      if (mounted && _path == result) setState(() => _cover = cover);
    } catch (_) {}
  }

  void _jobFailed(CoverJob job, Object error) {
    final name = job.path.split(Platform.pathSeparator).last;
    _toast('$name: ${job.converts ? S.convertFailed : S.writeFailed} $error', error: true);
  }

  /// Quitting with unfinished jobs is asked about first; then the jobs are
  /// stopped cleanly, so no half-written copy is left next to a video.
  Future<ui.AppExitResponse> _exitRequested() async {
    if (_queue.left == 0) return ui.AppExitResponse.exit;
    if (_askingToQuit || !mounted) return ui.AppExitResponse.cancel;
    _askingToQuit = true;
    try {
      final quit = await showDialog<bool>(
        context: context,
        builder: (_) => ListenableBuilder(
          listenable: _queue,
          builder: (context, _) => AlertDialog(
            title: Text(S.quitTitle),
            content: Text(S.quitBody(_queue.left)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, true), child: Text(S.quit)),
              FilledButton(onPressed: () => Navigator.pop(context, false), child: Text(S.cancel)),
            ],
          ),
        ),
      );
      if (quit != true) return ui.AppExitResponse.cancel;
      await _queue.stop().timeout(const Duration(seconds: 15), onTimeout: () {});
      return ui.AppExitResponse.exit;
    } finally {
      _askingToQuit = false;
    }
  }

  /// Returns the current frame as JPEG.
  ///
  /// SDR video: the decoded frame at its native size, straight from mpv.
  /// HDR video (PQ/HLG): mpv's raw frame is not tone-mapped and would look
  /// wrong as a cover, so the picture as rendered on screen is captured instead.
  Future<Uint8List?> _captureFrame() async {
    var hdr = false;
    try {
      final gamma = await _native.getProperty('video-params/gamma');
      hdr = gamma == 'pq' || gamma == 'hlg';
    } catch (_) {}
    if (hdr) {
      try {
        final rendered = await _captureRendered();
        if (rendered != null) return rendered;
      } catch (_) {}
    }
    // The frame comes from the renderer; if the window is not being drawn
    // (hidden, minimised) it never answers, so do not wait forever.
    return _player.screenshot(format: 'image/jpeg').timeout(const Duration(seconds: 10), onTimeout: () => null);
  }

  Future<Uint8List?> _captureRendered() async {
    final w = _player.state.width, h = _player.state.height;
    final boundary = _videoKey.currentContext?.findRenderObject();
    if (w == null || h == null || w <= 0 || h <= 0 || boundary is! RenderRepaintBoundary) return null;
    // The video is letterboxed inside the boundary; find its rectangle.
    final box = boundary.size;
    final scale = (box.width / w) < (box.height / h) ? box.width / w : box.height / h;
    final vw = w * scale, vh = h * scale;
    final outW = w > 1920 ? 1920 : w;
    final ratio = outW / vw;
    final image = await boundary.toImage(pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final iw = image.width, ih = image.height;
    image.dispose();
    if (data == null) return null;
    final crop = _CropJob(
      data.buffer.asUint8List(),
      iw,
      ih,
      ((box.width - vw) / 2 * ratio).round(),
      ((box.height - vh) / 2 * ratio).round(),
      (vw * ratio).round(),
      (vh * ratio).round(),
    );
    return compute(_encodeCrop, crop);
  }

  String _reasonText(ContainerInfo info) {
    final format = info.formatName;
    if (format != null) return S.cannotHoldCover(format);
    return _coverError ?? info.reason ?? S.cannotHoldCover(null);
  }

  NativePlayer get _native => _player.platform as NativePlayer;

  void _seekRelative(int seconds) {
    var target = _position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (_duration > Duration.zero && target > _duration) target = _duration;
    _player.seek(target);
  }

  Future<void> _frameStep(bool forward) async {
    await _player.pause();
    await _native.command([forward ? 'frame-step' : 'frame-back-step']);
  }

  // While the slider is dragged, jump between keyframes (cheap, also over the
  // network); the exact frame is decoded once the slider is released.
  Future<void> _scrubTo(double ms) async {
    _scrubPending = ms;
    if (_scrubSeekRunning) return;
    _scrubSeekRunning = true;
    try {
      while (_scrubPending != null) {
        final v = _scrubPending!;
        _scrubPending = null;
        await _native.command(['seek', (v / 1000).toStringAsFixed(3), 'absolute+keyframes']);
      }
    } finally {
      _scrubSeekRunning = false;
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_path == null || event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      _player.playOrPause();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _seekRelative(-5);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _seekRelative(5);
    } else if (key == LogicalKeyboardKey.keyO) {
      _pickFile();
    } else if (key == LogicalKeyboardKey.keyC) {
      _canConvert ? _convertAndSetCover() : _setCover();
    } else if (key == LogicalKeyboardKey.keyN) {
      _openNext();
    } else if (key == LogicalKeyboardKey.comma) {
      _frameStep(false);
    } else if (key == LogicalKeyboardKey.period) {
      _frameStep(true);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: DropTarget(
          onDragEntered: (_) => setState(() => _dragOver = true),
          onDragExited: (_) => setState(() => _dragOver = false),
          onDragDone: (details) {
            setState(() => _dragOver = false);
            _openDropped([for (final f in details.files) f.path]);
          },
          child: Stack(
            children: [
              const Positioned.fill(child: CustomPaint(painter: BackdropPainter())),
              Column(
                children: [
                  _topBar(),
                  Expanded(child: _path == null ? _emptyState() : _videoArea()),
                  if (_queue.left > 0) _queueStrip(),
                  if (_path != null) _controls(),
                ],
              ),
              if (_dragOver)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0x334D6FD6),
                        border: Border.all(color: const Color(0xFF4D6FD6), width: 3),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The window's top row, as in XEEP Vault: on the Mac the window has no
  /// title bar of its own, its three buttons stand in this row, and the row
  /// (handled by the system above the Flutter view) moves the window. Windows
  /// works the same way, with [WindowButtons] on the right.
  Widget _topBar() {
    final path = _path;
    return Container(
      height: Platform.isMacOS ? 52 : topRowHeight,
      color: const Color(0x800A0D1F),
      padding: EdgeInsets.symmetric(horizontal: Platform.isMacOS ? 84 : (Platform.isWindows ? windowButtonsWidth + 12 : 12)),
      alignment: Alignment.center,
      child: Text(
        path == null ? 'Coverix · Video cover frame' : path.split(Platform.pathSeparator).last,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xA3FFFFFF)),
      ),
    );
  }

  Widget _emptyState() {
    return WindowDragArea(
      child: InkWell(
        onTap: _pickFile,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.movie_outlined, size: 72, color: Colors.white38),
              const SizedBox(height: 16),
              Text(S.dropHint, style: const TextStyle(fontSize: 20, color: Colors.white70)),
              const SizedBox(height: 8),
              Text(S.dropSubHint, style: const TextStyle(color: Colors.white38)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _videoArea() {
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: () {
              _player.playOrPause();
              _focus.requestFocus();
            },
            // A click plays or pauses; a drag moves the window.
            onPanStart: (_) => startWindowDrag(),
            child: RepaintBoundary(
              key: _videoKey,
              child: Video(controller: _video, controls: NoVideoControls, fill: Colors.transparent),
            ),
          ),
        ),
        Positioned(top: 12, right: 12, child: _coverBadge()),
      ],
    );
  }

  Widget _coverBadge() {
    final cover = _cover;
    if (cover == null) return const SizedBox.shrink();
    return Material(
      color: const Color(0xCC0D1024),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => Dialog(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Image.memory(cover.bytes, fit: BoxFit.contain),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(S.currentCover, style: const TextStyle(fontSize: 11, color: Colors.white70)),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.memory(cover.bytes, width: 160, fit: BoxFit.contain, gaplessPlayback: true),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// What is being written in the background and how many jobs are left.
  Widget _queueStrip() {
    final job = _queue.current;
    if (job == null) return const SizedBox.shrink();
    final name = job.path.split(Platform.pathSeparator).last;
    final action = job.converts ? S.converting : S.writing;
    return Container(
      color: const Color(0xB30A0D1F),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(value: job.rewrites ? job.progress : null, minHeight: 2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    job.rewrites ? '$action ${(100 * job.progress).round()}% · $name' : '$action · $name',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ),
                const SizedBox(width: 12),
                Text(S.jobsLeft(_queue.left),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _controls() {
    final info = _container;
    final supported = info != null && info.kind != ContainerKind.unsupported;
    final durMs = _duration.inMilliseconds.toDouble();
    final posMs = (_scrubValue ?? _position.inMilliseconds.toDouble()).clamp(0.0, durMs <= 0 ? 0.0 : durMs);
    return Container(
      color: const Color(0x800A0D1F),
      // The drag area lies behind the controls: the gaps between them move
      // the window, the controls themselves keep their own clicks and drags.
      child: Stack(children: [
        const Positioned.fill(child: WindowDragArea()),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: _controlRows(info, supported, durMs, posMs),
        ),
      ]),
    );
  }

  Widget _controlRows(ContainerInfo? info, bool supported, double durMs, double posMs) {
    return _ltr(Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(_fmt(Duration(milliseconds: posMs.round())),
                  style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
              Expanded(
                child: Slider(
                  value: posMs,
                  max: durMs <= 0 ? 1 : durMs,
                  onChangeStart: durMs <= 0 ? null : (v) => setState(() => _scrubValue = v),
                  onChanged: durMs <= 0
                      ? null
                      : (v) {
                          setState(() => _scrubValue = v);
                          _scrubTo(v);
                        },
                  onChangeEnd: durMs <= 0
                      ? null
                      : (v) async {
                          _scrubPending = null;
                          await _player.seek(Duration(milliseconds: v.round()));
                          if (mounted) {
                            setState(() {
                              _position = Duration(milliseconds: v.round());
                              _scrubValue = null;
                            });
                          }
                          _focus.requestFocus();
                        },
                ),
              ),
              Text(_fmt(_duration), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
          Row(
            children: [
              IconButton(
                tooltip: S.prevFrame,
                onPressed: () => _frameStep(false),
                icon: const Icon(Icons.skip_previous),
              ),
              IconButton.filledTonal(
                tooltip: S.playPause,
                onPressed: _player.playOrPause,
                icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
              ),
              IconButton(
                tooltip: S.nextFrame,
                onPressed: () => _frameStep(true),
                icon: const Icon(Icons.skip_next),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (info != null && !supported)
                      Text(_canConvert ? S.convertHint(info.formatName ?? '') : _reasonText(info),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textDirection: S.direction,
                          style: const TextStyle(color: Color(0xFFFFB86B), fontSize: 12)),
                  ],
                ),
              ),
              if (_upNext.isNotEmpty)
                // The videos still waiting; a click (or N) passes this one over.
                IconButton(
                  onPressed: _openNext,
                  icon: Badge(label: Text('${_upNext.length}'), child: const Icon(Icons.playlist_play)),
                ),
              IconButton(
                tooltip: S.openFile,
                onPressed: _pickFile,
                icon: const Icon(Icons.folder_open),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: supported || info == null ? '' : _reasonText(info),
                child: FilledButton.icon(
                  onPressed: _busy || _queue.jobFor(_path!) != null
                      ? null
                      : supported
                          ? _setCover
                          : _canConvert
                              ? _convertAndSetCover
                              : null,
                  icon: _busy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.photo_camera),
                  label: Text(!supported && _canConvert ? S.convertAndSetCover : S.setCover, textDirection: S.direction),
                ),
              ),
            ],
          ),
        ],
      ));
  }
}

/// The transport row reads left to right in every language.
Widget _ltr(Widget child) => Directionality(textDirection: TextDirection.ltr, child: child);

String _fmt(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

class _ReplaceDialog extends StatelessWidget {
  const _ReplaceDialog({required this.oldCover, required this.newCover});
  final Uint8List oldCover;
  final Uint8List newCover;

  @override
  Widget build(BuildContext context) {
    Widget pane(String label, Uint8List bytes) => Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ],
          ),
        );
    return AlertDialog(
      title: Text(S.replaceTitle),
      content: SizedBox(
        width: 760,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [pane(S.oldCover, oldCover), const SizedBox(width: 16), pane(S.newCover, newCover)],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(S.cancel)),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(S.replace)),
      ],
    );
  }
}

class _CropJob {
  _CropJob(this.rgba, this.width, this.height, this.x, this.y, this.w, this.h);
  final Uint8List rgba;
  final int width, height, x, y, w, h;
}

/// Crops the captured RGBA picture to the video rectangle and encodes JPEG.
/// Returns null when the capture is blank (texture could not be read back).
Uint8List? _encodeCrop(_CropJob j) {
  final full = img.Image.fromBytes(
      width: j.width, height: j.height, bytes: j.rgba.buffer, numChannels: 4, order: img.ChannelOrder.rgba);
  final x = j.x.clamp(0, j.width - 1), y = j.y.clamp(0, j.height - 1);
  final w = j.w.clamp(1, j.width - x), h = j.h.clamp(1, j.height - y);
  final cut = img.copyCrop(full, x: x, y: y, width: w, height: h);
  var blank = true;
  for (var i = 0; i < 400 && blank; i++) {
    final p = cut.getPixel((i * 7919) % w, (i * 104729) % h);
    if (p.r > 8 || p.g > 8 || p.b > 8) blank = false;
  }
  if (blank) return null;
  return img.encodeJpg(cut.convert(numChannels: 3), quality: 92);
}
