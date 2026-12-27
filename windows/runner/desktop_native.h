#ifndef RUNNER_DESKTOP_NATIVE_H_
#define RUNNER_DESKTOP_NATIVE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <memory>
#include <string>

// v2.0.0 native Windows desktop integration for the runner:
//
//  * MethodChannel `com.parsgrand.voiceaccept/desktop`
//  * Floating dictation pill — frameless, always-on-top, tool window with
//    WS_EX_NOACTIVATE so it never steals focus from the user's target app.
//  * Global hotkey through the standard Win32 `RegisterHotKey` API.
//  * Text injection with the standard Win32 `SendInput` API (Unicode
//    KEYEVENTF_UNICODE typing), with clipboard + Ctrl+V fallback.
//  * Desktop / Start Menu shortcuts through the COM `IShellLinkW` +
//    `IPersistFile` interfaces (no PowerShell, no shell scripts).
//
// All APIs used here are ordinary, documented user-mode Win32 / COM APIs;
// nothing spawns hidden processes or shells.
class DesktopNative {
 public:
  DesktopNative(HWND main_window, flutter::BinaryMessenger* messenger);
  ~DesktopNative();

  DesktopNative(const DesktopNative&) = delete;
  DesktopNative& operator=(const DesktopNative&) = delete;

  // Handles WM_HOTKEY (and related) for the main window. Returns true when the
  // message was consumed.
  bool HandleWindowMessage(HWND window,
                           UINT message,
                           WPARAM wparam,
                           LPARAM lparam);

 private:
  struct PillState;

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  bool ShowPill(double level, const std::string& state);
  void UpdatePill(double level, const std::string& state);
  void HidePill();
  bool RegisterHotkey(const std::string& hotkey);
  void UnregisterHotkey();
  flutter::EncodableMap InjectText(const std::string& text,
                                   const std::string& mode);
  flutter::EncodableMap CreateShortcuts(const std::string& executable_path,
                                        const std::string& icon_path,
                                        bool include_desktop,
                                        bool include_start_menu);
  flutter::EncodableMap RemoveShortcuts(bool include_desktop,
                                        bool include_start_menu);
  void NotifyDart(const char* method);

  static LRESULT CALLBACK PillWndProc(HWND window,
                                      UINT message,
                                      WPARAM wparam,
                                      LPARAM lparam);

  HWND main_window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<PillState> pill_;
  int hotkey_id_ = 0;
  bool hotkey_registered_ = false;
};

#endif  // RUNNER_DESKTOP_NATIVE_H_
