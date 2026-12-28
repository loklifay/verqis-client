#include "window_plugin.h"

#include <cmath>
#include <deque>
#include <string>

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

namespace window_plugin {
namespace {

GtkWindow* g_window = nullptr;
FlMethodChannel* g_channel = nullptr;

// A drop of a whole folder's worth is not an import anybody meant.
constexpr guint kDroppedLimit = 8;

// Handed-over launches wait here until the import takes them.
constexpr size_t kPendingLaunchLimit = 16;
std::deque<std::string> g_pending_launches;

bool g_maximized = false;
bool g_minimized = false;

// The press that began a drag of the caption: Wayland moves a window only on
// the serial of a press still held.
GdkEvent* g_press = nullptr;

bool OnX11() {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_DISPLAY(gdk_display_get_default());
#else
  return false;
#endif
}

// Dart speaks physical pixels, GTK logical ones.
double Scale() {
  return gtk_widget_get_scale_factor(GTK_WIDGET(g_window));
}

FlValue* Lookup(FlValue* arguments, const char* key) {
  if (arguments == nullptr || fl_value_get_type(arguments) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  return fl_value_lookup_string(arguments, key);
}

const gchar* Text(FlValue* arguments, const char* key) {
  FlValue* value = Lookup(arguments, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return "";
  }
  return fl_value_get_string(value);
}

double Number(FlValue* arguments, const char* key) {
  FlValue* value = Lookup(arguments, key);
  if (value == nullptr) return 0;
  switch (fl_value_get_type(value)) {
    case FL_VALUE_TYPE_FLOAT:
      return fl_value_get_float(value);
    case FL_VALUE_TYPE_INT:
      return static_cast<double>(fl_value_get_int(value));
    default:
      return 0;
  }
}

bool Flag(FlValue* arguments, const char* key) {
  FlValue* value = Lookup(arguments, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
         fl_value_get_bool(value);
}

// Left, top, right and bottom in physical pixels.
bool Frame(FlValue* arguments, GdkRectangle* frame) {
  FlValue* sides = Lookup(arguments, "frame");
  if (sides == nullptr || fl_value_get_type(sides) != FL_VALUE_TYPE_LIST ||
      fl_value_get_length(sides) != 4) {
    return false;
  }
  int64_t edges[4];
  for (size_t index = 0; index < 4; ++index) {
    FlValue* side = fl_value_get_list_value(sides, index);
    if (fl_value_get_type(side) != FL_VALUE_TYPE_INT) return false;
    edges[index] = fl_value_get_int(side);
  }
  if (edges[2] <= edges[0] || edges[3] <= edges[1]) return false;
  const double scale = Scale();
  frame->x = static_cast<int>(std::lround(edges[0] / scale));
  frame->y = static_cast<int>(std::lround(edges[1] / scale));
  frame->width = static_cast<int>(std::lround((edges[2] - edges[0]) / scale));
  frame->height = static_cast<int>(std::lround((edges[3] - edges[1]) / scale));
  return true;
}

// Under Wayland the compositor alone places windows, so only the size holds.
void Place(const GdkRectangle& frame) {
  gtk_window_resize(g_window, frame.width, frame.height);
  if (OnX11()) gtk_window_move(g_window, frame.x, frame.y);
}

FlValue* Placement() {
  const double scale = Scale();
  int x = 0;
  int y = 0;
  int width = 0;
  int height = 0;
  if (OnX11()) gtk_window_get_position(g_window, &x, &y);
  gtk_window_get_size(g_window, &width, &height);
  FlValue* frame = fl_value_new_list();
  fl_value_append_take(frame, fl_value_new_int(std::lround(x * scale)));
  fl_value_append_take(frame, fl_value_new_int(std::lround(y * scale)));
  fl_value_append_take(frame,
                       fl_value_new_int(std::lround((x + width) * scale)));
  fl_value_append_take(frame,
                       fl_value_new_int(std::lround((y + height) * scale)));
  FlValue* placement = fl_value_new_map();
  fl_value_set_string_take(placement, "frame", frame);
  fl_value_set_string_take(placement, "maximized",
                           fl_value_new_bool(g_maximized));
  fl_value_set_string_take(placement, "minimized",
                           fl_value_new_bool(g_minimized));
  fl_value_set_string_take(
      placement, "visible",
      fl_value_new_bool(gtk_widget_get_visible(GTK_WIDGET(g_window))));
  return placement;
}

void Reveal(FlValue* arguments) {
  const gchar* state = Text(arguments, "state");
  const bool activate = Flag(arguments, "activate");
  const bool visible = gtk_widget_get_visible(GTK_WIDGET(g_window));

  if (!visible) {
    GdkRectangle frame;
    if (Frame(arguments, &frame)) {
      Place(frame);
    } else {
      const int width = static_cast<int>(Number(arguments, "width"));
      const int height = static_cast<int>(Number(arguments, "height"));
      if (width > 0 && height > 0) {
        gtk_window_resize(g_window, width, height);
      }
      gtk_window_set_position(g_window, GTK_WIN_POS_CENTER);
    }
  }

  if (g_strcmp0(state, "maximized") == 0) gtk_window_maximize(g_window);
  if (g_strcmp0(state, "minimized") == 0) {
    gtk_window_iconify(g_window);
    gtk_widget_show(GTK_WIDGET(g_window));
    return;
  }
  gtk_widget_show(GTK_WIDGET(g_window));
  if (activate) gtk_window_present(g_window);
}

void Wear(FlValue* arguments) {
  if (g_strcmp0(Text(arguments, "shape"), "window") != 0) return;
  GdkGeometry geometry = {};
  geometry.min_width = static_cast<int>(Number(arguments, "minimumWidth"));
  geometry.min_height = static_cast<int>(Number(arguments, "minimumHeight"));
  gtk_window_set_geometry_hints(g_window, nullptr, &geometry, GDK_HINT_MIN_SIZE);
}

bool SetIcon(const gchar* path) {
  g_autoptr(GError) error = nullptr;
  if (!gtk_window_set_icon_from_file(g_window, path, &error)) {
    g_warning("The window icon was not applied: %s", error->message);
    return false;
  }
  return true;
}

bool Drag() {
  if (g_press == nullptr) return false;
  const GdkEventButton* press = &g_press->button;
  gtk_window_begin_move_drag(g_window, press->button,
                             static_cast<gint>(press->x_root),
                             static_cast<gint>(press->y_root), press->time);
  return true;
}

// Answered once dismissed: the copy that asks leaves right after.
void Alert(const gchar* title, const gchar* message) {
  GtkWidget* dialog =
      gtk_message_dialog_new(nullptr, GTK_DIALOG_MODAL, GTK_MESSAGE_WARNING,
                             GTK_BUTTONS_OK, "%s", message);
  gtk_window_set_title(GTK_WINDOW(dialog), title);
  gtk_dialog_run(GTK_DIALOG(dialog));
  gtk_widget_destroy(dialog);
}

void Emit(const char* event) {
  if (g_channel == nullptr) return;
  g_autoptr(FlValue) argument = fl_value_new_string(event);
  fl_method_channel_invoke_method(g_channel, "event", argument, nullptr,
                                  nullptr, nullptr);
}

// Files dragged onto the window go to Dart by path, which reads them itself.
void OnDropped(GtkWidget*, GdkDragContext* context, gint, gint,
               GtkSelectionData* data, guint, guint time, gpointer) {
  g_auto(GStrv) uris = gtk_selection_data_get_uris(data);
  g_autoptr(FlValue) paths = fl_value_new_list();
  for (guint index = 0;
       uris != nullptr && uris[index] != nullptr && index < kDroppedLimit;
       ++index) {
    g_autofree gchar* path = g_filename_from_uri(uris[index], nullptr, nullptr);
    if (path != nullptr) fl_value_append_take(paths, fl_value_new_string(path));
  }
  const bool any = fl_value_get_length(paths) > 0;
  gtk_drag_finish(context, any, FALSE, time);
  if (g_channel == nullptr || !any) return;
  fl_method_channel_invoke_method(g_channel, "dropped", paths, nullptr,
                                  nullptr, nullptr);
}

void OnMethod(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);
  g_autoptr(FlValue) result = nullptr;

  if (g_strcmp0(method, "placement") == 0) {
    result = Placement();
  } else if (g_strcmp0(method, "pointer") == 0) {
    // Nothing on Linux says where a tray icon is, so no panel opens by it.
    result = fl_value_new_null();
  } else if (g_strcmp0(method, "reveal") == 0) {
    Reveal(arguments);
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "conceal") == 0) {
    gtk_widget_hide(GTK_WIDGET(g_window));
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "icon") == 0) {
    result = fl_value_new_bool(SetIcon(Text(arguments, "path")));
  } else if (g_strcmp0(method, "wear") == 0) {
    Wear(arguments);
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "minimize") == 0) {
    gtk_window_iconify(g_window);
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "maximize") == 0) {
    gtk_window_maximize(g_window);
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "unmaximize") == 0) {
    gtk_window_unmaximize(g_window);
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "close") == 0) {
    Emit("closing");
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "drag") == 0) {
    result = fl_value_new_bool(Drag());
  } else if (g_strcmp0(method, "destroy") == 0) {
    g_application_quit(g_application_get_default());
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "forwardLaunch") == 0) {
    // GApplication hands a second start over before any Dart runs.
    result = fl_value_new_bool(FALSE);
  } else if (g_strcmp0(method, "holdLock") == 0) {
    // The application's unique name, not the lock, decides who takes a start.
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "takeLaunches") == 0) {
    result = fl_value_new_list();
    for (const std::string& link : g_pending_launches) {
      fl_value_append_take(result, fl_value_new_string(link.c_str()));
    }
    g_pending_launches.clear();
  } else if (g_strcmp0(method, "alert") == 0) {
    Alert(Text(arguments, "title"), Text(arguments, "message"));
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "move") == 0) {
    GdkRectangle frame;
    const bool known = Frame(arguments, &frame);
    if (known) Place(frame);
    result = fl_value_new_bool(known);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, result, nullptr);
}

