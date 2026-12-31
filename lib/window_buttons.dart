import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Height of the app's top row where it is not the Mac's 52-point one. The
/// Windows runner uses the same numbers (kTopRowHeight and kButtonsWidth in
/// windows/runner/flutter_window.cpp) to decide where the window is dragged.
const double topRowHeight = 36;
const double _buttonWidth = 46;
const double windowButtonsWidth = _buttonWidth * 3;

const _channel = MethodChannel('coverix/window_buttons');

/// Starts moving the window with the mouse, as if its title bar had been
/// grabbed. Only Windows needs it; elsewhere it does nothing.
void startWindowDrag() {
  if (!Platform.isWindows) return;
  unawaited(_channel.invokeMethod<void>('startDrag').catchError((Object _) {}));
}

/// An area the window can be dragged by. A click still reaches [child]; only
/// a press that turns into a drag moves the window. Put it around or behind
/// content, never around a slider or another control that is dragged itself.
class WindowDragArea extends StatelessWidget {
  const WindowDragArea({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => startWindowDrag(),
      child: child,
    );
  }
}

/// Minimize, maximize/restore and close for Windows, where the window has no
/// title bar of its own.
class WindowButtons extends StatefulWidget {
  const WindowButtons({super.key});

  @override
  State<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<WindowButtons> {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'maximized' && mounted) setState(() => _maximized = call.arguments == true);
    });
    _channel.invokeMethod<bool>('isMaximized').then((m) {
      if (mounted) setState(() => _maximized = m ?? false);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  void _send(String method) => unawaited(_channel.invokeMethod<void>(method).catchError((Object _) {}));

  @override
  Widget build(BuildContext context) {
    // Always minimize, maximize, close from left to right, as Windows does
    // for a window that is not mirrored.
    return Row(
      textDirection: TextDirection.ltr,
      mainAxisSize: MainAxisSize.min,
      children: [
        _WindowButton(glyph: '\uE921', label: 'Minimize', onTap: () => _send('minimize')),
        _WindowButton(
          glyph: _maximized ? '\uE923' : '\uE922',
          label: _maximized ? 'Restore' : 'Maximize',
          onTap: () => _send('toggleMaximize'),
        ),
        _WindowButton(glyph: '\uE8BB', label: 'Close', danger: true, onTap: () => _send('close')),
      ],
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({required this.glyph, required this.label, required this.onTap, this.danger = false});
  final String glyph;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final hoverColor = widget.danger ? const Color(0xFFC42B1C) : const Color(0x1FFFFFFF);
    return Semantics(
      button: true,
      label: widget.label,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: _buttonWidth,
            height: topRowHeight,
            color: _hover ? hoverColor : Colors.transparent,
            alignment: Alignment.center,
            child: ExcludeSemantics(
              // Windows' own caption symbols; the font ships with 10 and 11.
              child: Text(
                widget.glyph,
                style: TextStyle(
                  fontFamily: 'Segoe MDL2 Assets',
                  fontSize: 10,
                  color: _hover ? Colors.white : const Color(0xA3FFFFFF),
                  decoration: TextDecoration.none,
                  fontWeight: FontWeight.normal,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
