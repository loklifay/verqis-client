#ifndef RUNNER_TRAY_PLUGIN_H_
#define RUNNER_TRAY_PLUGIN_H_

#include <flutter/binary_messenger.h>

// The icon belongs to a hidden top-level window of its own: `TaskbarCreated`,
// which says Explorer restarted and forgot every icon, reaches only those.
namespace tray_plugin {

void Register(flutter::BinaryMessenger* messenger);

// Called before the engine goes away: an icon left behind is a ghost until the
// pointer passes over it.
void Unregister();

}  // namespace tray_plugin

#endif  // RUNNER_TRAY_PLUGIN_H_
