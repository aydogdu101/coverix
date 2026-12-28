import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import 'strings.dart';

/// Width / height of the crop frame. File managers show thumbnails in square
/// cells, so a square cover fills the cell and shows the subject largest.
const double coverAspect = 1.0;

/// Lets the user pick the part of [jpeg] that becomes the cover: a frame with
/// a fixed aspect ratio that can be moved and resized. Returns the JPEG to
/// embed (cropped, or the whole frame), or null when cancelled.
Future<Uint8List?> showCropDialog(BuildContext context, Uint8List jpeg) async {
  final codec = await ui.instantiateImageCodec(jpeg);
  final frame = await codec.getNextFrame();
  final size = Size(frame.image.width.toDouble(), frame.image.height.toDouble());
  frame.image.dispose();
  if (!context.mounted) return null;
  final choice = await showDialog<_Choice>(
    context: context,
    builder: (_) => _CropDialog(jpeg: jpeg, imageSize: size),
  );
  if (choice == null) return null;
  final rect = choice.rect;
  if (rect == null) return jpeg;
  return compute(_cropJpeg, _CropRequest(jpeg, rect.left.round(), rect.top.round(), rect.width.round(), rect.height.round()));
}

class _Choice {
  _Choice(this.rect);

  /// Crop rectangle in image pixels; null = use the whole frame.
  final Rect? rect;
}

class _CropRequest {
  _CropRequest(this.jpeg, this.x, this.y, this.w, this.h);
  final Uint8List jpeg;
  final int x, y, w, h;
}

Uint8List _cropJpeg(_CropRequest r) {
  final src = img.decodeJpg(r.jpeg)!;
  final x = r.x.clamp(0, src.width - 1), y = r.y.clamp(0, src.height - 1);
  final w = r.w.clamp(1, src.width - x), h = r.h.clamp(1, src.height - y);
  return img.encodeJpg(img.copyCrop(src, x: x, y: y, width: w, height: h), quality: 92);
}

class _CropDialog extends StatefulWidget {
  const _CropDialog({required this.jpeg, required this.imageSize});
  final Uint8List jpeg;
  final Size imageSize;

  @override
  State<_CropDialog> createState() => _CropDialogState();
}

enum _Drag { none, move, topLeft, topRight, bottomLeft, bottomRight }

class _CropDialogState extends State<_CropDialog> {
  static const _handle = 28.0; // grab distance around a corner
  static const _minSide = 48.0;

  Size _shown = Size.zero; // size of the picture as displayed
  Rect _rect = Rect.zero; // crop frame in displayed pixels
  _Drag _drag = _Drag.none;
  Offset _grab = Offset.zero;

  void _layout(Size shown) {
    if (shown == _shown) return;
    if (_shown == Size.zero) {
      // Start with the largest frame that fits, centred.
      var w = shown.width, h = w / coverAspect;
      if (h > shown.height) {
        h = shown.height;
        w = h * coverAspect;
      }
      _rect = Rect.fromCenter(center: shown.center(Offset.zero), width: w, height: h);
    } else {
      final k = shown.width / _shown.width;
      _rect = Rect.fromLTWH(_rect.left * k, _rect.top * k, _rect.width * k, _rect.height * k);
    }
    _shown = shown;
  }

  _Drag _hit(Offset p) {
    bool near(Offset c) => (p - c).distance <= _handle;
    if (near(_rect.topLeft)) return _Drag.topLeft;
    if (near(_rect.topRight)) return _Drag.topRight;
    if (near(_rect.bottomLeft)) return _Drag.bottomLeft;
    if (near(_rect.bottomRight)) return _Drag.bottomRight;
    if (_rect.contains(p)) return _Drag.move;
    return _Drag.none;
  }

  // Decided where the pointer went down, not where the drag was recognised
  // (which is already a few pixels away and could miss a corner).
  void _start(DragDownDetails d) {
    _drag = _hit(d.localPosition);
    _grab = d.localPosition - _rect.topLeft;
  }

