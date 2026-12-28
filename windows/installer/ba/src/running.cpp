#include "running.h"

#include <tlhelp32.h>

namespace verqis::setup {

namespace {

constexpr DWORD kAskedWait = 3000;
constexpr DWORD kEndedWait = 5000;

struct CloseHandleOnExit {
  void operator()(HANDLE handle) const { ::CloseHandle(handle); }
};
using Handle = std::unique_ptr<void, CloseHandleOnExit>;

bool Same(std::wstring_view left, std::wstring_view right) {
  return ::CompareStringOrdinal(left.data(), static_cast<int>(left.size()), right.data(),
                                static_cast<int>(right.size()), TRUE) == CSTR_EQUAL;
}

std::wstring ImageOf(HANDLE process) {
  std::wstring path(32768, L'\0');
  DWORD length = static_cast<DWORD>(path.size());
  if (!::QueryFullProcessImageNameW(process, 0, path.data(), &length)) {
    return {};
  }
  path.resize(length);
  return path;
}

/// Held open, so a process number cannot pass to another program meanwhile.
std::vector<Handle> RunningCopies(const std::wstring& executable) {
  std::vector<Handle> copies;
  DWORD session = 0;
  const HANDLE listed = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (listed == INVALID_HANDLE_VALUE ||
      !::ProcessIdToSessionId(::GetCurrentProcessId(), &session)) {
    BalLogError(HRESULT_FROM_WIN32(::GetLastError()), "Failed to list the running programs.");
    return copies;
  }
  const Handle snapshot(listed);
  const std::wstring name = executable.substr(executable.find_last_of(L'\\') + 1);
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  for (BOOL more = ::Process32FirstW(listed, &entry); more; more = ::Process32NextW(listed, &entry)) {
    DWORD itsSession = 0;
    if (!Same(entry.szExeFile, name) ||
        !::ProcessIdToSessionId(entry.th32ProcessID, &itsSession) || itsSession != session) {
      continue;
    }
    Handle process(::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE | SYNCHRONIZE,
                                 FALSE, entry.th32ProcessID));
    if (!process) {
      BalLogError(HRESULT_FROM_WIN32(::GetLastError()), "Failed to open a running %ls.", name.c_str());
      continue;
    }
    if (Same(ImageOf(process.get()), executable)) {
      copies.push_back(std::move(process));
    }
  }
  return copies;
}

BOOL CALLBACK AskWindow(HWND hwnd, LPARAM process) {
  DWORD owner = 0;
  ::GetWindowThreadProcessId(hwnd, &owner);
  if (owner == static_cast<DWORD>(process)) {
    ::PostMessageW(hwnd, WM_ENDSESSION, TRUE, ENDSESSION_CLOSEAPP);
  }
  return TRUE;
}

}  // namespace

bool CloseRunning(const std::wstring& executable) {
  const std::vector<Handle> copies = RunningCopies(executable);
  for (const Handle& copy : copies) {
    ::EnumWindows(AskWindow, static_cast<LPARAM>(::GetProcessId(copy.get())));
  }
  bool closed = false;
  const ULONGLONG deadline = ::GetTickCount64() + kAskedWait;
  for (const Handle& copy : copies) {
    const ULONGLONG now = ::GetTickCount64();
    const DWORD left = now < deadline ? static_cast<DWORD>(deadline - now) : 0;
    bool ended = ::WaitForSingleObject(copy.get(), left) == WAIT_OBJECT_0;
    // A build that does not know the message, or a hung window.
    if (!ended && ::TerminateProcess(copy.get(), 0)) {
      ended = ::WaitForSingleObject(copy.get(), kEndedWait) == WAIT_OBJECT_0;
      BalLog(BOOTSTRAPPER_LOG_LEVEL_STANDARD, "The running application was ended without its answer.");
    } else if (ended) {
      BalLog(BOOTSTRAPPER_LOG_LEVEL_STANDARD, "The running application left when asked.");
    } else {
      BalLogError(HRESULT_FROM_WIN32(::GetLastError()), "Failed to end the running application.");
    }
    closed = closed || ended;
  }
  return closed;
}

}  // namespace verqis::setup
