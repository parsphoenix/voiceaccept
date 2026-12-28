#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  StartupLogAppend("FlutterWindow::OnCreate: enter");
  if (!Win32Window::OnCreate()) {
    StartupLogAppend("FlutterWindow::OnCreate: Win32Window::OnCreate failed");
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    StartupLogAppend("FlutterWindow::OnCreate: FlutterViewController engine/view is null");
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // v2.0.0: native desktop bridge on channel
  // com.parsgrand.voiceaccept/desktop (pill, hotkey, injection, shortcuts).
  // v2.0.3: SHOW THE WINDOW IMMEDIATELY after the Flutter view exists.
  // The v2.0.2 user log on Windows 10 (Fujitsu A1530) shows Flutter rendering
  // its first frame while the native SetNextFrameCallback callback never ran,
  // so the window stayed hidden forever. Showing here (plus main.cpp right
  // after Create, plus the Dart post-frame `showWindow` channel call) no
  // longer depends on that callback at all.
  this->Show();
  ::UpdateWindow(GetHandle());
  StartupLogAppend("FlutterWindow::OnCreate: Show() + UpdateWindow() called immediately");

  desktop_native_ = std::make_unique<DesktopNative>(GetHandle(),
                                                    flutter_controller_->engine()->messenger());

  // Backup path: when the engine does deliver the first-frame callback, make
  // sure the window is visible, repainted and on top.
  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    StartupLogAppend("FlutterWindow: first frame rendered -> Show()");
    if (!::IsWindowVisible(GetHandle())) {
      this->Show();
    }
    ::UpdateWindow(GetHandle());
    ::BringWindowToTop(GetHandle());
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  StartupLogAppend("FlutterWindow::OnDestroy: enter");
  desktop_native_.reset();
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

  if (desktop_native_ &&
      desktop_native_->HandleWindowMessage(hwnd, message, wparam, lparam)) {
    return 0;
  }

  switch (message) {
    case WM_CLOSE:
      StartupLogAppend("FlutterWindow: WM_CLOSE");
      break;
    case WM_DESTROY:
      StartupLogAppend("FlutterWindow: WM_DESTROY");
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
