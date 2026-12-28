#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "tray_plugin.h"
#include "window_plugin.h"

struct _MyApplication {
  GtkApplication parent_instance;
  GtkWindow* window;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// The packages install the icons into the system theme, the portable folder
// carries them in its data/. Every size is offered, the window manager picks.
static void load_window_icon() {
  if (gtk_icon_theme_has_icon(gtk_icon_theme_get_default(), APPLICATION_ID)) {
    gtk_window_set_default_icon_name(APPLICATION_ID);
    return;
  }

  g_autoptr(GError) error = nullptr;
  g_autofree gchar* executable =
      g_file_read_link("/proc/self/exe", &error);
  if (executable == nullptr) {
    g_warning("Failed to locate the executable: %s", error->message);
    return;
  }
  g_autofree gchar* bundle = g_path_get_dirname(executable);

  const int sizes[] = {16, 24, 32, 48, 64, 128, 256, 512};
  GList* icons = nullptr;
  for (size_t i = 0; i < G_N_ELEMENTS(sizes); i++) {
    g_autofree gchar* path = g_strdup_printf(
        "%s/data/icons/hicolor/%dx%d/apps/%s.png", bundle, sizes[i], sizes[i],
        APPLICATION_ID);
    GdkPixbuf* icon = gdk_pixbuf_new_from_file(path, nullptr);
    if (icon != nullptr) {
      icons = g_list_prepend(icons, icon);
    }
  }

  if (icons == nullptr) {
    g_warning("No window icon found in %s/data/icons", bundle);
    return;
  }
  gtk_window_set_default_icon_list(icons);
  g_list_free_full(icons, g_object_unref);
}

// The caption is Flutter's. An empty title bar keeps the client-side frame, so
// the compositor still gives the shadow and resize edges. The window is
// transparent: Flutter rounds the corners.
static void use_own_caption(GtkWindow* window) {
  GdkVisual* visual = gdk_screen_get_rgba_visual(gtk_window_get_screen(window));
  if (visual != nullptr) gtk_widget_set_visual(GTK_WIDGET(window), visual);
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);

  // The theme gives the title bar slot a header bar's height and square shadow.
  g_autoptr(GtkCssProvider) style = gtk_css_provider_new();
  gtk_css_provider_load_from_data(
      style,
      "window.verqis { background: transparent; }"
      "window.verqis decoration { border-radius: 8px; border: none; }"
      "window.verqis.maximized decoration { border-radius: 0; }"
      ".verqis-caption { min-height: 0; padding: 0; margin: 0; border: none; "
      "box-shadow: none; background: none; }",
      -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      gtk_window_get_screen(window), GTK_STYLE_PROVIDER(style),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  gtk_style_context_add_class(gtk_widget_get_style_context(GTK_WIDGET(window)),
                              "verqis");

  GtkWidget* caption = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_style_context_add_class(gtk_widget_get_style_context(caption),
                              "verqis-caption");
  gtk_widget_show(caption);
  gtk_window_set_titlebar(window, caption);
}

// Hidden until Dart reveals it: started in the tray it stays hidden, and
// otherwise it appears with its first picture already drawn.
static void create_window(MyApplication* self, gchar** arguments) {
  load_window_icon();
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  gtk_window_set_title(window, "Verqis");
  use_own_caption(window);
  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "rgba(0, 0, 0, 0)");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  window_plugin::Register(FL_PLUGIN_REGISTRY(view), window, view);
  tray_plugin::Register(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
  self->window = window;
}

// The first argument that is not an option and names a scheme, as
// `launchLinkOf` reads it in Dart.
static const gchar* link_of(gchar** arguments) {
  for (gchar** argument = arguments; *argument != nullptr; argument++) {
    if (g_str_has_prefix(*argument, "-")) continue;
    if (g_strstr_len(*argument, -1, "://") != nullptr) return *argument;
  }
  return "";
}

// Runs in the first copy for its own start and for every later one, which
// GApplication hands over and then ends.
static int my_application_command_line(GApplication* application,
                                       GApplicationCommandLine* command_line) {
  MyApplication* self = MY_APPLICATION(application);
  gint count = 0;
  g_auto(GStrv) arguments =
      g_application_command_line_get_arguments(command_line, &count);
  gchar** passed = count > 0 ? arguments + 1 : arguments;
  if (self->window == nullptr) {
    create_window(self, passed);
  } else if (!window_plugin::Launched(link_of(passed))) {
    return 1;
  }
  return 0;
}

static void my_application_shutdown(GApplication* application) {
  tray_plugin::Unregister();
  window_plugin::Unregister();
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->command_line = my_application_command_line;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // The program name maps the window to its `.desktop` file.
  g_set_prgname(APPLICATION_ID);
  g_set_application_name("Verqis");

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_COMMAND_LINE,
                                     nullptr));
}
