#include "desktop_native.h"

#include "resource.h"
#include "utils.h"

#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_call.h>
#include <flutter/standard_method_codec.h>

#include <commdlg.h>
#include <knownfolders.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mmsystem.h>
#include <process.h>
#include <shellapi.h>
#include <shlobj.h>
#include <windows.h>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#ifndef MOD_NOREPEAT
#define MOD_NOREPEAT 0x4000
#endif

namespace {

constexpr int kPillWidth = 236;
constexpr int kPillHeight = 54;
constexpr int kHotkeyId = 0x5641;  // 'VA' — app-wide WM_HOTKEY identifier
constexpr wchar_t kPillClass[] = L"VoiceAcceptPillWindow";

// Window messages / timers / tray command ids (high WM_APP offsets so they do
// not collide with Flutter's own internal window messages).
constexpr UINT kTrayCallbackMessage = WM_APP + 401;
constexpr UINT kMsgMicData = WM_APP + 402;
constexpr UINT kMsgDecodeDone = WM_APP + 403;
constexpr UINT_PTR kPttPollTimerId = 0x5642;

constexpr UINT IDM_TRAY_TOGGLE = 5001;
constexpr UINT IDM_TRAY_COPY = 5002;
constexpr UINT IDM_TRAY_LANG_AUTO = 5011;
constexpr UINT IDM_TRAY_LANG_FA = 5012;
constexpr UINT IDM_TRAY_LANG_EN = 5013;
constexpr UINT IDM_TRAY_OPEN = 5021;
constexpr UINT IDM_TRAY_SETTINGS = 5022;
constexpr UINT IDM_TRAY_EXIT = 5023;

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

std::wstring BaseNameWide(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return path;
  return path.substr(slash + 1);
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

// ---- RAII owner for COM interfaces (used by the Media Foundation decoder) ---

template <typename T>
struct ComOwner {
  T* p = nullptr;
  ~ComOwner() {
    if (p != nullptr) p->Release();
  }
  T** operator&() { return &p; }
  T* operator->() { return p; }
  explicit operator bool() const { return p != nullptr; }
  void Reset() {
    if (p != nullptr) {
      p->Release();
      p = nullptr;
    }
  }
};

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
    std::string token =
        hotkey.substr(start, plus == std::string::npos ? std::string::npos : plus - start);
    while (!token.empty() && (token.front() == ' ' || token.front() == '\t')) token.erase(token.begin());
    while (!token.empty() && (token.back() == ' ' || token.back() == '\t')) token.pop_back();
    std::string lower;
    lower.reserve(token.size());
    for (char c : token) {
      lower.push_back(static_cast<char>(c >= 'A' && c <= 'Z' ? c - 'A' + 'a' : c));
    }
    if (lower == "ctrl" || lower == "control" || lower == "ctl") {
      ctrl = true;
    } else if (lower == "shift") {
      shift = true;
    } else if (lower == "alt" || lower == "option") {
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
  if (key.empty()) return false;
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
  // v2.1.0: F1–F12 may be used alone (e.g. `F9`) just like the Dart
  // HotkeySpec parser; every other key still needs a modifier.
  const bool is_function_key = resolved >= VK_F1 && resolved <= VK_F12;
  if (!is_function_key && !ctrl && !shift && !alt && !meta) return false;
  UINT result_mods = 0;
  if (ctrl) result_mods |= MOD_CONTROL;
  if (shift) result_mods |= MOD_SHIFT;
  if (alt) result_mods |= MOD_ALT;
  if (meta) result_mods |= MOD_WIN;
  *mods = result_mods;
  *vk = resolved;
  return true;
}

// ---- PCM conversion (downmix + linear resample to 16 kHz mono) -------------

void ConvertPcm16ToMono16(const int16_t* interleaved,
                          size_t frames,
                          int channels,
                          int rate,
                          double* prev,
                          double* pos,
                          bool* init,
                          std::vector<int16_t>* out) {
  if (interleaved == nullptr || frames == 0 || out == nullptr) return;
  if (channels <= 0) channels = 1;
  if (rate <= 0) rate = 16000;
  if (rate == 16000 && channels == 1) {
    out->insert(out->end(), interleaved, interleaved + frames);
    return;
  }
  if (!*init) {
    *init = true;
    *prev = 0.0;
    *pos = 0.0;
  }
  const double step = static_cast<double>(rate) / 16000.0;
  const size_t ch = static_cast<size_t>(channels);
  for (size_t i = 0; i < frames; ++i) {
    double sum = 0.0;
    for (size_t c = 0; c < ch; ++c) {
      sum += static_cast<double>(interleaved[i * ch + c]);
    }
    const double cur = sum / static_cast<double>(ch);
    while (*pos < 1.0) {
      const double v = *prev + (cur - *prev) * (*pos);
      const double clamped = std::max(-32768.0, std::min(32767.0, v));
      out->push_back(static_cast<int16_t>(clamped));
      *pos += step;
    }
    *pos -= 1.0;
    *prev = cur;
  }
}

void AppendInt16Bytes(const std::vector<int16_t>& samples, std::vector<uint8_t>* out) {
  if (out == nullptr || samples.empty()) return;
  const size_t old_size = out->size();
  out->resize(old_size + samples.size() * sizeof(int16_t));
  std::memcpy(out->data() + old_size, samples.data(), samples.size() * sizeof(int16_t));
}

void AppendFloat32Bytes(const std::vector<int16_t>& samples, std::vector<uint8_t>* out) {
  if (out == nullptr || samples.empty()) return;
  const size_t old_size = out->size();
  const size_t bytes = samples.size() * sizeof(float);
  out->resize(old_size + bytes);
  for (size_t i = 0; i < samples.size(); ++i) {
    const float value = static_cast<float>(static_cast<double>(samples[i]) / 32768.0);
    std::memcpy(out->data() + old_size + i * sizeof(float), &value, sizeof(float));
  }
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

// ---- Tray icon badge (recording / idle visual state) ----------------------

void SetMaskBitZero(std::vector<uint8_t>* mask,
                    int stride_bytes,
                    int width,
                    int height,
                    int x,
                    int y) {
  if (x < 0 || y < 0 || x >= width || y >= height) return;
  const size_t index = static_cast<size_t>(y) * static_cast<size_t>(stride_bytes) +
                       static_cast<size_t>(x / 8);
  if (index >= mask->size()) return;
  const int bit = 7 - (x % 8);
  (*mask)[index] = static_cast<uint8_t>((*mask)[index] & ~(1u << bit));
}

HICON CreateRecordingIcon(HICON base) {
  if (base == nullptr) return nullptr;
  ICONINFO info{};
  if (!::GetIconInfo(base, &info)) return nullptr;
  HICON result = nullptr;
  BITMAP bm{};
  if (info.hbmColor != nullptr && ::GetObjectW(info.hbmColor, static_cast<int>(sizeof(bm)), &bm) != 0 &&
      bm.bmWidth > 0 && bm.bmHeight > 0) {
    const int w = static_cast<int>(bm.bmWidth);
    const int h = static_cast<int>(bm.bmHeight);
    BITMAPINFO bi{};
    bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bi.bmiHeader.biWidth = w;
    bi.bmiHeader.biHeight = -h;
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    HDC screen = ::GetDC(nullptr);
    std::vector<uint8_t> pixels(static_cast<size_t>(w) * static_cast<size_t>(h) * 4, 0);
    if (screen != nullptr &&
        ::GetDIBits(screen, info.hbmColor, 0, static_cast<UINT>(h), pixels.data(), &bi,
                    DIB_RGB_COLORS) != 0) {
      const int radius = std::max(3, w / 5);
      const int cx = w - radius - 1;
      const int cy = h - radius - 1;
      for (int y = cy - radius; y <= cy + radius; ++y) {
        for (int x = cx - radius; x <= cx + radius; ++x) {
          if (x < 0 || y < 0 || x >= w || y >= h) continue;
          const int dx = x - cx;
          const int dy = y - cy;
          if (dx * dx + dy * dy <= radius * radius) {
            uint8_t* px = &pixels[(static_cast<size_t>(y) * static_cast<size_t>(w) +
                                   static_cast<size_t>(x)) * 4];
            px[0] = 0x2A;  // B
            px[1] = 0x2A;  // G
            px[2] = 0xEF;  // R (recording red)
            px[3] = 0xFF;  // A
          }
        }
      }
      void* bits = nullptr;
      HBITMAP color = ::CreateDIBSection(screen, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
      if (color != nullptr && bits != nullptr) {
        std::memcpy(bits, pixels.data(), pixels.size());
        const int mask_stride = ((w + 15) / 16) * 2;
        std::vector<uint8_t> mask_bits(static_cast<size_t>(mask_stride) * static_cast<size_t>(h), 0);
        if (info.hbmMask != nullptr) {
          BITMAPINFO mbi{};
          mbi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
          mbi.bmiHeader.biWidth = w;
          mbi.bmiHeader.biHeight = -h;
          mbi.bmiHeader.biPlanes = 1;
          mbi.bmiHeader.biBitCount = 1;
          mbi.bmiHeader.biCompression = BI_RGB;
          ::GetDIBits(screen, info.hbmMask, 0, static_cast<UINT>(h), mask_bits.data(), &mbi,
                      DIB_RGB_COLORS);
        }
        for (int y = cy - radius; y <= cy + radius; ++y) {
          for (int x = cx - radius; x <= cx + radius; ++x) {
            const int dx = x - cx;
            const int dy = y - cy;
            if (dx * dx + dy * dy <= radius * radius) {
              SetMaskBitZero(&mask_bits, mask_stride, w, h, x, y);
            }
          }
        }
        HBITMAP mask = ::CreateBitmap(w, h, 1, 1, mask_bits.data());
        if (mask != nullptr) {
          ICONINFO ni{};
          ni.fIcon = TRUE;
          ni.hbmColor = color;
          ni.hbmMask = mask;
          result = ::CreateIconIndirect(&ni);
          ::DeleteObject(mask);
        }
        ::DeleteObject(color);
      }
    }
    if (screen != nullptr) ::ReleaseDC(nullptr, screen);
  }
  if (info.hbmColor != nullptr) ::DeleteObject(info.hbmColor);
  if (info.hbmMask != nullptr) ::DeleteObject(info.hbmMask);
  return result;
}

// ---- File dialog filter helpers --------------------------------------------

void AppendFilterString(std::vector<wchar_t>* out, const wchar_t* text) {
  if (out == nullptr || text == nullptr) return;
  while (*text != L'\0') out->push_back(*text++);
  out->push_back(L'\0');
}

// ---- Windows Media Foundation audio decoding -------------------------------

struct MediaDecodeResult {
  bool ok = false;
  std::string error;
  std::vector<uint8_t> float_le;
  int duration_ms = 0;
};

void ConvertRawPcmBlock(const std::vector<uint8_t>& raw,
                        int channels,
                        int sample_rate,
                        int bits,
                        double* prev,
                        double* pos,
                        bool* init,
                        std::vector<uint8_t>* float_out) {
  if (raw.empty() || float_out == nullptr) return;
  if (bits != 16) return;  // Caller checks bits before calling.
  if (channels <= 0) channels = 1;
  const size_t total_samples = raw.size() / sizeof(int16_t);
  const size_t frames = total_samples / static_cast<size_t>(channels);
  if (frames == 0) return;
  std::vector<int16_t> interleaved(total_samples);
  std::memcpy(interleaved.data(), raw.data(), total_samples * sizeof(int16_t));
  std::vector<int16_t> mono;
  mono.reserve(frames + 8);
  ConvertPcm16ToMono16(interleaved.data(), frames, channels, sample_rate, prev, pos, init, &mono);
  AppendFloat32Bytes(mono, float_out);
}

MediaDecodeResult DecodeAudioFileWithMediaFoundation(const std::string& utf8_path) {
  MediaDecodeResult out;
  const std::wstring path = Utf8ToWide(utf8_path);
  if (path.empty()) {
    out.error = "empty_path";
    return out;
  }
  const HRESULT co_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const bool co_ok = SUCCEEDED(co_hr);
  HRESULT hr = ::MFStartup(MF_VERSION, MFSTARTUP_LITE);
  if (FAILED(hr)) {
    out.error = "MFStartup failed " + WideToUtf8(HexHResult(hr));
    if (co_ok) ::CoUninitialize();
    return out;
  }

  {
    ComOwner<IMFSourceReader> reader;
    hr = ::MFCreateSourceReaderFromURL(path.c_str(), nullptr, &reader.p);
    if (FAILED(hr) || !reader) {
      out.error = "MFCreateSourceReaderFromURL failed " + WideToUtf8(HexHResult(hr));
    } else {
      reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE);
      reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), TRUE);

      // First try 16 kHz mono 16-bit PCM (the resampler in the SourceReader
      // converts any decoded format to this directly).
      ComOwner<IMFMediaType> wanted;
      hr = ::MFCreateMediaType(&wanted.p);
      if (SUCCEEDED(hr) && wanted) {
        wanted->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        wanted->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
        wanted->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 1);
        wanted->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, 16000);
        wanted->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        hr = reader->SetCurrentMediaType(static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                                         nullptr, wanted.p);
      }
      if (FAILED(hr)) {
        // Fallback: ask for PCM in the source's native rate/channels; we
        // downmix and resample to 16 kHz mono ourselves.
        ComOwner<IMFMediaType> pcm;
        HRESULT hr2 = ::MFCreateMediaType(&pcm.p);
        if (SUCCEEDED(hr2) && pcm) {
          pcm->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
          pcm->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
          hr = reader->SetCurrentMediaType(static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                                           nullptr, pcm.p);
        } else {
          hr = hr2;
        }
      }
      if (FAILED(hr)) {
        out.error = "unsupported_format " + WideToUtf8(HexHResult(hr));
      } else {
        ComOwner<IMFMediaType> current;
        reader->GetCurrentMediaType(static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                                    &current.p);
        int channels = 1;
        int sample_rate = 16000;
        int bits = 16;
        GUID subtype{};
        bool subtype_ok = false;
        if (current) {
          UINT32 v = 0;
          if (SUCCEEDED(current->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &v)) && v > 0) {
            channels = static_cast<int>(v);
          }
          if (SUCCEEDED(current->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &v)) && v > 0) {
            sample_rate = static_cast<int>(v);
          }
          if (SUCCEEDED(current->GetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, &v)) && v > 0) {
            bits = static_cast<int>(v);
          }
          if (SUCCEEDED(current->GetGUID(MF_MT_SUBTYPE, &subtype))) {
            subtype_ok = (::IsEqualGUID(subtype, MFAudioFormat_PCM) != 0);
          }
        }
        if (!subtype_ok || bits != 16) {
          out.error = "unsupported_decoded_format";
        } else {
          double prev = 0.0;
          double pos = 0.0;
          bool init = false;
          std::vector<uint8_t> raw_pending;
          std::vector<uint8_t> float_out;
          bool read_error = false;
          size_t iterations = 0;
          for (;;) {
            if (++iterations > 5000000) {
              read_error = true;
              out.error = "decode_timeout";
              break;
            }
            DWORD stream_flags = 0;
            DWORD stream_index = 0;
            LONGLONG timestamp = 0;
            ComOwner<IMFSample> sample;
            hr = reader->ReadSample(static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), 0,
                                    &stream_index, &stream_flags, &timestamp, &sample.p);
            if (FAILED(hr)) {
              read_error = true;
              out.error = "ReadSample failed " + WideToUtf8(HexHResult(hr));
              break;
            }
            if ((stream_flags & MF_SOURCE_READERF_ERROR) != 0) {
              read_error = true;
              out.error = "ReadSample stream error";
              break;
            }
            if ((stream_flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) != 0) {
              // Flush anything pending with the old format, then update the
              // format parameters from the new media type.
              if (!raw_pending.empty()) {
                ConvertRawPcmBlock(raw_pending, channels, sample_rate, bits, &prev, &pos, &init,
                                   &float_out);
                raw_pending.clear();
              }
              ComOwner<IMFMediaType> changed;
              reader->GetCurrentMediaType(static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                                          &changed.p);
              if (changed) {
                UINT32 v = 0;
                if (SUCCEEDED(changed->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &v)) && v > 0) {
                  channels = static_cast<int>(v);
                }
                if (SUCCEEDED(changed->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &v)) && v > 0) {
                  sample_rate = static_cast<int>(v);
                }
                if (SUCCEEDED(changed->GetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, &v)) && v > 0) {
                  bits = static_cast<int>(v);
                }
              }
              if (bits != 16) {
                read_error = true;
                out.error = "unsupported_decoded_format";
                break;
              }
            }
            if (sample) {
              ComOwner<IMFMediaBuffer> buffer;
              if (SUCCEEDED(sample->ConvertToContiguousBuffer(&buffer.p)) && buffer) {
                BYTE* data = nullptr;
                DWORD max_len = 0;
                DWORD cur_len = 0;
                if (SUCCEEDED(buffer->Lock(&data, &max_len, &cur_len)) && data != nullptr) {
                  const size_t old_size = raw_pending.size();
                  raw_pending.resize(old_size + static_cast<size_t>(cur_len));
                  std::memcpy(raw_pending.data() + old_size, data, static_cast<size_t>(cur_len));
                  buffer->Unlock();
                }
              }
            }
            if ((stream_flags & MF_SOURCE_READERF_ENDOFSTREAM) != 0) break;
          }
          if (!read_error) {
            if (!raw_pending.empty()) {
              ConvertRawPcmBlock(raw_pending, channels, sample_rate, bits, &prev, &pos, &init,
                                 &float_out);
            }
            if (float_out.empty()) {
              out.error = "no_audio_decoded";
            } else {
              out.ok = true;
              out.float_le = std::move(float_out);
              const size_t samples = out.float_le.size() / sizeof(float);
              out.duration_ms = static_cast<int>((samples * 1000) / 16000);
            }
          }
        }
      }
    }
  }

  ::MFShutdown();
  if (co_ok) ::CoUninitialize();
  return out;
}

}  // namespace

