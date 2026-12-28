#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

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
  Win32Window::Point origin(10, 10);
  // v2.0.0: mobile-sized initial window (420×840), resizable.
  Win32Window::Size size(420, 840);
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
