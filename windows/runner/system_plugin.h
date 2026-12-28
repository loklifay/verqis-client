#ifndef RUNNER_SYSTEM_PLUGIN_H_
#define RUNNER_SYSTEM_PLUGIN_H_

#include <flutter/binary_messenger.h>

#include <windows.h>

// Answers `io.verqis.client/system`, Windows alone: Android has its pigeon API.
namespace system_plugin {

// The two disk walks run off the platform thread and answer through a
// message-only window. [window] is touched on the platform thread alone.
void Register(flutter::BinaryMessenger* messenger, HWND window);

// Called before the engine goes away: work in flight is dropped rather than
// answered into a dead messenger.
void Unregister();

}  // namespace system_plugin

#endif  // RUNNER_SYSTEM_PLUGIN_H_
