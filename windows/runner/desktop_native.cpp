#include "desktop_native.h"

#include "utils.h"

#include <flutter/encodable_value.h>
#include <flutter/method_call.h>
#include <flutter/standard_method_codec.h>
#include <knownfolders.h>
#include <shellapi.h>
#include <shlobj.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cwchar>
#include <cstring>
#include <string>
#include <vector>

#ifndef MOD_NOREPEAT
#define MOD_NOREPEAT 0x4000
#endif

namespace {

constexpr int kPillWidth = 236;
constexpr int kPillHeight = 54;
constexpr int kHotkeyId = 0x5641;  // 'VA' — app-wide WM_HOTKEY identifier
constexpr wchar_t kPillClass[] = L"VoiceAcceptPillWindow";

int ParsePillState(const std::string& state) {
  if (state == "listening") return 1;
  if (state == "transcribing") return 2;
  if (state == "paused") return 3;
  if (state == "done") return 4;
  return 0;
}

std::wstring HexHResult(HRESULT hr) {
  wchar_t buf[16] = {0};
  ::swprintf_s(buf, L"0x%08lX", static_cast<unsigned long>(hr));
  return std::wstring(buf);
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int len =
      ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), out.data(), len);
  return out;
}

flutter::EncodableValue Ev(const char* value) {
  return flutter::EncodableValue(std::string(value));
}

const flutter::EncodableMap* ArgsMap(const flutter::EncodableValue* args) {
  if (args == nullptr) return nullptr;
  return std::get_if<flutter::EncodableMap>(args);
}

std::string MapString(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(Ev(key));
  if (it == map.end()) return std::string();
  if (const auto* value = std::get_if<std::string>(&it->second)) return *value;
  return std::string();
}

double MapDouble(const flutter::EncodableMap& map, const char* key, double fallback) {
  auto it = map.find(Ev(key));
  if (it == map.end()) return fallback;
  if (const auto* d = std::get_if<double>(&it->second)) return *d;
  if (const auto* i64 = std::get_if<int64_t>(&it->second)) return static_cast<double>(*i64);
  if (const auto* i32 = std::get_if<int32_t>(&it->second)) return static_cast<double>(*i32);
  return fallback;
}

bool MapBool(const flutter::EncodableMap& map, const char* key, bool fallback) {
  auto it = map.find(Ev(key));
  if (it == map.end()) return fallback;
  if (const auto* b = std::get_if<bool>(&it->second)) return *b;
  return fallback;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  const int len = ::WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                                        nullptr, 0, nullptr, nullptr);
  if (len <= 0) return std::string();
  std::string out(static_cast<size_t>(len), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), out.data(), len,
                        nullptr, nullptr);
  return out;
}

// ---- Text injection (Win32 SendInput + clipboard) --------------------------

bool SendUnicodeText(const std::wstring& text) {
  if (text.empty()) return true;
  std::vector<INPUT> events;
  events.reserve(std::min<size_t>(text.size() * 2, 32));
  const size_t kMaxChunk = 48;
  size_t index = 0;
  while (index < text.size()) {
    events.clear();
    while (index < text.size() && events.size() < kMaxChunk) {
      const wchar_t ch = text[index++];
      if (ch == L'\r') continue;
      if (ch == L'\n') {
        INPUT down{};
        down.type = INPUT_KEYBOARD;
        down.ki.wVk = VK_RETURN;
        down.ki.wScan = 0;
        down.ki.dwFlags = 0;
        INPUT up = down;
        up.ki.dwFlags = KEYEVENTF_KEYUP;
        events.push_back(down);
        events.push_back(up);
        continue;
      }
      INPUT down{};
      down.type = INPUT_KEYBOARD;
      down.ki.wVk = 0;
      down.ki.wScan = ch;
      down.ki.dwFlags = KEYEVENTF_UNICODE;
      INPUT up = down;
      up.ki.dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP;
      events.push_back(down);
      events.push_back(up);
    }
    if (events.empty()) continue;
    const UINT sent = ::SendInput(static_cast<UINT>(events.size()), events.data(), sizeof(INPUT));
    if (sent != static_cast<UINT>(events.size())) return false;
  }
  return true;
}

