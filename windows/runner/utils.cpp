#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <csignal>
#include <cstdio>
#include <iostream>
#include <string>

namespace {

std::wstring StartupLogFilePath() {
  wchar_t appdata[MAX_PATH] = {0};
  DWORD len = ::GetEnvironmentVariableW(L"APPDATA", appdata, MAX_PATH);
  std::wstring base;
  if (len > 0 && len < MAX_PATH) {
    base.assign(appdata, len);
  } else {
    wchar_t profile[MAX_PATH] = {0};
    DWORD plen = ::GetEnvironmentVariableW(L"USERPROFILE", profile, MAX_PATH);
    if (plen > 0 && plen < MAX_PATH) {
      base.assign(profile, plen);
      base += L"\\AppData\\Roaming";
    } else {
      return std::wstring();
    }
  }
  std::wstring dir = base + L"\\VoiceAccept";
  ::CreateDirectoryW(dir.c_str(), nullptr);
  return dir + L"\\startup.log";
}

// v2.0.3: native crash logger. Writes the exception code and faulting address
// to startup.log so a native crash (access violation, illegal instruction from
// an AVX2 instruction on a non-AVX CPU, stack overflow, …) leaves a clear
// trace instead of silently making the window never appear.
LONG WINAPI VoiceAcceptUnhandledExceptionFilter(EXCEPTION_POINTERS* info) {
  char buffer[320];
  DWORD code = 0;
  ULONG_PTR address = 0;
  if (info != nullptr && info->ExceptionRecord != nullptr) {
    code = info->ExceptionRecord->ExceptionCode;
    address = reinterpret_cast<ULONG_PTR>(info->ExceptionRecord->ExceptionAddress);
  }
  snprintf(buffer, sizeof(buffer),
           "CRASH: unhandled native exception code=0x%08lX at address=0x%llX "
           "(0xC0000005 access violation, 0xC000001D illegal instruction, 0xC00000FD stack overflow)",
           static_cast<unsigned long>(code), static_cast<unsigned long long>(address));
  StartupLogAppend(buffer);
  return EXCEPTION_EXECUTE_HANDLER;
}

void NativeSignalHandler(int sig) {
  char buffer[160];
  snprintf(buffer, sizeof(buffer),
           "CRASH: native signal %d received (SIGILL=4, SIGFPE=8, SIGSEGV=11, SIGABRT=22)", sig);
  StartupLogAppend(buffer);
  ::TerminateProcess(::GetCurrentProcess(), 3);
}

}  // namespace

void InstallCrashHandler() {
  ::SetUnhandledExceptionFilter(VoiceAcceptUnhandledExceptionFilter);
  std::signal(SIGSEGV, NativeSignalHandler);
  std::signal(SIGILL, NativeSignalHandler);
  std::signal(SIGABRT, NativeSignalHandler);
  std::signal(SIGFPE, NativeSignalHandler);
  StartupLogAppend("wWinMain: crash handler installed (SetUnhandledExceptionFilter + CRT signals)");
}

void StartupLogAppend(const char* message) {
  try {
    std::wstring path = StartupLogFilePath();
    if (path.empty()) return;
    HANDLE file = ::CreateFileW(path.c_str(), FILE_APPEND_DATA,
                                FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return;
    SYSTEMTIME now;
    ::GetLocalTime(&now);
    char header[96];
    int header_len = snprintf(
        header, sizeof(header), "[%04d-%02d-%02d %02d:%02d:%02d.%03d] native(pid %lu): ",
        static_cast<int>(now.wYear), static_cast<int>(now.wMonth), static_cast<int>(now.wDay),
        static_cast<int>(now.wHour), static_cast<int>(now.wMinute), static_cast<int>(now.wSecond),
        static_cast<int>(now.wMilliseconds), static_cast<unsigned long>(::GetCurrentProcessId()));
    std::string line;
    if (header_len > 0) line.append(header, static_cast<size_t>(header_len));
    line.append(message != nullptr ? message : "");
    line.append("\r\n");
    DWORD written = 0;
    ::WriteFile(file, line.data(), static_cast<DWORD>(line.size()), &written, nullptr);
    ::CloseHandle(file);
  } catch (...) {
    // Logging must never break startup.
  }
}

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::vector<std::string> GetCommandLineArguments() {
  // Convert the UTF-16 command line arguments to UTF-8 for the Engine to use.
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;

  // Skip the first argument as it's the binary name.
  for (int i = 1; i < argc; i++) {
    command_line_arguments.push_back(Utf8FromUtf16(argv[i]));
  }

  ::LocalFree(argv);

  return command_line_arguments;
}

std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) {
    return std::string();
  }
  // First, find the length of the string with a safe upper bound (CWE-126).
  // UNICODE_STRING_MAX_CHARS (32767) is the maximum length of a UNICODE_STRING.
  int input_length = static_cast<int>(wcsnlen(utf16_string, UNICODE_STRING_MAX_CHARS));
  // Now use that bounded length to determine the required buffer size.
  // When an explicit length is passed, WideCharToMultiByte does not include
  // the null terminator in its returned size.
  int target_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, nullptr, 0, nullptr, nullptr);
  std::string utf8_string;
  if (target_length == 0 || static_cast<size_t>(target_length) > utf8_string.max_size()) {
    return utf8_string;
  }
  utf8_string.resize(target_length);
  int converted_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, utf8_string.data(), target_length, nullptr, nullptr);
  if (converted_length == 0) {
    return std::string();
  }
  return utf8_string;
}