struct DesktopNative::PillState {
  HWND hwnd = nullptr;
  DesktopNative* owner = nullptr;
  double level = 0.0;
  int state = 0;
  double phase = 0.0;
  double history[11] = {0};
  bool dragging = false;
  bool moved = false;
  bool has_position = false;
  POINT press{0, 0};
  POINT offset{0, 0};

  void PushLevel(double value) {
    const double clamped = std::max(0.0, std::min(1.0, value));
    for (int i = 0; i < 10; ++i) history[i] = history[i + 1];
    history[10] = clamped;
  }
};

struct DesktopNative::MicState {
  DesktopNative* owner = nullptr;
  HWAVEIN wavein = nullptr;
  HANDLE event = nullptr;
  std::thread thread;
  static constexpr int kBufferCount = 4;
  static constexpr int kBufferBytes = 8192;
  WAVEHDR headers[kBufferCount]{};
  std::vector<int16_t> buffers[kBufferCount];
  // v2.1.1: only `pending` is shared between the capture thread and the UI
  // thread; all waveIn* calls and all header/buffer access stay on the
  // capture thread (or on the UI thread only after that thread is joined).
  std::mutex mutex;
  std::vector<uint8_t> pending;
  std::atomic<bool> flush_posted{false};
  std::atomic<bool> closing{false};
  int channels = 1;
  int sample_rate = 16000;
  double prev = 0.0;
  double pos = 0.0;
  bool convert_init = false;
  std::vector<int16_t> mono_scratch;
};

