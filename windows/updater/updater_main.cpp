// VoiceAccept v2.0.1 — native Windows updater helper (voiceaccept_updater.exe).
//
// Built alongside voiceaccept.exe by windows/runner/CMakeLists.txt and shipped
// in the same folder. It is a plain Win32 console-less executable: no
// PowerShell, no .bat/.cmd, no shell — the Dart updater launches it detached
// after the ZIP passed SHA-256 verification:
//
//   voiceaccept_updater.exe --pid <pid> --source <stagedDir> --target <installDir>
//
// Steps:
//   1. Wait for the running VoiceAccept process (<pid>) to exit.
//   2. Copy every file from <stagedDir> over <installDir> (per-file temp copy
//      + atomic replace, retries while a DLL handle is still closing).
//   3. Launch <installDir>\voiceaccept.exe again.
// On failure it writes voiceaccept_update_error.log next to the install dir and
// exits with a non-zero code; the previous files are left in place where the
// copy could not complete.
#include <windows.h>
#include <shellapi.h>

#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

namespace {

std::wstring ArgsValue(const std::vector<std::wstring>& args, const wchar_t* flag) {
  for (size_t i = 0; i + 1 < args.size(); ++i) {
    if (args[i] == flag) return args[i + 1];
  }
  return std::wstring();
}

void WriteErrorLog(const std::wstring& dir, const std::wstring& message) {
  const std::wstring path = dir + L"\\voiceaccept_update_error.log";
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_WRITE, FILE_SHARE_READ, nullptr, CREATE_ALWAYS,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  const int needed = ::WideCharToMultiByte(CP_UTF8, 0, message.data(), static_cast<int>(message.size()),
                                           nullptr, 0, nullptr, nullptr);
  if (needed > 0) {
    std::string utf8(static_cast<size_t>(needed), '\0');
    ::WideCharToMultiByte(CP_UTF8, 0, message.data(), static_cast<int>(message.size()), utf8.data(),
                          needed, nullptr, nullptr);
    DWORD written = 0;
    ::WriteFile(file, utf8.data(), static_cast<DWORD>(utf8.size()), &written, nullptr);
  }
  ::CloseHandle(file);
}

bool CopyFileWithRetry(const std::wstring& source, const std::wstring& dest) {
  const std::wstring temp = dest + L".voiceaccept_new";
  bool copied = false;
  for (int attempt = 0; attempt < 40 && !copied; ++attempt) {
    if (::CopyFileW(source.c_str(), temp.c_str(), FALSE) != FALSE) {
      copied = true;
      break;
    }
    ::Sleep(250);
  }
  if (!copied) return false;
  bool replaced = false;
  for (int attempt = 0; attempt < 40 && !replaced; ++attempt) {
    if (::MoveFileExW(temp.c_str(), dest.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) != FALSE) {
      replaced = true;
      break;
    }
    ::Sleep(250);
  }
  if (!replaced) {
    ::DeleteFileW(temp.c_str());
    return false;
  }
  return true;
}

bool CopyTree(const std::wstring& sourceDir, const std::wstring& destDir, std::wstring* error) {
  ::CreateDirectoryW(destDir.c_str(), nullptr);
  WIN32_FIND_DATAW data{};
  const std::wstring pattern = sourceDir + L"\\*";
  HANDLE find = ::FindFirstFileW(pattern.c_str(), &data);
  if (find == INVALID_HANDLE_VALUE) {
    *error = L"cannot enumerate " + sourceDir;
    return false;
  }
  bool ok = true;
  do {
    const std::wstring name = data.cFileName;
    if (name == L"." || name == L"..") continue;
    const std::wstring sourcePath = sourceDir + L"\\" + name;
    const std::wstring destPath = destDir + L"\\" + name;
    if ((data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
      if (!CopyTree(sourcePath, destPath, error)) {
        ok = false;
        break;
      }
    } else {
      if (!CopyFileWithRetry(sourcePath, destPath)) {
        *error = L"copy failed: " + sourcePath + L" -> " + destPath;
        ok = false;
        break;
      }
    }
  } while (::FindNextFileW(find, &data) != FALSE);
  ::FindClose(find);
  return ok;
}

bool LaunchTarget(const std::wstring& targetDir, const std::wstring& exePath) {
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  std::wstring command = L"\"" + exePath + L"\"";
  std::vector<wchar_t> mutableCommand(command.begin(), command.end());
  mutableCommand.push_back(L'\0');
  const BOOL ok = ::CreateProcessW(exePath.c_str(), mutableCommand.data(), nullptr, nullptr, FALSE, 0,
                                   nullptr, targetDir.c_str(), &si, &pi);
  if (ok == FALSE) return false;
  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  return true;
}

}  // namespace

int WINAPI wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev, _In_ wchar_t* command_line,
                    _In_ int show_command) {
  (void)instance;
  (void)prev;
  (void)command_line;
  (void)show_command;
  int argc = 0;
  LPWSTR* argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) return 2;
  std::vector<std::wstring> args;
  args.reserve(static_cast<size_t>(argc));
  for (int i = 0; i < argc; ++i) {
    args.push_back(argv[i] != nullptr ? std::wstring(argv[i]) : std::wstring());
  }
  ::LocalFree(argv);

  const std::wstring pidText = ArgsValue(args, L"--pid");
  const std::wstring source = ArgsValue(args, L"--source");
  const std::wstring target = ArgsValue(args, L"--target");
  if (source.empty() || target.empty()) return 2;

  if (!pidText.empty()) {
    const DWORD pidValue = static_cast<DWORD>(_wtoi(pidText.c_str()));
    if (pidValue != 0) {
      HANDLE proc = ::OpenProcess(SYNCHRONIZE, FALSE, pidValue);
      if (proc != nullptr) {
        ::WaitForSingleObject(proc, 120000);
        ::CloseHandle(proc);
      }
    }
  }
  // Give the exited process a moment to release file handles.
  ::Sleep(600);

  std::wstring error;
  if (!CopyTree(source, target, &error)) {
    WriteErrorLog(target, L"VoiceAccept update failed: " + error);
    return 1;
  }
  const std::wstring exe = target + L"\\voiceaccept.exe";
  if (::GetFileAttributesW(exe.c_str()) == INVALID_FILE_ATTRIBUTES) {
    WriteErrorLog(target, L"VoiceAccept update failed: voiceaccept.exe missing after copy");
    return 3;
  }
  if (!LaunchTarget(target, exe)) {
    WriteErrorLog(target, L"VoiceAccept update failed: relaunch failed");
    return 4;
  }
  return 0;
}