bool SendCtrlV() {
  INPUT keys[4]{};
  for (int i = 0; i < 4; i++) keys[i].type = INPUT_KEYBOARD;
  keys[0].ki.wVk = VK_CONTROL;
  keys[0].ki.dwFlags = 0;
  keys[1].ki.wVk = 'V';
  keys[1].ki.dwFlags = 0;
  keys[2].ki.wVk = 'V';
  keys[2].ki.dwFlags = KEYEVENTF_KEYUP;
  keys[3].ki.wVk = VK_CONTROL;
  keys[3].ki.dwFlags = KEYEVENTF_KEYUP;
  const UINT sent = ::SendInput(4, keys, sizeof(INPUT));
  return sent == 4;
}

bool SetClipboardUnicode(HWND owner, const std::wstring& text) {
  if (!::OpenClipboard(owner)) return false;
  ::EmptyClipboard();
  const size_t bytes = (text.size() + 1) * sizeof(wchar_t);
  HGLOBAL handle = ::GlobalAlloc(GMEM_MOVEABLE, bytes);
  if (handle == nullptr) {
    ::CloseClipboard();
    return false;
  }
  void* locked = ::GlobalLock(handle);
  if (locked == nullptr) {
    ::GlobalFree(handle);
    ::CloseClipboard();
    return false;
  }
  std::memcpy(locked, text.c_str(), bytes);
  ::GlobalUnlock(handle);
  if (::SetClipboardData(CF_UNICODETEXT, handle) == nullptr) {
    ::GlobalFree(handle);
    ::CloseClipboard();
    return false;
  }
  ::CloseClipboard();
  return true;
}

// ---- Global hotkey parsing -------------------------------------------------

bool ParseHotkey(const std::string& hotkey, UINT* mods, UINT* vk) {
  if (mods == nullptr || vk == nullptr) return false;
  bool ctrl = false, shift = false, alt = false, meta = false;
  std::string key;
  size_t start = 0;
  while (start <= hotkey.size()) {
    const size_t plus = hotkey.find('+', start);
    std::string token = hotkey.substr(start, plus == std::string::npos ? std::string::npos : plus - start);
    while (!token.empty() && (token.front() == ' ' || token.front() == '\t')) token.erase(token.begin());
    while (!token.empty() && (token.back() == ' ' || token.back() == '\t')) token.pop_back();
    std::string lower;
    lower.reserve(token.size());
    for (char c : token) {
      lower.push_back(static_cast<char>(c >= 'A' && c <= 'Z' ? c - 'A' + 'a' : c));
    }
    if (lower == "ctrl" || lower == "control") {
      ctrl = true;
    } else if (lower == "shift") {
      shift = true;
    } else if (lower == "alt") {
      alt = true;
    } else if (lower == "win" || lower == "super" || lower == "meta" || lower == "cmd") {
      meta = true;
    } else if (!token.empty()) {
      if (!key.empty()) return false;
      key = token;
    }
    if (plus == std::string::npos) break;
    start = plus + 1;
  }
  if (key.empty() || (!ctrl && !shift && !alt && !meta)) return false;
  std::string lower_key;
  for (char c : key) lower_key.push_back(static_cast<char>(c >= 'A' && c <= 'Z' ? c - 'A' + 'a' : c));
  UINT resolved = 0;
  if (lower_key == "space" || lower_key == "spacebar") {
    resolved = VK_SPACE;
  } else if (lower_key == "enter" || lower_key == "return") {
    resolved = VK_RETURN;
  } else if (lower_key == "tab") {
    resolved = VK_TAB;
  } else if (lower_key.size() >= 2 && lower_key.size() <= 3 && lower_key[0] == 'f') {
    bool digits = true;
    for (size_t i = 1; i < lower_key.size(); i++) {
      if (lower_key[i] < '0' || lower_key[i] > '9') digits = false;
    }
    if (!digits) return false;
    int number = 0;
    for (size_t i = 1; i < lower_key.size(); i++) {
      number = number * 10 + (lower_key[i] - '0');
    }
    if (number < 1 || number > 12) return false;
    resolved = static_cast<UINT>(VK_F1 + (number - 1));
  } else if (key.size() == 1) {
    const char c = key[0];
    if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) {
      resolved = static_cast<UINT>(std::toupper(static_cast<unsigned char>(c)));
    } else {
      return false;
    }
  } else {
    return false;
  }
  UINT result_mods = 0;
  if (ctrl) result_mods |= MOD_CONTROL;
  if (shift) result_mods |= MOD_SHIFT;
  if (alt) result_mods |= MOD_ALT;
  if (meta) result_mods |= MOD_WIN;
  *mods = result_mods;
  *vk = resolved;
  return true;
}

