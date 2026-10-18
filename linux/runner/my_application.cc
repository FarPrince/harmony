#include "my_application.h"

#include <cstdio>

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Window geometry is kept in window.ini next to the Dart side's JSON files (lib/core/storage.dart):
// $HARMONY_DATA, else $XDG_DATA_HOME/harmony.
struct WindowGeometry {
  int width = 1280, height = 720;
  gboolean maximized = FALSE;
};

static gchar* window_state_path() {
  const gchar* custom = g_getenv("HARMONY_DATA");
  if (custom == nullptr) custom = g_getenv("HARMONOID_DATA");
  if (custom != nullptr) return g_build_filename(custom, "window.ini", nullptr);
  return g_build_filename(g_get_user_data_dir(), "harmony", "window.ini", nullptr);
}

static void load_window_geometry(WindowGeometry* geometry) {
  g_autofree gchar* path = window_state_path();
  g_autoptr(GKeyFile) file = g_key_file_new();
  if (!g_key_file_load_from_file(file, path, G_KEY_FILE_NONE, nullptr)) return;
  int w = g_key_file_get_integer(file, "window", "width", nullptr);
  int h = g_key_file_get_integer(file, "window", "height", nullptr);
  if (w > 0 && h > 0) {
    geometry->width = w;
    geometry->height = h;
  }
  geometry->maximized = g_key_file_get_boolean(file, "window", "maximized", nullptr);
}

static void save_window_geometry(const WindowGeometry* geometry) {
  g_autofree gchar* path = window_state_path();
  g_autofree gchar* dir = g_path_get_dirname(path);
  g_mkdir_with_parents(dir, 0755);
  g_autoptr(GKeyFile) file = g_key_file_new();
  g_key_file_set_integer(file, "window", "width", geometry->width);
  g_key_file_set_integer(file, "window", "height", geometry->height);
  g_key_file_set_boolean(file, "window", "maximized", geometry->maximized);
  g_key_file_save_to_file(file, path, nullptr);
}

// Remember the normal (un-maximized) size, so un-maximizing after a restart goes back to it.
static gboolean window_configure_cb(GtkWindow* window, GdkEventConfigure* event, WindowGeometry* geometry) {
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
  GdkWindowState state = gdk_window != nullptr ? gdk_window_get_state(gdk_window) : (GdkWindowState)0;
  if (!(state & (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN | GDK_WINDOW_STATE_TILED))) {
    gtk_window_get_size(window, &geometry->width, &geometry->height);
  }
  return FALSE;
}

static gboolean window_state_cb(GtkWidget* widget, GdkEventWindowState* event, WindowGeometry* geometry) {
  geometry->maximized = (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  return FALSE;
}

static gboolean window_delete_cb(GtkWidget* widget, GdkEvent* event, WindowGeometry* geometry) {
  save_window_geometry(geometry);
  return FALSE;
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Like Harmonoid: no GTK header bar (it is ~70 px tall with Breeze). A plain titled window gets the compositor's
  // normal, slim title bar. Set HARMONY_HEADERBAR=1 to get the GTK one back.
  if (g_getenv("HARMONY_HEADERBAR") != nullptr) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Harmony");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Harmony");
  }

  // Window/taskbar icon: look in the icon theme first (installed copy, recoloured by Plasma),
  // then in the icons bundled next to the executable.
  {
    g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
    if (exe != nullptr) {
      g_autofree gchar* dir = g_path_get_dirname(exe);
      g_autofree gchar* icons = g_build_filename(dir, "data", "icons", nullptr);
      gtk_icon_theme_append_search_path(gtk_icon_theme_get_default(), icons);
    }
    gtk_window_set_icon_name(window, "harmony");
  }

  // HARMONY_WINDOW_SIZE=WxH overrides the start size (used by the off-screen benchmark, scripts/perf.sh);
  // the size is then neither restored nor saved. Otherwise the last size and maximized state come back.
  WindowGeometry* geometry = new WindowGeometry();
  g_object_set_data_full(G_OBJECT(window), "harmony-geometry", geometry,
                         [](gpointer data) { delete static_cast<WindowGeometry*>(data); });
  if (const gchar* size = g_getenv("HARMONY_WINDOW_SIZE")) {
    int w = 0, h = 0;
    if (sscanf(size, "%dx%d", &w, &h) == 2 && w > 0 && h > 0) {
      geometry->width = w;
      geometry->height = h;
    }
  } else {
    load_window_geometry(geometry);
    g_signal_connect(window, "configure-event", G_CALLBACK(window_configure_cb), geometry);
    g_signal_connect(window, "window-state-event", G_CALLBACK(window_state_cb), geometry);
    g_signal_connect(window, "delete-event", G_CALLBACK(window_delete_cb), geometry);
  }
  gtk_window_set_default_size(window, geometry->width, geometry->height);
  if (geometry->maximized) gtk_window_maximize(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  // HARMONY_IMPELLER=1 / 0 forces the Impeller / Skia renderer (the benchmark compares them).
  if (const gchar* imp = g_getenv("HARMONY_IMPELLER")) {
    fl_dart_project_set_enable_impeller(project, imp[0] == '1');
  }
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Flutter quits with g_application_quit() and leaves its window alive (only detached from the application), so the
  // engine's raster thread kept drawing while exit() unloaded the GL driver: closing during playback could crash.
  // Destroying the windows here shuts the engine down, and stops its threads, before main() returns.
  GList* windows = gtk_window_list_toplevels();
  g_list_foreach(windows, (GFunc)g_object_ref, nullptr);
  for (GList* link = windows; link != nullptr; link = link->next) {
    gtk_widget_destroy(GTK_WIDGET(link->data));
  }
  g_list_free_full(windows, g_object_unref);

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
