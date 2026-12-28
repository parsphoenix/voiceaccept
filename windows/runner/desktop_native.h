#ifndef RUNNER_DESKTOP_NATIVE_H_
#define RUNNER_DESKTOP_NATIVE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <atomic>
#include <memory>
#include <string>

// Native Windows desktop integration for the runner:
//
//  * MethodChannel `com.parsgrand.voiceaccept/desktop`
//  * Floating dictation capsule — frameless, always-on-top, tool window with
//    WS_EX_NOACTIVATE so it never steals focus from the user's target app and
//    a real-RMS waveform fed by `pillUpdate`.
//  * Global hotkey through the standard Win32 `RegisterHotKey` API (Toggle or
//    Push-to-Talk release detection via `GetAsyncKeyState` — no keyboard hook).
//  * Text injection with the standard Win32 `SendInput` API (Unicode
//    KEYEVENTF_UNICODE typing), with clipboard + Ctrl+V fallback.
//  * Desktop / Start Menu shortcuts through the COM `IShellLinkW` +
//    `IPersistFile` interfaces (no PowerShell, no shell scripts).
//  * v2.1.0: native microphone capture through Win32 `waveIn*` (no ffmpeg),
//    streamed as 16 kHz mono s16le over the EventChannel
//    `com.parsgrand.voiceaccept/mic_events`.
//  * v2.1.0: audio file decoding through Windows Media Foundation
//    (`MFCreateSourceReaderFromURL`) into 16 kHz mono Float32 PCM.
//  * v2.1.0: native file picker (`GetOpenFileNameW`), system tray icon with a
//    right-click menu (`Shell_NotifyIconW`), and Windows startup registration
//    (`HKCU\Software\Microsoft\Windows\CurrentVersion\Run`).
//
// All APIs used here are ordinary, documented user-mode Win32 / COM APIs;
// nothing spawns hidden processes or shells.
class DesktopNative {
 public:
  DesktopNative(HWND main_window, flutter::BinaryMessenger* messenger);
  ~DesktopNative();

  DesktopNative(const DesktopNative&) = delete;
  DesktopNative& operator=(const DesktopNative&) = delete;

  // Handles WM_HOTKEY, tray, mic/decode completion messages for the main
  // window. Returns true when the message was consumed.
  bool HandleWindowMessage(HWND window,
                           UINT message,
                           WPARAM wparam,
                           LPARAM lparam);

 private:
  struct PillState;
  struct MicState;
  struct TrayState;
  struct DecodePost;

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Floating capsule
  bool ShowPill(double level, const std::string& state);
  void UpdatePill(double level, const std::string& state);
  void HidePill();

  // Hotkey + Push-to-Talk
  bool RegisterHotkey(const std::string& hotkey, const std::string& mode);
  void UnregisterHotkey();
  void CheckPushToTalkRelease();

  // Text injection / shortcuts
  flutter::EncodableMap InjectText(const std::string& text,
                                   const std::string& mode);
  flutter::EncodableMap CreateShortcuts(const std::string& executable_path,
                                        const std::string& icon_path,
                                        bool include_desktop,
                                        bool include_start_menu);
  flutter::EncodableMap RemoveShortcuts(bool include_desktop,
                                        bool include_start_menu);

  // v2.1.0 native features
  flutter::EncodableValue PickFile(const std::string& kind);
  flutter::EncodableList ListMicDevices();
  bool StartMic(const std::string& device, int sample_rate);
  void StopMic();
  void FlushMicPending();
  void OnMicData(MicState* state, void* header_ptr);

  bool SetStartup(bool enabled);
  std::string GetStartup();

  void InitTray();
  void DestroyTray();
  void UpdateTrayIcon();
  void ShowTrayMenu();
  bool HandleTrayCommand(int command_id);
  void ShowMainWindow();
  void SetTrayState(const std::string& state);
  void SetTrayLanguage(const std::string& language);
  void SetLastText(const std::string& text);

  void LaunchDecode(const std::string& path,
                    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void NotifyDart(const char* method);
  void NotifyDartArgs(const char* method, const flutter::EncodableValue& args);

  static LRESULT CALLBACK PillWndProc(HWND window,
                                      UINT message,
                                      WPARAM wparam,
                                      LPARAM lparam);
  static void CALLBACK WaveInProc(HWAVEIN wavein,
                                  UINT message,
                                  DWORD_PTR instance,
                                  DWORD_PTR param1,
                                  DWORD_PTR param2);
  static unsigned __stdcall DecodeThreadProc(void* param);

  HWND main_window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> mic_channel_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> mic_sink_;
  std::unique_ptr<PillState> pill_;
  std::unique_ptr<MicState> mic_;
  std::unique_ptr<TrayState> tray_;
  std::shared_ptr<std::atomic<bool>> alive_;
  int hotkey_id_ = 0;
  bool hotkey_registered_ = false;
  UINT hotkey_vk_ = 0;
  UINT hotkey_mods_ = 0;
  bool hotkey_push_to_talk_ = false;
  bool ptt_poll_active_ = false;
  std::wstring last_text_;
  std::wstring tray_language_ = L"auto";
  std::wstring tray_state_ = L"idle";
  UINT taskbar_created_message_ = 0;
};

#endif  // RUNNER_DESKTOP_NATIVE_H_
