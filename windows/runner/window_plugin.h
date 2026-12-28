#ifndef RUNNER_WINDOW_PLUGIN_H_
#define RUNNER_WINDOW_PLUGIN_H_

#include <flutter/binary_messenger.h>
#include <flutter/flutter_view_controller.h>

#include <windows.h>

#include <optional>

// Coordinates are physical pixels. The window is shown cloaked and uncloaked on
// the engine's next frame, which only the runner hears. A second launch hands
// its link over in `WM_COPYDATA`, within one session and integrity level.
namespace window_plugin {

// Before the engine exists, and again on every conceal: Impeller presents
// into a hidden window, and DWM composes that as a white rectangle.
void CloakUntilRevealed(HWND window);

void Register(flutter::BinaryMessenger* messenger, HWND window,
              flutter::FlutterViewController* controller);

// Everything this does not answer goes on to the engine and the runner.
std::optional<LRESULT> HandleMessage(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);

void OnDpiChanged();

// Every `WM_SHOWWINDOW`, from before `Register` on. A show no reveal asked for
// is kept for Dart, with the program then in front.
void NoteShowWindow(WPARAM shown, LPARAM status);

// Posted to the window from any thread: the engine cannot draw again, and only
// a new process can.
constexpr UINT kRendererLost = WM_APP + 2;

// From any thread, before |kRendererLost| is posted: the loss Dart takes.
void NoteRendererLost();

// Called before the engine goes away: a reveal waiting for its frame is dropped
// rather than answered into a dead messenger.
void Unregister();

}  // namespace window_plugin

#endif  // RUNNER_WINDOW_PLUGIN_H_
