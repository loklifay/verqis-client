#ifndef RUNNER_WINDOW_PLUGIN_H_
#define RUNNER_WINDOW_PLUGIN_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

namespace window_plugin {

// Answers `io.verqis.client/window`, the contract the Windows runner keeps.
// The window is created hidden and shown when Dart reveals it.
void Register(FlPluginRegistry* registry, GtkWindow* window, FlView* view);

// A later start handed over by GApplication, with its link or an empty one.
// False where too many wait for the import already.
bool Launched(const gchar* link);

void Unregister();

}  // namespace window_plugin

#endif  // RUNNER_WINDOW_PLUGIN_H_