// ---- COM shortcuts (IShellLinkW + IPersistFile) -----------------------------

std::wstring KnownFolderPath(REFKNOWNFOLDERID id) {
  PWSTR raw = nullptr;
  if (FAILED(::SHGetKnownFolderPath(id, 0, nullptr, &raw)) || raw == nullptr) return std::wstring();
  std::wstring path(raw);
  ::CoTaskMemFree(raw);
  return path;
}

bool CreateShortcutFile(const std::wstring& lnk_path,
                        const std::wstring& target,
                        const std::wstring& icon,
                        std::wstring* error) {
  IShellLinkW* link = nullptr;
  HRESULT hr = ::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                  __uuidof(IShellLinkW), reinterpret_cast<void**>(&link));
  if (FAILED(hr) || link == nullptr) {
    if (error != nullptr) *error = L"CoCreateInstance(IShellLinkW) failed " + HexHResult(hr);
    return false;
  }
  link->SetPath(target.c_str());
  if (!icon.empty()) link->SetIconLocation(icon.c_str(), 0);
  link->SetDescription(L"VoiceAccept Offline Voice Dictation");
  link->SetArguments(L"");
  link->SetShowCmd(SW_SHOWNORMAL);
  const size_t slash = target.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    const std::wstring dir = target.substr(0, slash);
    link->SetWorkingDirectory(dir.c_str());
  }
  IPersistFile* file = nullptr;
  hr = link->QueryInterface(__uuidof(IPersistFile), reinterpret_cast<void**>(&file));
  bool ok = false;
  std::wstring failure;
  if (SUCCEEDED(hr) && file != nullptr) {
    hr = file->Save(lnk_path.c_str(), TRUE);
    if (SUCCEEDED(hr)) {
      // Read the .lnk back and confirm its target — a "success" that points
      // somewhere else is worse than a clear failure.
      IShellLinkW* verify = nullptr;
      HRESULT vhr = ::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                       __uuidof(IShellLinkW), reinterpret_cast<void**>(&verify));
      if (SUCCEEDED(vhr) && verify != nullptr) {
        IPersistFile* vf = nullptr;
        const HRESULT lhr = verify->QueryInterface(__uuidof(IPersistFile), reinterpret_cast<void**>(&vf));
        if (SUCCEEDED(lhr) && vf != nullptr) {
          if (SUCCEEDED(vf->Load(lnk_path.c_str(), STGM_READ))) {
            wchar_t resolved[MAX_PATH] = {0};
            if (SUCCEEDED(verify->GetPath(resolved, MAX_PATH, nullptr, 0))) {
              ok = (target == std::wstring(resolved));
              if (!ok) failure = L"shortcut points to " + std::wstring(resolved) + L" instead of " + target;
            } else {
              failure = L"IShellLinkW::GetPath failed after save";
            }
          } else {
            failure = L"IPersistFile::Load failed after save";
          }
          vf->Release();
        } else {
          failure = L"IPersistFile query (verify) failed " + HexHResult(lhr);
        }
        verify->Release();
      } else {
        failure = L"CoCreateInstance (verify) failed " + HexHResult(vhr);
      }
      if (!ok && failure.empty()) failure = L"shortcut verification failed";
    } else {
      failure = L"IPersistFile::Save failed " + HexHResult(hr);
    }
    file->Release();
  } else {
    failure = L"IPersistFile query failed " + HexHResult(hr);
  }
  link->Release();
  if (!ok && error != nullptr) *error = failure;
  return ok;
}

}  // namespace

struct DesktopNative::PillState {
  HWND hwnd = nullptr;
  DesktopNative* owner = nullptr;
  double level = 0.0;
  int state = 0;
  double phase = 0.0;
  bool dragging = false;
  bool moved = false;
  bool has_position = false;
  POINT press{0, 0};
  POINT offset{0, 0};
};

DesktopNative::DesktopNative(HWND main_window, flutter::BinaryMessenger* messenger)
    : main_window_(main_window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.parsgrand.voiceaccept/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HandleMethodCall(call, std::move(result));
      });
}

