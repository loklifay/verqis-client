#ifndef RUNNER_TRAY_PLUGIN_H_
#define RUNNER_TRAY_PLUGIN_H_

#include <flutter_linux/flutter_linux.h>

namespace tray_plugin {

// Answers `io.verqis.client/tray` with a status notifier item when
// AppIndicator is installed and a host draws it, and answers false otherwise.
void Register(FlPluginRegistry* registry);

void Unregister();

}  // namespace tray_plugin

#endif  // RUNNER_TRAY_PLUGIN_H_