struct DesktopNative::TrayState {
  NOTIFYICONDATAW nid{};
  HICON icon_idle = nullptr;
  HICON icon_recording = nullptr;
  bool added = false;
};

struct DesktopNative::DecodePost {
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
  MediaDecodeResult decoded;
  std::string name;
};

namespace {

struct DecodeThreadArgs {
  HWND hwnd = nullptr;
  std::shared_ptr<std::atomic<bool>> alive;
  std::string path;
  std::string name;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
};

}  // namespace

DesktopNative::DesktopNative(HWND main_window, flutter::BinaryMessenger* messenger)
    : main_window_(main_window) {
  alive_ = std::make_shared<std::atomic<bool>>(true);
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.parsgrand.voiceaccept/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HandleMethodCall(call, std::move(result));
      });

  // v2.1.0: native microphone chunks (16 kHz mono s16le) to Dart.
  mic_channel_ = std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
      messenger, "com.parsgrand.voiceaccept/mic_events",
      &flutter::StandardMethodCodec::GetInstance());
  mic_channel_->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
          [this](const flutter::EncodableValue* arguments,
                 std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& events)
              -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
            (void)arguments;
            mic_sink_ = std::move(events);
            FlushMicPending();
            return nullptr;
          },
          [this](const flutter::EncodableValue* arguments)
              -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
            (void)arguments;
            mic_sink_.reset();
            return nullptr;
          }));

  taskbar_created_message_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  InitTray();
}

DesktopNative::~DesktopNative() {
  if (alive_) alive_->store(false);
  UnregisterHotkey();
  StopMic();
  mic_sink_.reset();
  mic_channel_.reset();
  mic_.reset();
  if (pill_ != nullptr && pill_->hwnd != nullptr) {
    ::KillTimer(pill_->hwnd, 1);
    ::DestroyWindow(pill_->hwnd);
    pill_->hwnd = nullptr;
  }
  pill_.reset();
  DestroyTray();
  channel_.reset();
}

void DesktopNative::NotifyDart(const char* method) {
  if (channel_) channel_->InvokeMethod(method, nullptr);
}

void DesktopNative::NotifyDartArgs(const char* method, const flutter::EncodableValue& args) {
  if (channel_) channel_->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(args));
}