DesktopNative::~DesktopNative() {
  UnregisterHotkey();
  if (pill_ != nullptr && pill_->hwnd != nullptr) {
    ::KillTimer(pill_->hwnd, 1);
    ::DestroyWindow(pill_->hwnd);
    pill_->hwnd = nullptr;
  }
  pill_.reset();
}

void DesktopNative::NotifyDart(const char* method) {
  if (channel_) channel_->InvokeMethod(method, nullptr);
}

bool DesktopNative::HandleWindowMessage(HWND window,
                                        UINT message,
                                        WPARAM wparam,
                                        LPARAM lparam) {
  (void)window;
  (void)lparam;
  if (message == WM_HOTKEY && hotkey_registered_ &&
      static_cast<int>(wparam) == kHotkeyId) {
    NotifyDart("onGlobalHotkey");
    return true;
  }
  return false;
}

void DesktopNative::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const flutter::EncodableMap* args = ArgsMap(call.arguments());

  if (method == "showWindow") {
    // v2.0.3: called from Dart's first post-frame callback — a guaranteed
    // second path to show and focus the main window even if the engine's
    // native first-frame callback never fires.
    if (main_window_ != nullptr) {
      ::ShowWindow(main_window_, SW_SHOWNORMAL);
      ::UpdateWindow(main_window_);
      ::SetForegroundWindow(main_window_);
      ::BringWindowToTop(main_window_);
      const bool visible = ::IsWindowVisible(main_window_) != FALSE;
      StartupLogAppend(visible ? "DesktopNative: showWindow -> visible=true"
                               : "DesktopNative: showWindow -> visible=false");
      result->Success(flutter::EncodableValue(visible));
    } else {
      StartupLogAppend("DesktopNative: showWindow -> main window handle is null");
      result->Success(flutter::EncodableValue(false));
    }
    return;
  }
  if (method == "pillShow") {
    const double level = args != nullptr ? MapDouble(*args, "level", 0.0) : 0.0;
    const std::string state = args != nullptr ? MapString(*args, "state") : std::string();
    result->Success(flutter::EncodableValue(ShowPill(level, state)));
    return;
  }
  if (method == "pillUpdate") {
    if (args != nullptr) {
      UpdatePill(MapDouble(*args, "level", 0.0), MapString(*args, "state"));
    }
    result->Success();
    return;
  }
  if (method == "pillHide") {
    HidePill();
    result->Success();
    return;
  }
  if (method == "registerHotkey") {
    const std::string hotkey = args != nullptr ? MapString(*args, "hotkey") : std::string();
    result->Success(flutter::EncodableValue(RegisterHotkey(hotkey)));
    return;
  }
  if (method == "unregisterHotkey") {
    UnregisterHotkey();
    result->Success();
    return;
  }
  if (method == "injectText") {
    const std::string text = args != nullptr ? MapString(*args, "text") : std::string();
    const std::string mode = args != nullptr ? MapString(*args, "mode") : std::string("auto");
    result->Success(flutter::EncodableValue(InjectText(text, mode)));
    return;
  }
  if (method == "createShortcut") {
    const std::string exe = args != nullptr ? MapString(*args, "executablePath") : std::string();
    std::string icon = args != nullptr ? MapString(*args, "iconPath") : std::string();
    const bool include_desktop = args != nullptr ? MapBool(*args, "includeDesktop", true) : true;
    const bool include_start_menu = args != nullptr ? MapBool(*args, "includeStartMenu", true) : true;
    result->Success(flutter::EncodableValue(
        CreateShortcuts(exe, icon, include_desktop, include_start_menu)));
    return;
  }
  if (method == "removeShortcut") {
    const bool include_desktop = args != nullptr ? MapBool(*args, "includeDesktop", true) : true;
    const bool include_start_menu = args != nullptr ? MapBool(*args, "includeStartMenu", true) : true;
    result->Success(
        flutter::EncodableValue(RemoveShortcuts(include_desktop, include_start_menu)));
    return;
  }
  result->NotImplemented();
}

// ---- Floating pill window ---------------------------------------------------

