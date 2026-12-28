#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // v2.0.2: first line of the startup log (best-effort, never throws).
  StartupLogAppend("wWinMain: enter");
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

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  StartupLogAppend("wWinMain: message loop ended");
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