bool DesktopNative::HandleWindowMessage(HWND window,
                                        UINT message,
                                        WPARAM wparam,
                                        LPARAM lparam) {
  (void)window;
  if (message == WM_HOTKEY && hotkey_registered_ &&
      static_cast<int>(wparam) == kHotkeyId) {
    NotifyDart("onGlobalHotkey");
    if (hotkey_push_to_talk_ && !ptt_poll_active_) {
      ptt_poll_active_ = true;
      ::SetTimer(main_window_, kPttPollTimerId, 25, nullptr);
    }
    return true;
  }
  if (message == WM_TIMER && static_cast<UINT_PTR>(wparam) == kPttPollTimerId) {
    CheckPushToTalkRelease();
    return true;
  }
  if (message == kMsgMicData) {
    FlushMicPending();
    return true;
  }
  if (message == kMsgDecodeDone) {
    std::unique_ptr<DecodePost> post(reinterpret_cast<DecodePost*>(lparam));
    if (post && post->result) {
      if (!post->decoded.ok) {
        const std::string err = post->decoded.error.empty() ? std::string("decode_failed")
                                                           : post->decoded.error;
        post->result->Error("decode_failed", err);
      } else {
        flutter::EncodableMap map;
        map[Ev("ok")] = flutter::EncodableValue(true);
        std::vector<uint8_t> sample_bytes = std::move(post->decoded.float_le);
        map[Ev("samples")] = flutter::EncodableValue(sample_bytes);
        map[Ev("sampleRate")] = flutter::EncodableValue(static_cast<int32_t>(16000));
        map[Ev("durationMs")] = flutter::EncodableValue(static_cast<int32_t>(post->decoded.duration_ms));
        map[Ev("decoder")] = Ev("mf");
        map[Ev("name")] = flutter::EncodableValue(post->name);
        post->result->Success(flutter::EncodableValue(map));
      }
    }
    return true;
  }
  if (message == kTrayCallbackMessage) {
    const UINT event_id = static_cast<UINT>(LOWORD(lparam));
    if (event_id == WM_RBUTTONUP || event_id == WM_CONTEXTMENU) {
      ShowTrayMenu();
    } else if (event_id == WM_LBUTTONDBLCLK || event_id == WM_LBUTTONUP) {
      ShowMainWindow();
    }
    return true;
  }
  if (taskbar_created_message_ != 0 && message == taskbar_created_message_) {
    if (tray_) {
      // Explorer restarted: re-add the tray icon.
      ::Shell_NotifyIconW(NIM_ADD, &tray_->nid);
      tray_->added = true;
    }
    return true;
  }
  if (message == WM_COMMAND) {
    const int id = static_cast<int>(LOWORD(wparam));
    if (HandleTrayCommand(id)) return true;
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
    const std::string mode = args != nullptr ? MapString(*args, "mode") : std::string("toggle");
    result->Success(flutter::EncodableValue(RegisterHotkey(hotkey, mode)));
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
    const std::string icon = args != nullptr ? MapString(*args, "iconPath") : std::string();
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
  // ---- v2.1.0 native Windows features -------------------------------------
  if (method == "pickFile") {
    const std::string kind = args != nullptr ? MapString(*args, "kind") : std::string("audio");
    result->Success(PickFile(kind));
    return;
  }
  if (method == "micListDevices") {
    result->Success(flutter::EncodableValue(ListMicDevices()));
    return;
  }
  if (method == "micStart") {
    const std::string device = args != nullptr ? MapString(*args, "device") : std::string();
    const int sample_rate = args != nullptr ? static_cast<int>(MapDouble(*args, "sampleRate", 16000.0)) : 16000;
    result->Success(flutter::EncodableValue(StartMic(device, sample_rate)));
    return;
  }
  if (method == "micDiagnostics") {
    result->Success(flutter::EncodableValue(MicDiagnostics()));
    return;
  }
  if (method == "micStop") {
    FlushMicPending();
    StopMic();
    result->Success();
    return;
  }
  if (method == "setStartup") {
    const bool enabled = args != nullptr ? MapBool(*args, "enabled", false) : false;
    const bool ok = SetStartup(enabled);
    flutter::EncodableMap map;
    map[Ev("ok")] = flutter::EncodableValue(ok);
    map[Ev("message")] = Ev(ok ? "" : "startup_registry_failed");
    result->Success(flutter::EncodableValue(map));
    return;
  }
  if (method == "getStartup") {
    result->Success(flutter::EncodableValue(GetStartup()));
    return;
  }
  if (method == "setTrayState") {
    const std::string state = args != nullptr ? MapString(*args, "state") : std::string();
    SetTrayState(state);
    result->Success();
    return;
  }
  if (method == "setLastText") {
    const std::string text = args != nullptr ? MapString(*args, "text") : std::string();
    SetLastText(text);
    result->Success();
    return;
  }
  if (method == "setTrayLanguage") {
    const std::string language = args != nullptr ? MapString(*args, "language") : std::string();
    SetTrayLanguage(language);
    result->Success();
    return;
  }
  if (method == "decodeAudioFile") {
    const std::string path = args != nullptr ? MapString(*args, "path") : std::string();
    if (path.empty()) {
      result->Error("bad_args", "path is empty");
      return;
    }
    LaunchDecode(path, std::move(result));
    return;
  }
  result->NotImplemented();
}

// ---- Floating capsule window ------------------------------------------------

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

      // v2.1.0: live waveform bars from the REAL microphone RMS history fed
      // by pillUpdate (11 most recent levels) — no synthetic sine animation.
      const int bars = 11;
      const int bar_w = 5;
      const int gap = 4;
      const int total_w = bars * bar_w + (bars - 1) * gap;
      const int start_x = 96 + (w - 96 - 8 - total_w) / 2;
      const int max_h = h - 20;
      const bool live = active && !paused;
      for (int i = 0; i < bars; i++) {
        double amp = live ? state->history[i] : 0.0;
        amp = std::max(0.0, std::min(1.0, amp));
        int bar_h = static_cast<int>(3.0 + amp * static_cast<double>(max_h - 3));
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
  if (pill_->state != ParsePillState(state) || ParsePillState(state) == 1) {
    for (int i = 0; i < 11; ++i) pill_->history[i] = 0.0;
  }
  pill_->level = std::max(0.0, std::min(1.0, level));
  pill_->state = ParsePillState(state);
  pill_->PushLevel(pill_->level);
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
  pill_->PushLevel(pill_->level);
  if (pill_->hwnd != nullptr) ::InvalidateRect(pill_->hwnd, nullptr, FALSE);
}

void DesktopNative::HidePill() {
  if (pill_ == nullptr || pill_->hwnd == nullptr) return;
  ::KillTimer(pill_->hwnd, 1);
  ::ShowWindow(pill_->hwnd, SW_HIDE);
}

// ---- Global hotkey + Push-to-Talk ------------------------------------------

bool DesktopNative::RegisterHotkey(const std::string& hotkey, const std::string& mode) {
  UnregisterHotkey();
  UINT mods = 0;
  UINT vk = 0;
  if (!ParseHotkey(hotkey, &mods, &vk)) return false;
  if (::RegisterHotKey(main_window_, kHotkeyId, mods | MOD_NOREPEAT, vk) == FALSE) {
    return false;
  }
  hotkey_registered_ = true;
  hotkey_vk_ = vk;
  hotkey_mods_ = mods;
  hotkey_push_to_talk_ = (mode == "pushToTalk");
  return true;
}

void DesktopNative::UnregisterHotkey() {
  if (ptt_poll_active_) {
    ::KillTimer(main_window_, kPttPollTimerId);
    ptt_poll_active_ = false;
  }
  hotkey_push_to_talk_ = false;
  if (!hotkey_registered_) return;
  ::UnregisterHotKey(main_window_, kHotkeyId);
  hotkey_registered_ = false;
}

void DesktopNative::CheckPushToTalkRelease() {
  if (!hotkey_registered_ || !hotkey_push_to_talk_) {
    if (ptt_poll_active_) {
      ::KillTimer(main_window_, kPttPollTimerId);
      ptt_poll_active_ = false;
    }
    return;
  }
  bool still_down = (::GetAsyncKeyState(static_cast<int>(hotkey_vk_)) & 0x8000) != 0;
  if (still_down) {
    if ((hotkey_mods_ & MOD_CONTROL) != 0 &&
        (::GetAsyncKeyState(VK_CONTROL) & 0x8000) == 0) {
      still_down = false;
    }
    if ((hotkey_mods_ & MOD_SHIFT) != 0 && (::GetAsyncKeyState(VK_SHIFT) & 0x8000) == 0) {
      still_down = false;
    }
    if ((hotkey_mods_ & MOD_ALT) != 0 && (::GetAsyncKeyState(VK_MENU) & 0x8000) == 0) {
      still_down = false;
    }
    if ((hotkey_mods_ & MOD_WIN) != 0 &&
        (::GetAsyncKeyState(VK_LWIN) & 0x8000) == 0 &&
        (::GetAsyncKeyState(VK_RWIN) & 0x8000) == 0) {
      still_down = false;
    }
  }
  if (!still_down) {
    ::KillTimer(main_window_, kPttPollTimerId);
    ptt_poll_active_ = false;
    NotifyDart("onGlobalHotkeyUp");
  }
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

// ---- v2.1.0: native Windows file picker -----------------------------------

flutter::EncodableValue DesktopNative::PickFile(const std::string& kind) {
  wchar_t file[MAX_PATH * 4] = {0};
  std::vector<wchar_t> filter;
  std::wstring title = L"انتخاب فایل";
  if (kind == "backup") {
    title = L"انتخاب فایل پشتیبان";
    AppendFilterString(&filter, L"فایل پشتیبان VoiceAccept (*.vab)");
    AppendFilterString(&filter, L"*.vab");
    AppendFilterString(&filter, L"همهٔ فایل‌ها (*.*)");
    AppendFilterString(&filter, L"*.*");
  } else if (kind == "dictionary") {
    title = L"انتخاب فایل واژه‌نامه";
    AppendFilterString(&filter, L"فایل واژه‌نامه (*.txt;*.tsv;*.csv;*.json)");
    AppendFilterString(&filter, L"*.txt;*.tsv;*.csv;*.json");
    AppendFilterString(&filter, L"همهٔ فایل‌ها (*.*)");
    AppendFilterString(&filter, L"*.*");
  } else if (kind == "model") {
    title = L"انتخاب فایل مدل";
    AppendFilterString(&filter, L"مدل‌ها (*.bin;*.gguf;*.ggml;*.tzf;*.gz)");
    AppendFilterString(&filter, L"*.bin;*.gguf;*.ggml;*.tzf;*.gz");
    AppendFilterString(&filter, L"همهٔ فایل‌ها (*.*)");
    AppendFilterString(&filter, L"*.*");
  } else {
    title = L"انتخاب فایل صوتی";
    AppendFilterString(&filter, L"فایل‌های صوتی (*.wav;*.mp3;*.m4a;*.aac;*.wma;*.flac;*.ogg;*.opus;*.webm)");
    AppendFilterString(&filter, L"*.wav;*.mp3;*.m4a;*.aac;*.wma;*.flac;*.ogg;*.opus;*.webm");
    AppendFilterString(&filter, L"همهٔ فایل‌ها (*.*)");
    AppendFilterString(&filter, L"*.*");
  }
  filter.push_back(L'\0');  // terminate the double-null filter list

  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = main_window_;
  ofn.lpstrFilter = filter.data();
  ofn.nFilterIndex = 1;
  ofn.lpstrFile = file;
  ofn.nMaxFile = static_cast<DWORD>(sizeof(file) / sizeof(file[0]));
  ofn.lpstrTitle = title.c_str();
  ofn.Flags = static_cast<DWORD>(OFN_PATHMUSTEXIST | OFN_FILEMUSTEXIST | OFN_NOCHANGEDIR |
                                 OFN_EXPLORER | OFN_HIDEREADONLY);
  if (::GetOpenFileNameW(&ofn) == FALSE) {
    return flutter::EncodableValue();  // cancelled
  }
  const std::wstring path(file);
  const std::wstring name = BaseNameWide(path);
  int64_t size = 0;
  WIN32_FILE_ATTRIBUTE_DATA data{};
  if (::GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &data) != FALSE) {
    ULARGE_INTEGER ul{};
    ul.LowPart = data.nFileSizeLow;
    ul.HighPart = data.nFileSizeHigh;
    size = static_cast<int64_t>(ul.QuadPart);
  }
  flutter::EncodableMap map;
  map[Ev("path")] = flutter::EncodableValue(WideToUtf8(path));
  map[Ev("name")] = flutter::EncodableValue(WideToUtf8(name));
  map[Ev("sizeBytes")] = flutter::EncodableValue(size);
  return flutter::EncodableValue(map);
}

// ---- v2.1.0 / v2.1.1: native Windows microphone capture (waveIn) ----------

namespace {

// v2.1.1: human-readable MMRESULT for startup.log and the UI diagnostics.
std::string MmresultName(MMRESULT mr) {
  switch (mr) {
    case MMSYSERR_NOERROR: return "MMSYSERR_NOERROR(0)";
    case MMSYSERR_ERROR: return "MMSYSERR_ERROR(1)";
    case MMSYSERR_BADDEVICEID: return "MMSYSERR_BADDEVICEID(2)";
    case MMSYSERR_NOTENABLED: return "MMSYSERR_NOTENABLED(3)";
    case MMSYSERR_ALLOCATED: return "MMSYSERR_ALLOCATED(4)";
    case MMSYSERR_INVALHANDLE: return "MMSYSERR_INVALHANDLE(5)";
    case MMSYSERR_NODRIVER: return "MMSYSERR_NODRIVER(6)";
    case MMSYSERR_NOMEM: return "MMSYSERR_NOMEM(7)";
    case MMSYSERR_NOTSUPPORTED: return "MMSYSERR_NOTSUPPORTED(8)";
    case MMSYSERR_BADERRNUM: return "MMSYSERR_BADERRNUM(9)";
    case MMSYSERR_INVALFLAG: return "MMSYSERR_INVALFLAG(10)";
    case MMSYSERR_INVALPARAM: return "MMSYSERR_INVALPARAM(11)";
    case WAVERR_BADFORMAT: return "WAVERR_BADFORMAT(32)";
    case WAVERR_STILLPLAYING: return "WAVERR_STILLPLAYING(33)";
    case WAVERR_UNPREPARED: return "WAVERR_UNPREPARED(34)";
    case WAVERR_SYNC: return "WAVERR_SYNC(35)";
    default:
      return "MMRESULT(" + std::to_string(static_cast<unsigned int>(mr)) + ")";
  }
}

void MicLog(const std::string& message) {
  StartupLogAppend(("mic: " + message).c_str());
}

}  // namespace

flutter::EncodableList DesktopNative::ListMicDevices() {
  flutter::EncodableList out;
  const UINT count = ::waveInGetNumDevs();
  MicLog("waveInGetNumDevs=" + std::to_string(count));
  for (UINT i = 0; i < count; ++i) {
    WAVEINCAPSW caps{};
    const MMRESULT mr =
        ::waveInGetDevCapsW(i, &caps, static_cast<UINT>(sizeof(WAVEINCAPSW)));
    if (mr == MMSYSERR_NOERROR) {
      const std::string name = WideToUtf8(caps.szPname);
      MicLog("device[" + std::to_string(i) + "]=\"" + name +
             "\" channels=" + std::to_string(static_cast<int>(caps.wChannels)));
      flutter::EncodableMap map;
      map[Ev("index")] = flutter::EncodableValue(static_cast<int32_t>(i));
      map[Ev("name")] = flutter::EncodableValue(name);
      out.push_back(flutter::EncodableValue(map));
    } else {
      MicLog("waveInGetDevCapsW(" + std::to_string(i) + ") failed: " + MmresultName(mr));
    }
  }
  return out;
}

bool DesktopNative::StartMic(const std::string& device, int sample_rate) {
  (void)sample_rate;  // always converted to 16 kHz mono
  StopMic();
  if (mic_ == nullptr) mic_ = std::make_unique<MicState>();
  mic_->owner = this;
  mic_->closing.store(false);
  mic_->flush_posted.store(false);
  mic_->pending.clear();
  mic_->prev = 0.0;
  mic_->pos = 0.0;
  mic_->convert_init = false;
  mic_last_error_.clear();
  mic_last_mmresult_ = MMSYSERR_NOERROR;

  const UINT num_devs = ::waveInGetNumDevs();
  MicLog("StartMic enter: device='" + device + "' waveInGetNumDevs=" + std::to_string(num_devs));
  if (num_devs == 0) {
    mic_last_error_ = "no_input_device";
    mic_last_mmresult_ = MMSYSERR_NODRIVER;
    MicLog("StartMic failed: no recording device (waveInGetNumDevs=0)");
    return false;
  }

  UINT device_index = WAVE_MAPPER;
  if (device.rfind("winmic:", 0) == 0) {
    const std::string rest = device.substr(7);
    if (!rest.empty() && rest != "default") {
      char* end = nullptr;
      const long parsed = std::strtol(rest.c_str(), &end, 10);
      if (end != rest.c_str() && *end == '\0' && parsed >= 0) {
        if (static_cast<UINT>(parsed) < num_devs) {
          device_index = static_cast<UINT>(parsed);
        } else {
          MicLog("requested device index " + std::to_string(parsed) +
                 " does not exist (waveInGetNumDevs=" + std::to_string(num_devs) +
                 ") -> fallback to WAVE_MAPPER");
        }
      }
    }
  }

  HANDLE event_handle = ::CreateEventW(nullptr, FALSE, FALSE, nullptr);
  if (event_handle == nullptr) {
    mic_last_error_ = "event_create_failed";
    mic_last_mmresult_ = static_cast<int>(::GetLastError());
    MicLog("CreateEventW failed err=" + std::to_string(::GetLastError()));
    return false;
  }

  WAVEFORMATEX chosen{};
  bool opened = false;
  MMRESULT last_open_mr = MMSYSERR_NOERROR;
  // Try the explicitly selected device first; if it cannot be opened (stale
  // index, unplugged device, busy) fall back to the Windows default mapper.
  const UINT candidates[2] = {device_index, WAVE_MAPPER};
  const int candidate_count = device_index == WAVE_MAPPER ? 1 : 2;
  for (int ci = 0; ci < candidate_count && !opened; ++ci) {
    const UINT idx = candidates[ci];
    const int rates[] = {16000, 48000, 44100, 32000, 22050, 8000};
    const int channel_options[] = {1, 2};
    for (size_t r = 0; r < sizeof(rates) / sizeof(rates[0]) && !opened; ++r) {
      for (size_t c = 0; c < sizeof(channel_options) / sizeof(channel_options[0]) && !opened; ++c) {
        WAVEFORMATEX wfx{};
        wfx.wFormatTag = WAVE_FORMAT_PCM;
        wfx.nChannels = static_cast<WORD>(channel_options[c]);
        wfx.nSamplesPerSec = static_cast<DWORD>(rates[r]);
        wfx.wBitsPerSample = 16;
        wfx.nBlockAlign = static_cast<WORD>(channel_options[c] * 2);
        wfx.nAvgBytesPerSec = static_cast<DWORD>(rates[r] * channel_options[c] * 2);
        wfx.cbSize = 0;
        HWAVEIN handle = nullptr;
        // v2.1.1: CALLBACK_EVENT + a dedicated capture thread instead of
        // CALLBACK_FUNCTION. Calling waveInAddBuffer or taking a mutex inside
        // a waveIn callback is unsafe and can deadlock the audio thread.
        const MMRESULT mr = ::waveInOpen(
            &handle, idx, &wfx, reinterpret_cast<DWORD_PTR>(event_handle), 0,
            CALLBACK_EVENT);
        if (mr == MMSYSERR_NOERROR && handle != nullptr) {
          mic_->wavein = handle;
          chosen = wfx;
          opened = true;
          MicLog("waveInOpen ok idx=" + std::to_string(idx) +
                 " rate=" + std::to_string(rates[r]) +
                 " channels=" + std::to_string(channel_options[c]));
        } else {
          last_open_mr = mr;
          MicLog("waveInOpen failed idx=" + std::to_string(idx) +
                 " rate=" + std::to_string(rates[r]) +
                 " channels=" + std::to_string(channel_options[c]) +
                 " -> " + MmresultName(mr));
        }
      }
    }
    if (!opened && idx != WAVE_MAPPER) {
      MicLog("device index " + std::to_string(idx) + " failed -> fallback to WAVE_MAPPER");
    }
  }
  if (!opened) {
    ::CloseHandle(event_handle);
    mic_last_error_ = "wavein_open_failed";
    mic_last_mmresult_ = static_cast<int>(last_open_mr);
    MicLog("StartMic failed: waveInOpen never succeeded; last=" + MmresultName(last_open_mr));
    return false;
  }
  mic_->event = event_handle;
  mic_->channels = static_cast<int>(chosen.nChannels);
  mic_->sample_rate = static_cast<int>(chosen.nSamplesPerSec);

  for (int i = 0; i < MicState::kBufferCount; ++i) {
    mic_->buffers[i].assign(static_cast<size_t>(MicState::kBufferBytes / 2), 0);
    WAVEHDR& hdr = mic_->headers[i];
    std::memset(&hdr, 0, sizeof(hdr));
    hdr.lpData = reinterpret_cast<LPSTR>(mic_->buffers[i].data());
    hdr.dwBufferLength = static_cast<DWORD>(MicState::kBufferBytes);
    const MMRESULT prep = ::waveInPrepareHeader(mic_->wavein, &hdr, static_cast<UINT>(sizeof(WAVEHDR)));
    if (prep != MMSYSERR_NOERROR) {
      mic_last_error_ = "wavein_prepare_failed";
      mic_last_mmresult_ = static_cast<int>(prep);
      MicLog("waveInPrepareHeader[" + std::to_string(i) + "] failed: " + MmresultName(prep));
      StopMic();
      return false;
    }
    const MMRESULT add = ::waveInAddBuffer(mic_->wavein, &hdr, static_cast<UINT>(sizeof(WAVEHDR)));
    if (add != MMSYSERR_NOERROR) {
      mic_last_error_ = "wavein_add_buffer_failed";
      mic_last_mmresult_ = static_cast<int>(add);
      MicLog("waveInAddBuffer[" + std::to_string(i) + "] failed: " + MmresultName(add));
      StopMic();
      return false;
    }
  }
  const MMRESULT start_mr = ::waveInStart(mic_->wavein);
  if (start_mr != MMSYSERR_NOERROR) {
    mic_last_error_ = "wavein_start_failed";
    mic_last_mmresult_ = static_cast<int>(start_mr);
    MicLog("waveInStart failed: " + MmresultName(start_mr));
    StopMic();
    return false;
  }
  MicState* state = mic_.get();
  mic_->thread = std::thread([this, state]() { MicCaptureLoop(state); });
  MicLog("StartMic ok: capture thread started (channels=" + std::to_string(mic_->channels) +
         " rate=" + std::to_string(mic_->sample_rate) + ")");
  return true;
}

void DesktopNative::MicCaptureLoop(MicState* state) {
  if (state == nullptr || state->event == nullptr) return;
  MicLog("capture thread started");
  while (!state->closing.load()) {
    const DWORD wait = ::WaitForSingleObject(state->event, 100);
    if (wait == WAIT_FAILED) {
      MicLog("WaitForSingleObject(WAIT_FAILED) err=" + std::to_string(::GetLastError()));
      break;
    }
    if (wait != WAIT_OBJECT_0) continue;  // timeout → re-check closing
    if (state->closing.load()) break;
    HWAVEIN handle = state->wavein;
    if (handle == nullptr) break;
    for (int i = 0; i < MicState::kBufferCount; ++i) {
      WAVEHDR& hdr = state->headers[i];
      if ((hdr.dwFlags & WHDR_DONE) == 0) continue;
      const DWORD recorded = hdr.dwBytesRecorded;
      if (recorded >= 2 && hdr.lpData != nullptr) {
        const int channels = state->channels > 0 ? state->channels : 1;
        const size_t total_samples = static_cast<size_t>(recorded / 2);
        const size_t frames = total_samples / static_cast<size_t>(channels);
        state->mono_scratch.clear();
        ConvertPcm16ToMono16(reinterpret_cast<const int16_t*>(hdr.lpData), frames, channels,
                             state->sample_rate, &state->prev, &state->pos, &state->convert_init,
                             &state->mono_scratch);
        {
          std::lock_guard<std::mutex> lock(state->mutex);
          AppendInt16Bytes(state->mono_scratch, &state->pending);
        }
      }
      hdr.dwBytesRecorded = 0;
      hdr.dwFlags &= ~WHDR_DONE;
      const MMRESULT mr = ::waveInAddBuffer(handle, &hdr, static_cast<UINT>(sizeof(WAVEHDR)));
      if (mr != MMSYSERR_NOERROR) {
        MicLog("waveInAddBuffer (capture thread) failed: " + MmresultName(mr));
      }
      if (!state->flush_posted.exchange(true)) {
        ::PostMessageW(main_window_, kMsgMicData, 0, 0);
      }
    }
  }
  MicLog("capture thread exit");
}

void DesktopNative::StopMic() {
  if (mic_ == nullptr) return;
  mic_->closing.store(true);
  if (mic_->event != nullptr) ::SetEvent(mic_->event);
  // Join the capture thread BEFORE touching the waveIn handle or headers:
  // no waveIn* call or header access can race with this thread afterwards.
  if (mic_->thread.joinable()) {
    mic_->thread.join();
  }
  HWAVEIN handle = mic_->wavein;
  if (handle != nullptr) {
    const MMRESULT stop_mr = ::waveInStop(handle);
    if (stop_mr != MMSYSERR_NOERROR) {
      MicLog("waveInStop: " + MmresultName(stop_mr));
    }
    const MMRESULT reset_mr = ::waveInReset(handle);
    if (reset_mr != MMSYSERR_NOERROR) {
      MicLog("waveInReset: " + MmresultName(reset_mr));
    }
    for (int i = 0; i < MicState::kBufferCount; ++i) {
      if ((mic_->headers[i].dwFlags & WHDR_PREPARED) != 0) {
        const MMRESULT unprep =
            ::waveInUnprepareHeader(handle, &mic_->headers[i], static_cast<UINT>(sizeof(WAVEHDR)));
        if (unprep != MMSYSERR_NOERROR) {
          MicLog("waveInUnprepareHeader[" + std::to_string(i) + "]: " + MmresultName(unprep));
        }
      }
      mic_->headers[i].dwFlags = 0;
      mic_->headers[i].dwBytesRecorded = 0;
    }
    mic_->wavein = nullptr;
    const MMRESULT close_mr = ::waveInClose(handle);
    if (close_mr != MMSYSERR_NOERROR) {
      MicLog("waveInClose: " + MmresultName(close_mr));
    }
  }
  if (mic_->event != nullptr) {
    ::CloseHandle(mic_->event);
    mic_->event = nullptr;
  }
  {
    std::lock_guard<std::mutex> lock(mic_->mutex);
    mic_->pending.clear();
  }
  mic_->flush_posted.store(false);
}

void DesktopNative::FlushMicPending() {
  if (mic_ == nullptr) return;
  // Keep the pending bytes until Dart attaches its EventChannel listener.
  if (!mic_sink_) return;
  std::vector<uint8_t> data;
  {
    std::lock_guard<std::mutex> lock(mic_->mutex);
    data.swap(mic_->pending);
    mic_->flush_posted.store(false);
  }
  if (!data.empty()) {
    mic_sink_->Success(flutter::EncodableValue(data));
  }
}

flutter::EncodableMap DesktopNative::MicDiagnostics() {
  flutter::EncodableMap map;
  const UINT count = ::waveInGetNumDevs();
  map[Ev("deviceCount")] = flutter::EncodableValue(static_cast<int32_t>(count));
  map[Ev("error")] = flutter::EncodableValue(mic_last_error_);
  map[Ev("mmresult")] = flutter::EncodableValue(static_cast<int32_t>(mic_last_mmresult_));
  map[Ev("mmresultName")] =
      flutter::EncodableValue(MmresultName(static_cast<MMRESULT>(mic_last_mmresult_)));
  map[Ev("hasHandle")] = flutter::EncodableValue(mic_ != nullptr && mic_->wavein != nullptr);
  return map;
}

// ---- v2.1.0: Windows startup (HKCU Run) ------------------------------------

bool DesktopNative::SetStartup(bool enabled) {
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                        0, nullptr, 0, KEY_SET_VALUE | KEY_QUERY_VALUE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS ||
      key == nullptr) {
    return false;
  }
  bool ok = false;
  if (enabled) {
    wchar_t exe[MAX_PATH * 4] = {0};
    const DWORD capacity = static_cast<DWORD>(sizeof(exe) / sizeof(exe[0]));
    const DWORD len = ::GetModuleFileNameW(nullptr, exe, capacity);
    if (len > 0 && len < capacity) {
      const std::wstring value = L"\"" + std::wstring(exe, len) + L"\"";
      const DWORD bytes = static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
      ok = ::RegSetValueExW(key, L"VoiceAccept", 0, REG_SZ,
                            reinterpret_cast<const BYTE*>(value.c_str()), bytes) == ERROR_SUCCESS;
    }
  } else {
    const LONG result = ::RegDeleteValueW(key, L"VoiceAccept");
    ok = (result == ERROR_SUCCESS || result == ERROR_FILE_NOT_FOUND);
  }
  ::RegCloseKey(key);
  return ok;
}

