import 'dart:typed_data';

import 'package:cover_frame/crop_dialog.dart';
import 'package:cover_frame/strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets('crop frame keeps its ratio, resizes from a corner, moves, and crops', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final source = img.Image(width: 1280, height: 720);
    img.fill(source, color: img.ColorRgb8(200, 30, 30));
    final jpeg = Uint8List.fromList(img.encodeJpg(source));

    Uint8List? result;
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showCropDialog(context, jpeg);
            done = true;
          },
          child: const Text('go'),
        ),
      ),
    ));
    await tester.runAsync(() async {
      await tester.tap(find.text('go'));
      for (var i = 0; i < 50 && find.text(S.cropTitle).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();

    final frame = find.byKey(const ValueKey('crop-frame'));
    Rect rect() => (tester.widget<CustomPaint>(frame).painter! as CropPainter).rect;
    final origin = tester.getTopLeft(frame);
    final shown = tester.getSize(frame);

    // Starts as the largest centred square.
    final first = rect();
    expect(first.width, closeTo(first.height * coverAspect, 0.01));
    expect(first.height, closeTo(shown.height, 0.01));
    expect(first.center.dx, closeTo(shown.width / 2, 0.01));

    // Drag the bottom-right corner inwards: smaller, same ratio, top-left fixed.
    await tester.dragFrom(origin + first.bottomRight - const Offset(2, 2), const Offset(-120, -120));
    await tester.pump();
    final small = rect();
    expect(small.width, lessThan(first.width - 80));
    expect(small.width, closeTo(small.height * coverAspect, 0.01));
    expect(small.topLeft, first.topLeft);

    // Drag inside: moves without changing size, stays inside the picture.
    await tester.dragFrom(origin + small.center, const Offset(-2000, 60));
    await tester.pump();
    final moved = rect();
    expect(moved.size, small.size);
    expect(moved.left, 0);
    expect(moved.top, greaterThan(small.top));

    await tester.runAsync(() async {
      await tester.tap(find.text(S.useCrop));
      for (var i = 0; i < 200 && !done; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    final out = img.decodeJpg(result!)!;
    final k = 1280 / shown.width;
    expect(out.width, closeTo(moved.width * k, 2));
    expect(out.height, closeTo(moved.height * k, 2));
    expect(out.width, closeTo(out.height * coverAspect, 2));
  });
}
