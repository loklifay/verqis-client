#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "win32_window.h"

class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The engine does not work this out from the window holding the view.
  void ReportViewVisible(bool visible);

  void WatchGraphicsDevice();

  // Refused while Terminal Services is still starting, early in a sign-in.
  // Asked again once it signals that it is up, or on a timer while that
  // signal cannot be waited for.
  void WatchSession();
  void StopWaitingForSession();

  // Also called by the destructor: a normal exit leaves the loop with the
  // window up, and the base destructor no longer reaches [OnDestroy].
  void TearDown();

  flutter::DartProject project_;

  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // [GetHandle] is already null by the time the window is torn down.
  HWND session_window_ = nullptr;
  HANDLE session_ready_ = nullptr;
  HANDLE session_wait_ = nullptr;
  // A ready event that is set while registration still fails would otherwise
  // be waited on and answered without end.
  int session_attempts_ = 0;
  HWND session_timer_window_ = nullptr;
  int session_retries_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
