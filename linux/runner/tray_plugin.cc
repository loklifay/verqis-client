#include "tray_plugin.h"

#include <dlfcn.h>
#include <gtk/gtk.h>

namespace tray_plugin {
namespace {

// AppIndicator is loaded at run time: a package without it still installs,
// and the window then quits on close instead of hiding.
using AppIndicator = GObject;
using NewIndicator = AppIndicator* (*)(const gchar*, const gchar*, int);
using SetStatus = void (*)(AppIndicator*, int);
using SetMenu = void (*)(AppIndicator*, GtkMenu*);
using SetIconFull = void (*)(AppIndicator*, const gchar*, const gchar*);
using SetText = void (*)(AppIndicator*, const gchar*);
using SetTarget = void (*)(AppIndicator*, GtkWidget*);

constexpr int kCategoryApplicationStatus = 0;
constexpr int kStatusPassive = 0;
constexpr int kStatusActive = 1;

struct Library {
  NewIndicator create = nullptr;
  SetStatus set_status = nullptr;
  SetMenu set_menu = nullptr;
  SetIconFull set_icon = nullptr;
  SetText set_theme_path = nullptr;
  SetText set_title = nullptr;
  SetTarget set_secondary_target = nullptr;
};

bool Load(Library* library) {
  static const char* const kNames[] = {"libayatana-appindicator3.so.1",
                                       "libappindicator3.so.1"};
  void* handle = nullptr;
  for (const char* name : kNames) {
    handle = dlopen(name, RTLD_LAZY | RTLD_LOCAL);
    if (handle != nullptr) break;
  }
  if (handle == nullptr) return false;
  library->create =
      reinterpret_cast<NewIndicator>(dlsym(handle, "app_indicator_new"));
  library->set_status =
      reinterpret_cast<SetStatus>(dlsym(handle, "app_indicator_set_status"));
  library->set_menu =
      reinterpret_cast<SetMenu>(dlsym(handle, "app_indicator_set_menu"));
  library->set_icon = reinterpret_cast<SetIconFull>(
      dlsym(handle, "app_indicator_set_icon_full"));
  library->set_theme_path = reinterpret_cast<SetText>(
      dlsym(handle, "app_indicator_set_icon_theme_path"));
  library->set_title =
      reinterpret_cast<SetText>(dlsym(handle, "app_indicator_set_title"));
  library->set_secondary_target = reinterpret_cast<SetTarget>(
      dlsym(handle, "app_indicator_set_secondary_activate_target"));
  return library->create != nullptr && library->set_status != nullptr &&
         library->set_menu != nullptr && library->set_icon != nullptr &&
         library->set_theme_path != nullptr && library->set_title != nullptr;
}

// Without a watcher AppIndicator falls back to the XEmbed tray, which GNOME and
// every Wayland session lack: the icon would be accepted and never drawn.
bool HostPresent() {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (bus == nullptr) return false;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "NameHasOwner",
      g_variant_new("(s)", "org.kde.StatusNotifierWatcher"),
      G_VARIANT_TYPE("(b)"), G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, &error);
  if (reply == nullptr) return false;
  gboolean owned = FALSE;
  g_variant_get(reply, "(b)", &owned);
  return owned;
}

FlMethodChannel* g_channel = nullptr;
Library g_library;
bool g_loaded = false;
AppIndicator* g_indicator = nullptr;
GtkWidget* g_status = nullptr;
GtkWidget* g_toggle = nullptr;
GtkWidget* g_open = nullptr;
GtkWidget* g_quit = nullptr;

const gchar* Text(FlValue* arguments, const char* key) {
  if (arguments == nullptr || fl_value_get_type(arguments) != FL_VALUE_TYPE_MAP) {
    return "";
  }
  FlValue* value = fl_value_lookup_string(arguments, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return "";
  }
  return fl_value_get_string(value);
}

bool Flag(FlValue* arguments, const char* key) {
  if (arguments == nullptr || fl_value_get_type(arguments) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  FlValue* value = fl_value_lookup_string(arguments, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
         fl_value_get_bool(value);
}

void Press(GtkMenuItem*, gpointer kind) {
  if (g_channel == nullptr) return;
  g_autoptr(FlValue) argument =
      fl_value_new_string(static_cast<const gchar*>(kind));
  fl_method_channel_invoke_method(g_channel, "pressed", argument, nullptr,
                                  nullptr, nullptr);
}

GtkWidget* Item(GtkWidget* menu, const char* kind) {
  GtkWidget* item = gtk_menu_item_new_with_label("");
  if (kind != nullptr) {
    g_signal_connect(item, "activate", G_CALLBACK(Press),
                     const_cast<char*>(kind));
  }
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  gtk_widget_show(item);
  return item;
}

void Create() {
  GtkWidget* menu = gtk_menu_new();
  g_status = Item(menu, nullptr);
  gtk_widget_set_sensitive(g_status, FALSE);
  GtkWidget* separator = gtk_separator_menu_item_new();
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), separator);
  gtk_widget_show(separator);
  g_toggle = Item(menu, "toggle");
  g_open = Item(menu, "open");
  g_quit = Item(menu, "quit");

  g_indicator = g_library.create(APPLICATION_ID, "",
                                 kCategoryApplicationStatus);
  g_library.set_menu(g_indicator, GTK_MENU(menu));
  if (g_library.set_secondary_target != nullptr) {
    g_library.set_secondary_target(g_indicator, g_open);
  }
}

// The icon goes by name inside its folder, which the host searches as a theme.
// A theme that has the name draws its own (upstream #3509).
bool Show(FlValue* arguments) {
  if (!g_loaded || !HostPresent()) return false;
  if (g_indicator == nullptr) Create();

  const gchar* icon = Text(arguments, "icon");
  g_autofree gchar* folder = g_path_get_dirname(icon);
  g_autofree gchar* file = g_path_get_basename(icon);
  gchar* dot = g_strrstr(file, ".");
  if (dot != nullptr) *dot = '\0';
  const gchar* tooltip = Text(arguments, "tooltip");

  if (!gtk_icon_theme_has_icon(gtk_icon_theme_get_default(), file)) {
    g_library.set_theme_path(g_indicator, folder);
  }
  g_library.set_icon(g_indicator, file, tooltip);
  g_library.set_title(g_indicator, tooltip);
  gtk_menu_item_set_label(GTK_MENU_ITEM(g_status), tooltip);
  gtk_menu_item_set_label(GTK_MENU_ITEM(g_toggle), Text(arguments, "toggle"));
  gtk_widget_set_sensitive(g_toggle, Flag(arguments, "toggleEnabled"));
  gtk_menu_item_set_label(GTK_MENU_ITEM(g_open), Text(arguments, "open"));
  gtk_menu_item_set_label(GTK_MENU_ITEM(g_quit), Text(arguments, "quit"));
  g_library.set_status(g_indicator, kStatusActive);
  return true;
}

void Remove() {
  if (g_indicator != nullptr) g_library.set_status(g_indicator, kStatusPassive);
}

void OnMethod(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlValue) result = nullptr;
  if (g_strcmp0(method, "show") == 0) {
    result = fl_value_new_bool(Show(fl_method_call_get_args(call)));
  } else if (g_strcmp0(method, "remove") == 0) {
    Remove();
    result = fl_value_new_bool(TRUE);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, result, nullptr);
}

}  // namespace

void Register(FlPluginRegistry* registry) {
  g_loaded = Load(&g_library);
  if (!g_loaded) g_message("No AppIndicator library; the tray stays empty");
  g_autoptr(FlPluginRegistrar) registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "VerqisTray");
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_channel = fl_method_channel_new(fl_plugin_registrar_get_messenger(registrar),
                                    "io.verqis.client/tray",
                                    FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(g_channel, OnMethod, nullptr,
                                            nullptr);
}

void Unregister() {
  Remove();
  g_clear_object(&g_indicator);
  g_clear_object(&g_channel);
}

}  // namespace tray_plugin
