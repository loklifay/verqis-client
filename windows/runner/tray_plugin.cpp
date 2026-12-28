#include "tray_plugin.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>

#include "channel_arguments.h"
#include "message_window.h"
#include "utils.h"

namespace tray_plugin {
namespace {

using flutter::EncodableValue;

constexpr wchar_t kWindowClass[] = L"VerqisTrayIcon";
constexpr UINT kIconId = 1;
constexpr UINT kIconMessage = WM_APP + 1;
constexpr UINT_PTR kRetryTimer = 1;
constexpr UINT kRetryDelayMs = 2000;
constexpr int kRetryLimit = 10;

std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;

// The notification area draws its icons at the primary monitor's scale.
int IconSize() {
  const HWND taskbar = FindWindowW(L"Shell_TrayWnd", nullptr);
  const HMONITOR monitor =
      taskbar != nullptr
          ? MonitorFromWindow(taskbar, MONITOR_DEFAULTTOPRIMARY)
          : MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  return GetSystemMetricsForDpi(SM_CXSMICON,
                                FlutterDesktopGetDpiForMonitor(monitor));
}

class Tray {
 public:
  Tray() {
    taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
    window_ = message_window::Create(kWindowClass, this, nullptr, WS_POPUP,
                                     WS_EX_TOOLWINDOW);
    // Lets an elevated process hear a restarted Explorer.
    if (window_ != nullptr) {
      ChangeWindowMessageFilterEx(window_, taskbar_created_, MSGFLT_ALLOW,
                                  nullptr);
    }
  }

  ~Tray() {
    Remove();
    if (icon_ != nullptr) DestroyIcon(icon_);
    if (window_ != nullptr) DestroyWindow(window_);
  }

  bool Show(std::wstring path, std::wstring tooltip) {
    path_ = std::move(path);
    tooltip_ = std::move(tooltip);
    retries_ = 0;
    available_ = Refresh();
    return available_;
  }

  // Clearing the path stops a restarted Explorer or a queued timer re-adding the icon.
  void Remove() {
    StopRetrying();
    path_.clear();
    if (!added_) return;
    NOTIFYICONDATAW data = Identity();
    Shell_NotifyIconW(NIM_DELETE, &data);
    added_ = false;
    versioned_ = false;
  }

  std::optional<LRESULT> OnMessage(HWND, UINT message, WPARAM wparam,
                                   LPARAM lparam) {
    if (message == taskbar_created_) {
      added_ = false;
      versioned_ = false;
      retries_ = 0;
      Settle(Refresh());
      return 0;
    }
    switch (message) {
      case WM_TIMER:
        if (wparam != kRetryTimer) break;
        KillTimer(window_, kRetryTimer);
        retrying_ = false;
        if (!path_.empty()) Settle(Refresh());
        return 0;
      case kIconMessage:
        OnIcon(LOWORD(lparam));
        return 0;
      case WM_DPICHANGED:
      case WM_DISPLAYCHANGE:
      case WM_SETTINGCHANGE:
        if (added_) Settle(Refresh());
        break;
    }
    return std::nullopt;
  }

  // Windows draws it as a toast of the icon. Without an icon there is nothing to come out of.
  bool Notify(const std::wstring& title, const std::wstring& text) {
    if (!added_) return false;
    NOTIFYICONDATAW data = Identity();
    data.uFlags = NIF_INFO;
    data.dwInfoFlags = NIIF_USER | NIIF_RESPECT_QUIET_TIME;
    data.hBalloonIcon = icon_;
    wcsncpy_s(data.szInfoTitle, title.c_str(), _TRUNCATE);
    wcsncpy_s(data.szInfo, text.c_str(), _TRUNCATE);
    return Shell_NotifyIconW(NIM_MODIFY, &data) != FALSE;
  }

 private:
  NOTIFYICONDATAW Identity() const {
    NOTIFYICONDATAW data = {};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = kIconId;
    return data;
  }

