#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <flutter_windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

namespace {

// v2.1.0: standard compact window size that always fits inside the monitor's
// work area (e.g. 1366x768 or smaller laptop screens) — no part of the window
// can end up off-screen or under the taskbar. Win32Window::Create scales the
// logical size by the monitor DPI, so the physical work area is converted to
// logical units first (PerMonitorV2).
Win32Window::Size ResolveInitialWindowSize(const RECT& work, double scale) {
  const int work_w = static_cast<int>(static_cast<double>(work.right - work.left) /
                                      (scale > 0.0 ? scale : 1.0));
  const int work_h = static_cast<int>(static_cast<double>(work.bottom - work.top) /
                                      (scale > 0.0 ? scale : 1.0));
  int width = std::min(430, std::max(340, work_w - 48));
  int height = std::min(760, std::max(520, work_h - 56));
  if (work_w > 0 && width > work_w) width = work_w;
  if (work_h > 0 && height > work_h) height = work_h;
  return Win32Window::Size(static_cast<unsigned int>(width), static_cast<unsigned int>(height));
}

Win32Window::Point ResolveInitialWindowOrigin(const RECT& work,
                                             const Win32Window::Size& size,
                                             double scale) {
  const double s = scale > 0.0 ? scale : 1.0;
  const int work_left = static_cast<int>(static_cast<double>(work.left) / s);
  const int work_w = static_cast<int>(static_cast<double>(work.right - work.left) / s);
  const int work_top = static_cast<int>(static_cast<double>(work.top) / s);
  const int size_w = static_cast<int>(size.width);
  const int x = work_left + std::max(0, (work_w - size_w) / 2);
  const int y = work_top + 16;
  return Win32Window::Point(static_cast<unsigned int>(x), static_cast<unsigned int>(y));
}

// v2.1.1: the CreateWindow size above is the *client* logical size guessed from
// the DPI scale; the real outer window is taller by the title bar and borders
// (~39-45 px) and Windows adds a DPI shadow margin. Measure the actual outer
// rectangle with GetWindowRect, read the monitor work area below/above/beside
// the taskbar with GetMonitorInfoW(rcWork), clamp the OUTER rectangle inside
// it with an 8 px safe margin, and center the window inside the work area.
// All math is in real physical pixels.
void ClampWindowToWorkArea(HWND hwnd, int margin) {
  if (hwnd == nullptr) return;
  RECT wr{};
  if (!::GetWindowRect(hwnd, &wr)) {
    StartupLogAppend("wWinMain: GetWindowRect failed");
    return;
  }
  HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (!::GetMonitorInfoW(monitor, &mi)) {
    StartupLogAppend("wWinMain: GetMonitorInfoW failed");
    return;
  }
  const RECT work = mi.rcWork;
  const int avail_w = (work.right - work.left) - margin * 2;
  const int avail_h = (work.bottom - work.top) - margin * 2;
  if (avail_w <= 0 || avail_h <= 0) return;
  int width = wr.right - wr.left;
  int height = wr.bottom - wr.top;
  const int measured_w = width;
  const int measured_h = height;
  if (width > avail_w) width = avail_w;
  if (height > avail_h) height = avail_h;
  if (width < 1) width = 1;
  if (height < 1) height = 1;
  const int x = work.left + margin + (avail_w - width) / 2;
  const int y = work.top + margin + (avail_h - height) / 2;
  ::SetWindowPos(hwnd, nullptr, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE);
  RECT after{};
  ::GetWindowRect(hwnd, &after);
  const std::string log = "wWinMain: clamp outer=" + std::to_string(measured_w) + "x" +
                          std::to_string(measured_h) + " @(" + std::to_string(wr.left) + "," +
                          std::to_string(wr.top) + ") work=(" + std::to_string(work.left) + "," +
                          std::to_string(work.top) + ")-" + std::to_string(work.right) + "x" +
                          std::to_string(work.bottom) + " -> outer=" +
                          std::to_string(after.right - after.left) + "x" +
                          std::to_string(after.bottom - after.top) + " @(" +
                          std::to_string(after.left) + "," + std::to_string(after.top) + ")";
  StartupLogAppend(log.c_str());
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // v2.0.2: first line of the startup log (best-effort, never throws).
  StartupLogAppend("wWinMain: enter");
  // v2.0.3: log native crash codes (e.g. 0xC000001D illegal instruction) to
  // the same startup.log file.
  InstallCrashHandler();
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  StartupLogAppend("wWinMain: CoInitializeEx done");

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // v2.1.0: compact default size clamped to the current monitor's work area
  // (SPI_GETWORKAREA) so small screens (1366x768, 1280x720) never clip the
  // window. Falls back to 430x760 if the work area cannot be queried.
  RECT work{};
  int work_w = 0;
  int work_h = 0;
  if (::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0) != FALSE) {
    work_w = work.right - work.left;
    work_h = work.bottom - work.top;
  } else {
    work.left = 0;
    work.top = 0;
    work.right = 1366;
    work.bottom = 768;
    work_w = 1366;
    work_h = 768;
  }
  const double dpi_scale = [&work]() {
    const UINT dpi = FlutterDesktopGetDpiForMonitor(::MonitorFromRect(&work, MONITOR_DEFAULTTONEAREST));
    return dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
  }();
  const Win32Window::Size size = ResolveInitialWindowSize(work, dpi_scale);
  const Win32Window::Point origin = ResolveInitialWindowOrigin(work, size, dpi_scale);
  const std::string size_log = "wWinMain: window size " + std::to_string(size.width) + "x" +
                               std::to_string(size.height) + " (work area " +
                               std::to_string(work_w) + "x" + std::to_string(work_h) + ")";
  StartupLogAppend(size_log.c_str());
  StartupLogAppend("wWinMain: before window.Create");
  const bool window_created = window.Create(L"VoiceAccept", origin, size);
  if (!window_created) {
    StartupLogAppend("wWinMain: window.Create FAILED -> EXIT_FAILURE");
    return EXIT_FAILURE;
  }
  StartupLogAppend("wWinMain: window.Create succeeded");
  window.SetQuitOnClose(true);

  // v2.0.3: belt-and-braces immediate show — never wait for a Flutter frame.
  // On the user's Windows 10 laptop the first-frame callback never arrived and
  // the window stayed hidden; this shows, paints, focuses and raises it now.
  window.Show();
  // v2.1.1: clamp the REAL outer window (title bar + borders included) inside
  // the monitor work area — the Windows taskbar in any edge (bottom/top/left/
  // right) is excluded by rcWork, so the bottom edge can never hide under it.
  ClampWindowToWorkArea(window.GetHandle(), 8);
  ::UpdateWindow(window.GetHandle());
  ::SetForegroundWindow(window.GetHandle());
  ::BringWindowToTop(window.GetHandle());
  StartupLogAppend("wWinMain: window shown immediately (Show + UpdateWindow + SetForegroundWindow + BringWindowToTop)");

  ::MSG msg;
  BOOL get_message_result = 0;
  while ((get_message_result = ::GetMessage(&msg, nullptr, 0, 0)) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (get_message_result == -1) {
    StartupLogAppend("wWinMain: message loop ended (GetMessage error -1)");
  } else {
    StartupLogAppend("wWinMain: message loop ended (WM_QUIT)");
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