std::string DesktopNative::GetStartup() {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                      0, KEY_QUERY_VALUE, &key) != ERROR_SUCCESS ||
      key == nullptr) {
    return std::string();
  }
  wchar_t buf[1024] = {0};
  DWORD size = static_cast<DWORD>(sizeof(buf));
  DWORD type = 0;
  std::string out;
  if (::RegQueryValueExW(key, L"VoiceAccept", nullptr, &type, reinterpret_cast<BYTE*>(buf),
                         &size) == ERROR_SUCCESS &&
      (type == REG_SZ || type == REG_EXPAND_SZ)) {
    std::wstring value(buf, static_cast<size_t>(size / sizeof(wchar_t)));
    while (!value.empty() && value.back() == L'\0') value.pop_back();
    if (value.size() >= 2 && value.front() == L'"' && value.back() == L'"') {
      value = value.substr(1, value.size() - 2);
    }
    out = WideToUtf8(value);
  }
  ::RegCloseKey(key);
  return out;
}

// ---- v2.1.0: system tray icon + right-click menu ---------------------------

void DesktopNative::InitTray() {
  tray_ = std::make_unique<TrayState>();
  const HINSTANCE instance = ::GetModuleHandleW(nullptr);
  tray_->icon_idle = ::LoadIconW(instance, MAKEINTRESOURCEW(IDI_APP_ICON));
  tray_->icon_recording = CreateRecordingIcon(tray_->icon_idle);
  tray_->nid.cbSize = sizeof(NOTIFYICONDATAW);
  tray_->nid.hWnd = main_window_;
  tray_->nid.uID = 1;
  tray_->nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  tray_->nid.uCallbackMessage = kTrayCallbackMessage;
  tray_->nid.hIcon = tray_->icon_idle;
  const std::wstring tip = L"VoiceAccept — آماده";
  ::wcsncpy_s(tray_->nid.szTip, _countof(tray_->nid.szTip), tip.c_str(), _TRUNCATE);
  tray_->added = ::Shell_NotifyIconW(NIM_ADD, &tray_->nid) != FALSE;
}