LRESULT CALLBACK DesktopNative::PillWndProc(HWND window,
                                            UINT message,
                                            WPARAM wparam,
                                            LPARAM lparam) {
  if (message == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCT*>(lparam);
    auto* state = static_cast<PillState*>(create->lpCreateParams);
    ::SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(state));
    if (state != nullptr) state->hwnd = window;
    return ::DefWindowProcW(window, message, wparam, lparam);
  }
  auto* state = reinterpret_cast<PillState*>(::GetWindowLongPtrW(window, GWLP_USERDATA));
  if (state == nullptr) return ::DefWindowProcW(window, message, wparam, lparam);

  switch (message) {
    case WM_ERASEBKGND:
      return 1;
    case WM_TIMER:
      state->phase += 0.22;
      ::InvalidateRect(window, nullptr, FALSE);
      return 0;
    case WM_LBUTTONDOWN: {
      ::SetCapture(window);
      state->dragging = true;
      state->moved = false;
      ::GetCursorPos(&state->press);
      RECT wr{};
      ::GetWindowRect(window, &wr);
      state->offset.x = state->press.x - wr.left;
      state->offset.y = state->press.y - wr.top;
      return 0;
    }
    case WM_MOUSEMOVE: {
      if (!state->dragging) return 0;
      POINT cur{};
      ::GetCursorPos(&cur);
      if (std::abs(cur.x - state->press.x) + std::abs(cur.y - state->press.y) > 4) {
        state->moved = true;
      }
      if (state->moved) {
        state->has_position = true;
        ::SetWindowPos(window, HWND_TOPMOST, cur.x - state->offset.x, cur.y - state->offset.y,
                       0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
      }
      return 0;
    }
    case WM_LBUTTONUP: {
      if (!state->dragging) return 0;
      state->dragging = false;
      ::ReleaseCapture();
      if (!state->moved && state->owner != nullptr) state->owner->NotifyDart("onPillTap");
      return 0;
    }
    case WM_PAINT: {
      PAINTSTRUCT ps{};
      HDC dc = ::BeginPaint(window, &ps);
      RECT rc{};
      ::GetClientRect(window, &rc);
      const int w = rc.right - rc.left;
      const int h = rc.bottom - rc.top;
      if (w <= 0 || h <= 0 || dc == nullptr) {
        ::EndPaint(window, &ps);
        return 0;
      }
      HDC mem = ::CreateCompatibleDC(dc);
      HBITMAP bmp = mem != nullptr ? ::CreateCompatibleBitmap(dc, w, h) : nullptr;
      if (mem == nullptr || bmp == nullptr) {
        if (bmp != nullptr) ::DeleteObject(bmp);
        if (mem != nullptr) ::DeleteDC(mem);
        ::EndPaint(window, &ps);
        return 0;
      }
      HGDIOBJ old_bmp = ::SelectObject(mem, bmp);

      HBRUSH back = ::CreateSolidBrush(RGB(22, 24, 29));
      ::FillRect(mem, &rc, back);
      ::DeleteObject(back);

      // Pill body with subtle border.
      HPEN border = ::CreatePen(PS_SOLID, 1, RGB(61, 74, 97));
      HGDIOBJ old_pen = ::SelectObject(mem, border);
      HBRUSH body = ::CreateSolidBrush(RGB(22, 24, 29));
      HGDIOBJ old_brush = ::SelectObject(mem, body);
      ::RoundRect(mem, 1, 1, w - 1, h - 1, h - 2, h - 2);
      ::SelectObject(mem, old_brush);
      ::SelectObject(mem, old_pen);
      ::DeleteObject(body);
      ::DeleteObject(border);

      const bool active = state->state == 1;
      const bool paused = state->state == 3;
      const bool transcribing = state->state == 2;
      const bool done = state->state == 4;
      const double pulse = 0.5 + 0.5 * std::sin(state->phase);
      int dot_r = 4;
      COLORREF dot_color = RGB(153, 168, 189);
      if (active) {
        dot_r = static_cast<int>(4 + pulse * 2);
        dot_color = RGB(33, 212, 140);
      } else if (transcribing) {
        dot_r = static_cast<int>(4 + pulse * 1.5);
        dot_color = RGB(245, 158, 36);
      } else if (paused) {
        dot_color = RGB(245, 115, 102);
      } else if (done) {
        dot_r = 5;
        dot_color = RGB(33, 212, 140);
      }
      HBRUSH dot_brush = ::CreateSolidBrush(dot_color);
      if (dot_brush != nullptr) {
        HGDIOBJ prev_brush = ::SelectObject(mem, dot_brush);
        ::SelectObject(mem, ::GetStockObject(NULL_PEN));
        ::Ellipse(mem, 24 - dot_r, h / 2 - dot_r, 24 + dot_r, h / 2 + dot_r);
        ::SelectObject(mem, prev_brush);
        ::DeleteObject(dot_brush);
      }

      // Visible status word: REC / ... / II / OK.
      const wchar_t* label = L"";
      COLORREF label_color = RGB(153, 168, 189);
      if (active) {
        label = L"REC";
        label_color = RGB(33, 212, 140);
      } else if (transcribing) {
        label = L"...";
        label_color = RGB(245, 158, 36);
      } else if (paused) {
        label = L"II";
        label_color = RGB(245, 115, 102);
      } else if (done) {
        label = L"OK";
        label_color = RGB(33, 212, 140);
      }
      if (label[0] != L'\0') {
        HFONT font = ::CreateFontW(-12, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                                   OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                                   DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
        HGDIOBJ old_font = font != nullptr ? ::SelectObject(mem, font) : nullptr;
        ::SetBkMode(mem, TRANSPARENT);
        ::SetTextColor(mem, label_color);
        RECT text_rc{42, 0, 88, h};
        ::DrawTextW(mem, label, -1, &text_rc, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        if (old_font != nullptr) ::SelectObject(mem, old_font);
        if (font != nullptr) ::DeleteObject(font);
      }

      // Live RMS waveform bars (11 bars, teal -> blue).
      const int bars = 11;
      const int bar_w = 5;
      const int gap = 4;
      const int total_w = bars * bar_w + (bars - 1) * gap;
      const int start_x = 96 + (w - 96 - 8 - total_w) / 2;
      const int max_h = h - 20;
      double amp = state->level;
      if (paused || transcribing || done || state->state == 0) amp = 0.0;
      for (int i = 0; i < bars; i++) {
        const double wave =
            0.35 + 0.65 * (0.5 + 0.5 * std::sin(static_cast<double>(i) * 0.82 + state->phase * 1.8));
        int bar_h = static_cast<int>(4.0 + amp * (max_h - 4.0) * wave);
        if (bar_h > max_h) bar_h = max_h;
        if (bar_h < 3) bar_h = 3;
        const int x = start_x + i * (bar_w + gap);
        const int y = (h - bar_h) / 2;
        const double t = static_cast<double>(i) / static_cast<double>(bars - 1);
        const int red = static_cast<int>(33 + (59 - 33) * t);
        const int green = static_cast<int>(199 + (130 - 199) * t);
        const int blue = static_cast<int>(140 + (246 - 140) * t);
        HBRUSH bar_brush = ::CreateSolidBrush(RGB(red, green, blue));
        if (bar_brush != nullptr) {
          HGDIOBJ bar_prev = ::SelectObject(mem, bar_brush);
          ::RoundRect(mem, x, y, x + bar_w, y + bar_h, bar_w, bar_w);
          ::SelectObject(mem, bar_prev);
          ::DeleteObject(bar_brush);
        }
      }

      ::BitBlt(dc, 0, 0, w, h, mem, 0, 0, SRCCOPY);
      ::SelectObject(mem, old_bmp);
      ::DeleteObject(bmp);
      ::DeleteDC(mem);
      ::EndPaint(window, &ps);
      return 0;
    }
    default:
      return ::DefWindowProcW(window, message, wparam, lparam);
  }
}

bool DesktopNative::ShowPill(double level, const std::string& state) {
  if (pill_ == nullptr) {
    pill_ = std::make_unique<PillState>();
    pill_->owner = this;
  }
  if (pill_->hwnd == nullptr) {
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(WNDCLASSEXW);
    wc.lpfnWndProc = &DesktopNative::PillWndProc;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.hCursor = ::LoadCursorW(nullptr, IDC_HAND);
    wc.lpszClassName = kPillClass;
    ::RegisterClassExW(&wc);
    pill_->hwnd = ::CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
                                    kPillClass, L"VoiceAccept Pill", WS_POPUP, 0, 0, kPillWidth,
                                    kPillHeight, nullptr, nullptr, wc.hInstance, pill_.get());
    if (pill_->hwnd == nullptr) return false;
    ::SetLayeredWindowAttributes(pill_->hwnd, 0, 238, LWA_ALPHA);
  }
  pill_->level = std::max(0.0, std::min(1.0, level));
  pill_->state = ParsePillState(state);
  RECT work{};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  int x = work.left + ((work.right - work.left) - kPillWidth) / 2;
  int y = work.bottom - kPillHeight - 72;
  if (pill_->has_position) {
    // Keep the position the user dragged the pill to (v2.0.1), clamped to the
    // current work area so a removed monitor cannot hide it off-screen.
    RECT current{};
    if (::GetWindowRect(pill_->hwnd, &current) != 0) {
      x = current.left;
      y = current.top;
    }
    const int max_x = work.right - kPillWidth;
    const int max_y = work.bottom - kPillHeight;
    if (x < work.left) x = work.left;
    if (y < work.top) y = work.top;
    if (x > max_x) x = max_x;
    if (y > max_y) y = max_y;
  }
  ::ShowWindow(pill_->hwnd, SW_SHOWNOACTIVATE);
  ::SetWindowPos(pill_->hwnd, HWND_TOPMOST, x, y, kPillWidth, kPillHeight,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
  ::SetTimer(pill_->hwnd, 1, 33, nullptr);
  ::InvalidateRect(pill_->hwnd, nullptr, FALSE);
  return true;
}

void DesktopNative::UpdatePill(double level, const std::string& state) {
  if (pill_ == nullptr) return;
  pill_->level = std::max(0.0, std::min(1.0, level));
  pill_->state = ParsePillState(state);
  if (pill_->hwnd != nullptr) ::InvalidateRect(pill_->hwnd, nullptr, FALSE);
}

void DesktopNative::HidePill() {
  if (pill_ == nullptr || pill_->hwnd == nullptr) return;
  ::KillTimer(pill_->hwnd, 1);
  ::ShowWindow(pill_->hwnd, SW_HIDE);
}

bool DesktopNative::RegisterHotkey(const std::string& hotkey) {
  UnregisterHotkey();
  UINT mods = 0;
  UINT vk = 0;
  if (!ParseHotkey(hotkey, &mods, &vk)) return false;
  if (::RegisterHotKey(main_window_, kHotkeyId, mods | MOD_NOREPEAT, vk) == FALSE) {
    return false;
  }
  hotkey_registered_ = true;
  return true;
}

void DesktopNative::UnregisterHotkey() {
  if (!hotkey_registered_) return;
  ::UnregisterHotKey(main_window_, kHotkeyId);
  hotkey_registered_ = false;
}

flutter::EncodableMap DesktopNative::InjectText(const std::string& text,
                                                const std::string& mode) {
  flutter::EncodableMap map;
  const std::wstring wide = Utf8ToWide(text);
  if (wide.empty()) {
    map[Ev("ok")] = flutter::EncodableValue(true);
    map[Ev("method")] = Ev("none");
    map[Ev("message")] = Ev("");
    return map;
  }
  const HWND owner = (pill_ != nullptr && pill_->hwnd != nullptr) ? pill_->hwnd : main_window_;
  if (mode == "clipboardOnly") {
    const bool ok = SetClipboardUnicode(owner, wide);
    map[Ev("ok")] = flutter::EncodableValue(ok);
    map[Ev("method")] = Ev(ok ? "clipboard" : "none");
    map[Ev("message")] = Ev(ok ? "" : "clipboard_unavailable");
    return map;
  }
  if (mode == "direct") {
    const bool ok = SendUnicodeText(wide);
    map[Ev("ok")] = flutter::EncodableValue(ok);
    map[Ev("method")] = Ev(ok ? "direct" : "none");
    map[Ev("message")] = Ev(ok ? "" : "sendinput_failed");
    return map;
  }
  if (mode != "clipboardPaste") {
    // auto: direct typing first, then clipboard + Ctrl+V fallback.
    if (SendUnicodeText(wide)) {
      map[Ev("ok")] = flutter::EncodableValue(true);
      map[Ev("method")] = Ev("direct");
      map[Ev("message")] = Ev("");
      return map;
    }
  }
  const bool copied = SetClipboardUnicode(owner, wide);
  if (!copied) {
    map[Ev("ok")] = flutter::EncodableValue(false);
    map[Ev("method")] = Ev("none");
    map[Ev("message")] = Ev("clipboard_unavailable");
    return map;
  }
  const bool pasted = SendCtrlV();
  map[Ev("ok")] = flutter::EncodableValue(true);
  map[Ev("method")] = Ev(pasted ? "clipboardPaste" : "clipboard");
  map[Ev("message")] = Ev("");
  return map;
}

flutter::EncodableMap DesktopNative::CreateShortcuts(const std::string& executable_path,
                                                     const std::string& icon_path,
                                                     bool include_desktop,
                                                     bool include_start_menu) {
  flutter::EncodableMap map;
  const std::wstring target = Utf8ToWide(executable_path);
  if (target.empty()) {
    map[Ev("ok")] = flutter::EncodableValue(false);
    map[Ev("message")] = Ev("empty_executable_path");
    return map;
  }
  // COM must be initialised on this thread (main() already did it; S_FALSE or
  // RPC_E_CHANGED_MODE are both fine and handled).
  const HRESULT co = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const bool co_ok = SUCCEEDED(co);
  const std::wstring icon = icon_path.empty() ? target : Utf8ToWide(icon_path);
  int created = 0;
  std::wstring desktop_lnk;
  std::wstring start_menu_lnk;
  std::wstring first_error;
  if (include_desktop) {
    const std::wstring desktop = KnownFolderPath(FOLDERID_Desktop);
    if (desktop.empty()) {
      first_error = L"desktop folder unavailable";
    } else {
      const std::wstring lnk = desktop + L"\\VoiceAccept.lnk";
      std::wstring err;
      if (CreateShortcutFile(lnk, target, icon, &err)) {
        created++;
        desktop_lnk = lnk;
      } else if (first_error.empty()) {
        first_error = L"desktop: " + err;
      }
    }
  }
  if (include_start_menu) {
    const std::wstring programs = KnownFolderPath(FOLDERID_Programs);
    if (programs.empty()) {
      if (first_error.empty()) first_error = L"start menu folder unavailable";
    } else {
      const std::wstring lnk = programs + L"\\VoiceAccept.lnk";
      std::wstring err;
      if (CreateShortcutFile(lnk, target, icon, &err)) {
        created++;
        start_menu_lnk = lnk;
      } else if (first_error.empty()) {
        first_error = L"start menu: " + err;
      }
    }
  }
  if (co_ok) ::CoUninitialize();
  const std::wstring first_path = !desktop_lnk.empty() ? desktop_lnk : start_menu_lnk;
  map[Ev("ok")] = flutter::EncodableValue(created > 0);
  map[Ev("message")] = flutter::EncodableValue(WideToUtf8(first_error));
  map[Ev("path")] = flutter::EncodableValue(WideToUtf8(first_path));
  map[Ev("desktopPath")] = flutter::EncodableValue(WideToUtf8(desktop_lnk));
  map[Ev("startMenuPath")] = flutter::EncodableValue(WideToUtf8(start_menu_lnk));
  map[Ev("createdCount")] = flutter::EncodableValue(static_cast<int64_t>(created));
  return map;
}

flutter::EncodableMap DesktopNative::RemoveShortcuts(bool include_desktop,
                                                     bool include_start_menu) {
  flutter::EncodableMap map;
  int removed = 0;
  std::wstring first_error;
  if (include_desktop) {
    const std::wstring desktop = KnownFolderPath(FOLDERID_Desktop);
    if (!desktop.empty()) {
      const std::wstring lnk = desktop + L"\\VoiceAccept.lnk";
      if (::DeleteFileW(lnk.c_str())) {
        removed++;
      } else {
        const DWORD err = ::GetLastError();
        if (err != ERROR_FILE_NOT_FOUND && err != ERROR_PATH_NOT_FOUND && first_error.empty()) {
          first_error = L"desktop: DeleteFile failed (" + std::to_wstring(err) + L")";
        }
      }
    }
  }
  if (include_start_menu) {
    const std::wstring programs = KnownFolderPath(FOLDERID_Programs);
    if (!programs.empty()) {
      const std::wstring lnk = programs + L"\\VoiceAccept.lnk";
      if (::DeleteFileW(lnk.c_str())) {
        removed++;
      } else {
        const DWORD err = ::GetLastError();
        if (err != ERROR_FILE_NOT_FOUND && err != ERROR_PATH_NOT_FOUND && first_error.empty()) {
          first_error = L"start menu: DeleteFile failed (" + std::to_wstring(err) + L")";
        }
      }
    }
  }
  map[Ev("ok")] = flutter::EncodableValue(removed > 0);
  map[Ev("message")] = flutter::EncodableValue(WideToUtf8(first_error));
  map[Ev("removedCount")] = flutter::EncodableValue(static_cast<int64_t>(removed));
  return map;
}
