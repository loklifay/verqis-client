#ifndef RUNNER_HOTKEY_PLUGIN_H_
#define RUNNER_HOTKEY_PLUGIN_H_

#include <flutter/binary_messenger.h>

// In the runner rather than the service: `WM_HOTKEY` goes to the registering
// thread, and the service has no message loop in the user's session.
namespace hotkey_plugin {

void Register(flutter::BinaryMessenger* messenger);

// Called before the engine goes away: a registration outliving its window is a
// key nothing answers.
void Unregister();

}  // namespace hotkey_plugin

#endif  // RUNNER_HOTKEY_PLUGIN_H_