void DesktopNative::DestroyTray() {
  if (tray_ == nullptr) return;
  if (tray_->added) {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_->nid);
    tray_->added = false;
  }
  if (tray_->icon_recording != nullptr) {
    ::DestroyIcon(tray_->icon_recording);
    tray_->icon_recording = nullptr;
  }
  tray_.reset();
}

void DesktopNative::UpdateTrayIcon() {
  if (tray_ == nullptr) return;
  const bool recording = tray_state_ == L"recording";
  HICON icon = recording && tray_->icon_recording != nullptr ? tray_->icon_recording : tray_->icon_idle;
  tray_->nid.hIcon = icon;
  const std::wstring tip = recording ? L"VoiceAccept — در حال ضبط" : L"VoiceAccept — آماده";
  ::wcsncpy_s(tray_->nid.szTip, _countof(tray_->nid.szTip), tip.c_str(), _TRUNCATE);
  if (tray_->added) {
    ::Shell_NotifyIconW(NIM_MODIFY, &tray_->nid);
  }
}

void DesktopNative::ShowTrayMenu() {
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) return;
  const bool recording = tray_state_ == L"recording";
  ::AppendMenuW(menu, static_cast<UINT>(MF_STRING), IDM_TRAY_TOGGLE,
                recording ? L"توقف ضبط" : L"شروع ضبط");
  ::AppendMenuW(menu, static_cast<UINT>(MF_STRING) | (last_text_.empty() ? static_cast<UINT>(MF_GRAYED) : 0u),
                IDM_TRAY_COPY, L"کپی آخرین متن");
  ::AppendMenuW(menu, static_cast<UINT>(MF_SEPARATOR), 0, nullptr);
  HMENU lang = ::CreatePopupMenu();
  if (lang != nullptr) {
    ::AppendMenuW(lang, static_cast<UINT>(MF_STRING) | (tray_language_ == L"auto" ? static_cast<UINT>(MF_CHECKED) : 0u),
                  IDM_TRAY_LANG_AUTO, L"خودکار");
    ::AppendMenuW(lang, static_cast<UINT>(MF_STRING) | (tray_language_ == L"persian" ? static_cast<UINT>(MF_CHECKED) : 0u),
                  IDM_TRAY_LANG_FA, L"فارسی");
    ::AppendMenuW(lang, static_cast<UINT>(MF_STRING) | (tray_language_ == L"english" ? static_cast<UINT>(MF_CHECKED) : 0u),
                  IDM_TRAY_LANG_EN, L"انگلیسی");
    ::AppendMenuW(menu, static_cast<UINT>(MF_POPUP), reinterpret_cast<UINT_PTR>(lang), L"تغییر زبان");
  }
  ::AppendMenuW(menu, static_cast<UINT>(MF_SEPARATOR), 0, nullptr);
  ::AppendMenuW(menu, static_cast<UINT>(MF_STRING), IDM_TRAY_OPEN, L"باز کردن");
  ::AppendMenuW(menu, static_cast<UINT>(MF_STRING), IDM_TRAY_SETTINGS, L"تنظیمات");
  ::AppendMenuW(menu, static_cast<UINT>(MF_SEPARATOR), 0, nullptr);
  ::AppendMenuW(menu, static_cast<UINT>(MF_STRING), IDM_TRAY_EXIT, L"خروج");
  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(main_window_);
  ::TrackPopupMenu(menu, static_cast<UINT>(TPM_RIGHTBUTTON | TPM_BOTTOMALIGN), pt.x, pt.y, 0,
                   main_window_, nullptr);
  ::PostMessageW(main_window_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
}

