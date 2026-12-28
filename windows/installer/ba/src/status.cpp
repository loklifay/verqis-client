#include "status.h"

#include <windows.h>

#include <algorithm>

namespace verqis::setup {

namespace {

struct ActionStatus {
  std::wstring_view action;
  std::wstring_view installing;
  std::wstring_view removing;
};

constexpr ActionStatus kStatuses[] = {
    {L"RemoveExistingProducts", L"StatusPrevious", L"StatusPrevious"},
    {L"StopServices", L"StatusStopService", L"StatusStopService"},
    {L"RemovePreviousService", L"StatusStopService", L"StatusStopService"},
    {L"DeleteServices", L"StatusStopService", L"StatusRemoveService"},
    {L"RemoveFiles", L"StatusFiles", L"StatusRemoveFiles"},
    {L"InstallFiles", L"StatusFiles", L"StatusFiles"},
    {L"InstallServices", L"StatusService", L"StatusService"},
    {L"StartServices", L"StatusStartService", L"StatusStartService"},
    {L"CreateShortcuts", L"StatusShortcuts", L"StatusShortcuts"},
    {L"RemoveShortcuts", L"StatusShortcuts", L"StatusRemoveFiles"},
    {L"RemoveServiceLeftovers", L"StatusRemoveService", L"StatusRemoveService"},
    {L"RemoveUserData", L"StatusRemoveData", L"StatusRemoveData"},
    {L"InstallFinalize", L"StatusFinishing", L"StatusFinishing"},
};

bool IsActionCharacter(wchar_t c) {
  return (c >= L'A' && c <= L'Z') || (c >= L'a' && c <= L'z') ||
         (c >= L'0' && c <= L'9') || c == L'_' || c == L'.';
}

}  // namespace

std::wstring_view StatusForAction(std::wstring_view action, bool removing) {
  for (const auto& status : kStatuses) {
    if (status.action == action) {
      return removing ? status.removing : status.installing;
    }
  }
  return {};
}

std::wstring_view ActionName(std::wstring_view message, const wchar_t* firstField) {
  if (firstField && *firstField) {
    return std::wstring_view(firstField);
  }
  const size_t time = message.find(L':');
  if (time == std::wstring_view::npos) {
    return {};
  }
  size_t start = message.find(L": ", time + 1);
  while (start != std::wstring_view::npos && start + 2 < message.size() &&
         !IsActionCharacter(message[start + 2])) {
    start = message.find(L": ", start + 1);
  }
  if (start == std::wstring_view::npos) {
    return {};
  }
  start += 2;
  size_t end = start;
  while (end < message.size() && IsActionCharacter(message[end]) && message[end] != L'.') {
    ++end;
  }
  return message.substr(start, end - start);
}

int CombinedProgress(int cachePercent, int executePercent) {
  constexpr int kCacheShare = 20;
  const int cache = std::clamp(cachePercent, 0, 100);
  const int execute = std::clamp(executePercent, 0, 100);
  return cache * kCacheShare / 100 + execute * (100 - kCacheShare) / 100;
}

float CreepingProgress(int real, double silentSeconds) {
  constexpr double kGrace = 1.5;
  constexpr double kPace = 30;
  constexpr int kReach = 25;
  constexpr int kCeiling = 99;
  const int value = std::clamp(real, 0, 100);
  const int ceiling = std::max(value, std::min(value + kReach, kCeiling));
  const double silent = std::max(0.0, silentSeconds - kGrace);
  return static_cast<float>(value + (ceiling - value) * silent / (silent + kPace));
}

unsigned long ExitCode(long result, bool restartInitiated, bool restartRequired) {
  const bool succeeded = result >= 0;
  if (restartInitiated) {
    return succeeded ? ERROR_SUCCESS_REBOOT_INITIATED : ERROR_FAIL_REBOOT_INITIATED;
  }
  if (restartRequired) {
    return succeeded ? ERROR_SUCCESS_REBOOT_REQUIRED : ERROR_FAIL_REBOOT_REQUIRED;
  }
  if (!succeeded && HRESULT_FACILITY(result) == FACILITY_WIN32) {
    return HRESULT_CODE(result);
  }
  return static_cast<unsigned long>(result);
}

}  // namespace verqis::setup
