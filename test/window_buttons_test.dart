import 'package:cover_frame/window_buttons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('window buttons ask the runner to act and follow its state', (tester) async {
    const channel = MethodChannel('coverix/window_buttons');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'isMaximized' ? false : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    // Right to left, as in Arabic: the order must not change.
    await tester.pumpWidget(const MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Stack(children: [Positioned(top: 0, right: 0, child: WindowButtons())]),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(WindowButtons)), const Size(windowButtonsWidth, topRowHeight));

    await tester.tap(find.text('\uE921'));
    await tester.tap(find.text('\uE922'));
    await tester.tap(find.text('\uE8BB'));
    expect(calls, ['isMaximized', 'minimize', 'toggleMaximize', 'close']);
    expect(tester.getCenter(find.text('\uE921')).dx, lessThan(tester.getCenter(find.text('\uE8BB')).dx));

    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('maximized', true)),
      (_) {},
    );
    await tester.pump();
    expect(find.text('\uE923'), findsOneWidget);
  });
}