bool DesktopNative::HandleTrayCommand(int command_id) {
  switch (command_id) {
    case IDM_TRAY_TOGGLE:
      NotifyDart("onTrayToggle");
      return true;
    case IDM_TRAY_COPY:
      if (!last_text_.empty() && SetClipboardUnicode(main_window_, last_text_)) {
        NotifyDart("onTrayCopied");
      }
      return true;
    case IDM_TRAY_LANG_AUTO:
      tray_language_ = L"auto";
      NotifyDartArgs("onTrayLanguage", Ev("auto"));
      return true;
    case IDM_TRAY_LANG_FA:
      tray_language_ = L"persian";
      NotifyDartArgs("onTrayLanguage", Ev("persian"));
      return true;
    case IDM_TRAY_LANG_EN:
      tray_language_ = L"english";
      NotifyDartArgs("onTrayLanguage", Ev("english"));
      return true;
    case IDM_TRAY_OPEN:
      ShowMainWindow();
      return true;
    case IDM_TRAY_SETTINGS:
      ShowMainWindow();
      NotifyDart("onOpenSettings");
      return true;
    case IDM_TRAY_EXIT:
      if (main_window_ != nullptr) ::PostMessageW(main_window_, WM_CLOSE, 0, 0);
      return true;
    default:
      return false;
  }
}