  // Shown means added and switched to `NOTIFYICON_VERSION_4`. A refusal is retried.
  bool Refresh() {
    if (window_ == nullptr || path_.empty()) return false;
    const int size = IconSize();
    HICON previous = nullptr;
    if (icon_ == nullptr || size != icon_size_ || path_ != icon_path_) {
      auto* icon = static_cast<HICON>(LoadImageW(
          nullptr, path_.c_str(), IMAGE_ICON, size, size, LR_LOADFROMFILE));
      if (icon == nullptr) return false;
      previous = icon_;
      icon_ = icon;
      icon_size_ = size;
      icon_path_ = path_;
    }

    NOTIFYICONDATAW data = Identity();
    data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
    data.uCallbackMessage = kIconMessage;
    data.hIcon = icon_;
    wcsncpy_s(data.szTip, tooltip_.c_str(), _TRUNCATE);
    bool shown = added_ && Shell_NotifyIconW(NIM_MODIFY, &data);
    if (!shown && Shell_NotifyIconW(NIM_ADD, &data)) {
      added_ = true;
      shown = true;
      versioned_ = false;
    } else if (!shown && Shell_NotifyIconW(NIM_MODIFY, &data)) {
      // An add that timed out may still have gone in.
      added_ = true;
      shown = true;
    }
    if (shown && !versioned_) {
      NOTIFYICONDATAW version = Identity();
      version.uVersion = NOTIFYICON_VERSION_4;
      versioned_ = Shell_NotifyIconW(NIM_SETVERSION, &version);
    }
    if (previous != nullptr) DestroyIcon(previous);
    const bool ready = shown && versioned_;
    if (ready) {
      StopRetrying();
    } else if (retries_ < kRetryLimit) {
      retries_++;
      retrying_ = SetTimer(window_, kRetryTimer, kRetryDelayMs, nullptr) != 0;
    }
    return ready;
  }

  void StopRetrying() {
    retries_ = 0;
    retrying_ = false;
    if (window_ != nullptr) KillTimer(window_, kRetryTimer);
  }

  // Reports an icon the shell dropped or restored, which Dart cannot see itself.
  void Settle(bool ready) {
    if (path_.empty() || (!ready && retrying_) || ready == available_) return;
    available_ = ready;
    if (g_channel == nullptr) return;
    g_channel->InvokeMethod(
        "available", std::make_unique<EncodableValue>(EncodableValue(ready)));
  }

  void Press(const char* kind) {
    if (g_channel == nullptr) return;
    g_channel->InvokeMethod(
        "pressed", std::make_unique<EncodableValue>(EncodableValue(kind)));
  }

  // `NOTIFYICON_VERSION_4` events: `NIN_SELECT`, `NIN_KEYSELECT`, `WM_CONTEXTMENU`.
  void OnIcon(UINT event) {
    switch (event) {
      case NIN_SELECT:
      case NIN_KEYSELECT:
        Press("click");
        break;
      case WM_CONTEXTMENU:
        Press("menu");
        break;
    }
  }

  HWND window_ = nullptr;
  UINT taskbar_created_ = 0;
  bool added_ = false;
  bool versioned_ = false;
  bool retrying_ = false;
  // What Dart was last told, by `show` or by [Settle].
  bool available_ = false;
  int retries_ = 0;
  std::wstring path_;
  std::wstring tooltip_;
  HICON icon_ = nullptr;
  int icon_size_ = 0;
  std::wstring icon_path_;
};

std::unique_ptr<Tray> g_tray;

void OnMethod(const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  if (g_tray == nullptr) {
    result->Success(EncodableValue(false));
    return;
  }
  if (call.method_name() == "show") {
    const auto& arguments = channel_arguments::Of(call.arguments());
    result->Success(EncodableValue(g_tray->Show(
        Utf16FromUtf8(channel_arguments::Text(arguments, "icon")),
        Utf16FromUtf8(channel_arguments::Text(arguments, "tooltip")))));
    return;
  }
  if (call.method_name() == "notify") {
    const auto& arguments = channel_arguments::Of(call.arguments());
    result->Success(EncodableValue(g_tray->Notify(
        Utf16FromUtf8(channel_arguments::Text(arguments, "title")),
        Utf16FromUtf8(channel_arguments::Text(arguments, "text")))));
    return;
  }
  if (call.method_name() == "remove") {
    g_tray->Remove();
    result->Success(EncodableValue(true));
    return;
  }
  result->NotImplemented();
}

}  // namespace

void Register(flutter::BinaryMessenger* messenger) {
  g_tray = std::make_unique<Tray>();
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "io.verqis.client/tray",
      &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        OnMethod(call, std::move(result));
      });
}

void Unregister() {
  g_channel = nullptr;
  g_tray = nullptr;
}

}  // namespace tray_plugin
