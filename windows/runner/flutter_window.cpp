#include "flutter_window.h"

#include <commctrl.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

// The app's top row, in logical pixels; the same numbers as topRowHeight and
// windowButtonsWidth in lib/window_buttons.dart.
constexpr int kTopRowHeight = 36;
constexpr int kButtonsWidth = 138;
// The strip along the top edge that resizes the window.
constexpr int kResizeStrip = 5;

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  SetWindowSubclass(flutter_controller_->view()->GetNativeWindow(), ViewProc, 1,
                    reinterpret_cast<DWORD_PTR>(this));
  SetUpWindowButtons();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  buttons_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_NCHITTEST: {
      const LRESULT hit = DefWindowProc(hwnd, message, wparam, lparam);
      if (hit != HTCLIENT) {
        return hit;
      }
      return HitTestTopRow({GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)});
    }
    case WM_SIZE:
      if (wparam != SIZE_MINIMIZED && maximized_ != (wparam == SIZE_MAXIMIZED)) {
        maximized_ = wparam == SIZE_MAXIMIZED;
        if (buttons_channel_) {
          buttons_channel_->InvokeMethod(
              "maximized",
              std::make_unique<flutter::EncodableValue>(maximized_));
        }
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::SetUpWindowButtons() {
  buttons_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "coverix/window_buttons",
          &flutter::StandardMethodCodec::GetInstance());
  buttons_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        // Posted, not sent: the reply goes out before the window reacts.
        const std::string& method = call.method_name();
        if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(GetHandle()) != 0));
        } else if (method == "minimize") {
          PostMessage(GetHandle(), WM_SYSCOMMAND, SC_MINIMIZE, 0);
          result->Success();
        } else if (method == "toggleMaximize") {
          PostMessage(GetHandle(), WM_SYSCOMMAND,
                      IsZoomed(GetHandle()) ? SC_RESTORE : SC_MAXIMIZE, 0);
          result->Success();
        } else if (method == "startDrag") {
          // A drag that began on an empty part of the app: hand the mouse
          // over to Windows, which moves the window as from a title bar.
          ReleaseCapture();
          PostMessage(GetHandle(), WM_SYSCOMMAND, SC_MOVE | HTCAPTION, 0);
          result->Success();
        } else if (method == "close") {
          PostMessage(GetHandle(), WM_CLOSE, 0, 0);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

LRESULT FlutterWindow::HitTestTopRow(POINT point) {
  const HWND window = GetHandle();
  if (!window || !ScreenToClient(window, &point)) {
    return HTCLIENT;
  }
  const double scale = FlutterDesktopGetDpiForHWND(window) / 96.0;
  if (point.y < kResizeStrip * scale && !IsZoomed(window)) {
    return HTTOP;
  }
  const RECT client = GetClientArea();
  if (point.y < kTopRowHeight * scale &&
      point.x < client.right - kButtonsWidth * scale) {
    return HTCAPTION;
  }
  return HTCLIENT;
}

// static
LRESULT CALLBACK FlutterWindow::ViewProc(HWND view, UINT message,
                                         WPARAM wparam, LPARAM lparam,
                                         UINT_PTR id, DWORD_PTR window) {
  if (message == WM_NCHITTEST) {
    auto* self = reinterpret_cast<FlutterWindow*>(window);
    if (self->HitTestTopRow({GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)}) !=
        HTCLIENT) {
      return HTTRANSPARENT;
    }
  } else if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(view, ViewProc, id);
  }
  return DefSubclassProc(view, message, wparam, lparam);
}
