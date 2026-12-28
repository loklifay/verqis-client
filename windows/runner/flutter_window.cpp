#include "flutter_window.h"

#include <wtsapi32.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "gpu_watch.h"
#include "hotkey_plugin.h"
#include "system_plugin.h"
#include "tray_plugin.h"
#include "window_plugin.h"

namespace {

constexpr UINT kSessionReady = WM_APP + 3;
constexpr int kSessionAttempts = 3;
// window_plugin's reveal timer on the same window is 1.
constexpr UINT_PTR kSessionRetryTimer = 2;
constexpr UINT kSessionRetryMillis = 5000;
constexpr int kSessionRetries = 12;

void CALLBACK OnSessionReady(PVOID window, BOOLEAN) {
  PostMessageW(static_cast<HWND>(window), kSessionReady, 0, 0);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() { TearDown(); }

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  window_plugin::CloakUntilRevealed(GetHandle());
  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  system_plugin::Register(flutter_controller_->engine()->messenger(),
                          GetHandle());
  hotkey_plugin::Register(flutter_controller_->engine()->messenger());
  window_plugin::Register(flutter_controller_->engine()->messenger(),
                          GetHandle(), flutter_controller_.get());
  tray_plugin::Register(flutter_controller_->engine()->messenger());
  WatchGraphicsDevice();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  WatchSession();
  // Another program may have shown the window before the controller existed.
  ReportViewVisible(IsWindowVisible(GetHandle()) != FALSE);

  return true;
}

void FlutterWindow::OnDestroy() {
  TearDown();
  Win32Window::OnDestroy();
}

void FlutterWindow::TearDown() {
  StopWaitingForSession();
  if (session_window_ != nullptr) {
    WTSUnRegisterSessionNotification(session_window_);
    session_window_ = nullptr;
  }
  if (!flutter_controller_) return;
  gpu_watch::Stop();
  // Before the engine: an answer posted to a gone messenger has nowhere to go.
  system_plugin::Unregister();
  hotkey_plugin::Unregister();
  window_plugin::Unregister();
  tray_plugin::Unregister();
  flutter_controller_ = nullptr;
}

void FlutterWindow::WatchGraphicsDevice() {
  flutter::FlutterEngine* engine = flutter_controller_->engine();
  IDXGIAdapter* adapter = nullptr;
  if (!engine->GetGraphicsAdapter(&adapter)) return;
  // A posted message, not an engine task: the engine re-ran a freed task on recovery.
  gpu_watch::Start(adapter, [window = GetHandle(), noted = false]() mutable {
    if (!noted) {
      window_plugin::NoteRendererLost();
      noted = true;
    }
    return PostMessageW(window, window_plugin::kRendererLost, 0, 0) != FALSE;
  });
  adapter->Release();
}

void FlutterWindow::WatchSession() {
  const HWND window = GetHandle();
  if (session_window_ != nullptr || window == nullptr) return;
  if (WTSRegisterSessionNotification(window, NOTIFY_FOR_THIS_SESSION)) {
    session_window_ = window;
    return;
  }
  if (GetLastError() != RPC_S_INVALID_BINDING) return;
  session_ready_ =
      OpenEventW(SYNCHRONIZE, FALSE, L"Global\\TermSrvReadyEvent");
  if (session_ready_ != nullptr &&
      RegisterWaitForSingleObject(&session_wait_, session_ready_,
                                  OnSessionReady, window, INFINITE,
                                  WT_EXECUTEONLYONCE)) {
    return;
  }
  session_wait_ = nullptr;
  StopWaitingForSession();
  // The event may not exist yet this early, and nothing else would ask again.
  if (session_retries_ < kSessionRetries &&
      SetTimer(window, kSessionRetryTimer, kSessionRetryMillis, nullptr) != 0) {
    ++session_retries_;
    session_timer_window_ = window;
  }
}

void FlutterWindow::StopWaitingForSession() {
  // Waits for a callback under way, so none posts to a window being destroyed.
  if (session_wait_ != nullptr) {
    UnregisterWaitEx(session_wait_, INVALID_HANDLE_VALUE);
    session_wait_ = nullptr;
  }
  if (session_ready_ != nullptr) {
    CloseHandle(session_ready_);
    session_ready_ = nullptr;
  }
  if (session_timer_window_ != nullptr) {
    KillTimer(session_timer_window_, kSessionRetryTimer);
    session_timer_window_ = nullptr;
  }
}

void FlutterWindow::ReportViewVisible(bool visible) {
  flutter_controller_->engine()->ProcessExternalWindowMessage(
      flutter_controller_->view()->GetNativeWindow(), WM_SHOWWINDOW,
      visible ? TRUE : FALSE, 0);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kSessionReady) {
    StopWaitingForSession();
    if (++session_attempts_ <= kSessionAttempts) WatchSession();
    return 0;
  }
  if (message == WM_TIMER && wparam == kSessionRetryTimer) {
    StopWaitingForSession();
    WatchSession();
    return 0;
  }
  if (message == WM_SHOWWINDOW) window_plugin::NoteShowWindow(wparam, lparam);
  if (std::optional<LRESULT> handled =
          window_plugin::HandleMessage(hwnd, message, wparam, lparam)) {
    return *handled;
  }
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;

    // The engine counts a sized view as shown, so a tray-hidden window keeps drawing.
    case WM_SHOWWINDOW:
      if (flutter_controller_) {
        ReportViewVisible(wparam != FALSE);
      }
      break;

    case WM_SIZE: {
      const LRESULT result =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      if (flutter_controller_ && !IsWindowVisible(hwnd)) {
        ReportViewVisible(false);
      }
      return result;
    }

    // A frame the compositor lost here is not redrawn until something asks.
    case WM_POWERBROADCAST:
      if ((wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND) &&
          flutter_controller_) {
        flutter_controller_->ForceRedraw();
      }
      break;
    case WM_WTSSESSION_CHANGE:
      if (wparam == WTS_SESSION_UNLOCK && flutter_controller_) {
        flutter_controller_->ForceRedraw();
      }
      break;
    case WM_DPICHANGED:
      window_plugin::OnDpiChanged();
      break;
    case WM_DISPLAYCHANGE:
      if (flutter_controller_) {
        flutter_controller_->ForceRedraw();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
