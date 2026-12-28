#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>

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
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;

  for (int i = 1; i < argc; i++) {
    command_line_arguments.push_back(Utf8FromUtf16(argv[i]));
  }

  ::LocalFree(argv);

  return command_line_arguments;
}

std::string Utf8FromUtf16(std::wstring_view utf16_string) {
  if (utf16_string.empty()) return {};
  const int input_length = static_cast<int>(utf16_string.size());
  const int size =
      ::WideCharToMultiByte(CP_UTF8, 0, utf16_string.data(), input_length,
                            nullptr, 0, nullptr, nullptr);
  if (size == 0) return {};
  std::string result(static_cast<size_t>(size), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, utf16_string.data(), input_length,
                        result.data(), size, nullptr, nullptr);
  return result;
}

std::wstring Utf16FromUtf8(const std::string& utf8_string) {
  if (utf8_string.empty()) return {};
  const int size = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8_string.data(), static_cast<int>(utf8_string.size()),
      nullptr, 0);
  std::wstring result(static_cast<size_t>(size), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8_string.data(),
                        static_cast<int>(utf8_string.size()), result.data(),
                        size);
  return result;
}

unsigned long WindowsBuild() {
  using Query = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
  const HMODULE library = ::GetModuleHandleW(L"ntdll.dll");
  if (library == nullptr) return 0;
  const auto query =
      reinterpret_cast<Query>(::GetProcAddress(library, "RtlGetVersion"));
  if (query == nullptr) return 0;
  RTL_OSVERSIONINFOW version = {};
  version.dwOSVersionInfoSize = sizeof(version);
  if (query(&version) != 0) return 0;
  return version.dwBuildNumber;
}