void DesktopNative::ShowMainWindow() {
  if (main_window_ == nullptr) return;
  ::ShowWindow(main_window_, SW_SHOWNORMAL);
  ::ShowWindow(main_window_, SW_RESTORE);
  ::SetForegroundWindow(main_window_);
  ::BringWindowToTop(main_window_);
}

void DesktopNative::SetTrayState(const std::string& state) {
  tray_state_ = state == "recording" ? L"recording" : L"idle";
  UpdateTrayIcon();
}

void DesktopNative::SetTrayLanguage(const std::string& language) {
  if (language == "persian") {
    tray_language_ = L"persian";
  } else if (language == "english") {
    tray_language_ = L"english";
  } else {
    tray_language_ = L"auto";
  }
}

void DesktopNative::SetLastText(const std::string& text) {
  last_text_ = Utf8ToWide(text);
}

// ---- v2.1.0: Media Foundation decode worker thread -------------------------

void DesktopNative::LaunchDecode(
    const std::string& path,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto* args = new DecodeThreadArgs();
  args->hwnd = main_window_;
  args->alive = alive_;
  args->path = path;
  args->name = WideToUtf8(BaseNameWide(Utf8ToWide(path)));
  args->result = std::move(result);
  const uintptr_t handle = _beginthreadex(nullptr, 0, &DesktopNative::DecodeThreadProc, args, 0,
                                          nullptr);
  if (handle == 0) {
    auto res = std::move(args->result);
    delete args;
    if (res) res->Error("decode_thread_failed", "could not start decoder thread");
    return;
  }
  ::CloseHandle(reinterpret_cast<HANDLE>(handle));
}

unsigned __stdcall DesktopNative::DecodeThreadProc(void* param) {
  std::unique_ptr<DecodeThreadArgs> args(static_cast<DecodeThreadArgs*>(param));
  if (!args || !args->alive) return 0;
  MediaDecodeResult decoded = DecodeAudioFileWithMediaFoundation(args->path);
  if (!args->alive->load()) return 0;
  auto* post = new DecodePost();
  post->result = std::move(args->result);
  post->decoded = std::move(decoded);
  post->name = args->name;
  if (::PostMessageW(args->hwnd, kMsgDecodeDone, 0, reinterpret_cast<LPARAM>(post)) == FALSE) {
    delete post;
  }
  return 0;
}