  void _update(DragUpdateDetails d) {
    final p = d.localPosition;
    if (_drag == _Drag.none) return;
    setState(() {
      if (_drag == _Drag.move) {
        final left = (p.dx - _grab.dx).clamp(0.0, _shown.width - _rect.width);
        final top = (p.dy - _grab.dy).clamp(0.0, _shown.height - _rect.height);
        _rect = Rect.fromLTWH(left, top, _rect.width, _rect.height);
        return;
      }
      // Resize from a corner; the opposite corner stays where it is.
      final right = _drag == _Drag.topRight || _drag == _Drag.bottomRight;
      final bottom = _drag == _Drag.bottomLeft || _drag == _Drag.bottomRight;
      final anchor = Offset(right ? _rect.left : _rect.right, bottom ? _rect.top : _rect.bottom);
      final maxW = right ? _shown.width - anchor.dx : anchor.dx;
      final maxH = bottom ? _shown.height - anchor.dy : anchor.dy;
      var w = math.max((p.dx - anchor.dx).abs(), (p.dy - anchor.dy).abs() * coverAspect);
      final limit = math.min(maxW, maxH * coverAspect);
      w = w.clamp(math.min(_minSide, limit), limit).toDouble();
      final h = w / coverAspect;
      _rect = Rect.fromLTWH(right ? anchor.dx : anchor.dx - w, bottom ? anchor.dy : anchor.dy - h, w, h);
    });
  }

  /// Mouse wheel / trackpad scroll: grow or shrink around the centre.
  void _scale(double factor) {
    setState(() {
      final c = _rect.center;
      final maxW = 2 * math.min(math.min(c.dx, _shown.width - c.dx), math.min(c.dy, _shown.height - c.dy) * coverAspect);
      final w = (_rect.width * factor).clamp(math.min(_minSide, maxW), maxW).toDouble();
      _rect = Rect.fromCenter(center: c, width: w, height: w / coverAspect);
    });
  }

  Rect get _imageRect {
    final k = widget.imageSize.width / _shown.width;
    return Rect.fromLTWH(_rect.left * k, _rect.top * k, _rect.width * k, _rect.height * k);
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final maxW = math.min(960.0, screen.width - 120);
    final maxH = math.min(600.0, screen.height - 260);
    final k = math.min(maxW / widget.imageSize.width, maxH / widget.imageSize.height);
    final shown = Size(widget.imageSize.width * k, widget.imageSize.height * k);
    _layout(shown);
    return AlertDialog(
      title: Text(S.cropTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: shown.width,
            height: shown.height,
            child: Listener(
              onPointerSignal: (e) {
                if (e is PointerScrollEvent) _scale(e.scrollDelta.dy > 0 ? 0.95 : 1.05);
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanDown: _start,
                onPanUpdate: _update,
                onPanEnd: (_) => _drag = _Drag.none,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.memory(widget.jpeg, fit: BoxFit.fill, gaplessPlayback: true),
                    CustomPaint(key: const ValueKey('crop-frame'), painter: CropPainter(_rect)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(S.cropHint, style: const TextStyle(color: Colors.white60, fontSize: 12)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(S.cancel)),
        TextButton(onPressed: () => Navigator.pop(context, _Choice(null)), child: Text(S.useWholeFrame)),
        FilledButton(onPressed: () => Navigator.pop(context, _Choice(_imageRect)), child: Text(S.useCrop)),
      ],
    );
  }
}

/// Draws the crop frame; public so tests can read where the frame is.
class CropPainter extends CustomPainter {
  CropPainter(this.rect);
  final Rect rect;

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path.combine(
        PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addRect(rect));
    canvas.drawPath(outside, Paint()..color = const Color(0xA6000000));
    canvas.drawRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white);
    final thirds = Paint()
      ..color = const Color(0x55FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = rect.left + rect.width * i / 3, y = rect.top + rect.height * i / 3;
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), thirds);
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), thirds);
    }
    final knob = Paint()..color = Colors.white;
    for (final c in [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight]) {
      canvas.drawCircle(c, 7, knob);
    }
  }

  @override
  bool shouldRepaint(CropPainter old) => old.rect != rect;
}