gboolean OnDelete(GtkWidget*, GdkEvent*, gpointer) {
  Emit("closing");
  return TRUE;
}

gboolean OnFocusOut(GtkWidget*, GdkEvent*, gpointer) {
  Emit("blurred");
  return FALSE;
}

gboolean OnState(GtkWidget*, GdkEventWindowState* event, gpointer) {
  g_minimized = (event->new_window_state & GDK_WINDOW_STATE_ICONIFIED) != 0;
  const bool maximized =
      (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  if (maximized != g_maximized) {
    g_maximized = maximized;
    Emit(maximized ? "maximized" : "unmaximized");
  }
  return FALSE;
}

gboolean OnConfigure(GtkWidget*, GdkEvent*, gpointer) {
  Emit("moved");
  return FALSE;
}

gboolean OnPress(GtkWidget*, GdkEventButton* event, gpointer) {
  if (event->button == GDK_BUTTON_PRIMARY && event->type == GDK_BUTTON_PRESS) {
    g_clear_pointer(&g_press, gdk_event_free);
    g_press = gdk_event_copy(reinterpret_cast<GdkEvent*>(event));
  }
  return FALSE;
}

}  // namespace

void Register(FlPluginRegistry* registry, GtkWindow* window, FlView* view) {
  g_window = window;
  g_autoptr(FlPluginRegistrar) registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "VerqisWindow");
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_channel = fl_method_channel_new(fl_plugin_registrar_get_messenger(registrar),
                                    "io.verqis.client/window",
                                    FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(g_channel, OnMethod, nullptr,
                                            nullptr);

  g_signal_connect(window, "delete-event", G_CALLBACK(OnDelete), nullptr);
  g_signal_connect(window, "focus-out-event", G_CALLBACK(OnFocusOut), nullptr);
  g_signal_connect(window, "window-state-event", G_CALLBACK(OnState), nullptr);
  g_signal_connect(window, "configure-event", G_CALLBACK(OnConfigure), nullptr);
  g_signal_connect(view, "button-press-event", G_CALLBACK(OnPress), nullptr);

  // On the view: it covers the window, and the engine takes no drops itself.
  static const GtkTargetEntry kUris[] = {
      {const_cast<gchar*>("text/uri-list"), 0, 0}};
  gtk_drag_dest_set(GTK_WIDGET(view), GTK_DEST_DEFAULT_ALL, kUris, 1,
                    GDK_ACTION_COPY);
  g_signal_connect(view, "drag-data-received", G_CALLBACK(OnDropped), nullptr);
}

bool Launched(const gchar* link) {
  if (g_pending_launches.size() >= kPendingLaunchLimit) return false;
  g_pending_launches.emplace_back(link);
  if (g_channel != nullptr) {
    fl_method_channel_invoke_method(g_channel, "launched", nullptr, nullptr,
                                    nullptr, nullptr);
  }
  return true;
}

void Unregister() {
  g_clear_pointer(&g_press, gdk_event_free);
  g_clear_object(&g_channel);
  g_window = nullptr;
}

}  // namespace window_plugin
