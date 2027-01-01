#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <glib/gstdio.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView *view)
{
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Locate the launcher icon shipped next to the executable (or in the client
// source tree when launched through `flutter run`).
static gchar* find_app_icon_path() {
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    gchar* bundled = g_build_filename(exe_dir, "app_icon.png", nullptr);
    if (g_file_test(bundled, G_FILE_TEST_IS_REGULAR)) {
      return bundled;
    }
    g_free(bundled);
  }

  g_autofree gchar* cwd = g_get_current_dir();
  const gchar* candidates[] = {
      "app_icon.png",
      "linux/app_icon.png",
      "../linux/app_icon.png",
  };
  for (const gchar* candidate_name : candidates) {
    gchar* candidate = g_build_filename(cwd, candidate_name, nullptr);
    if (g_file_test(candidate, G_FILE_TEST_IS_REGULAR)) {
      return candidate;
    }
    g_free(candidate);
  }
  return nullptr;
}

// Quote an Exec= argument according to the Desktop Entry specification.
static gchar* quote_desktop_exec_arg(const gchar* value) {
  GString* quoted = g_string_new("\"");
  for (const gchar* p = value; *p != '\0'; ++p) {
    if (*p == '\\' || *p == '"' || *p == '`' || *p == '$') {
      g_string_append_c(quoted, '\\');
    }
    g_string_append_c(quoted, *p);
  }
  g_string_append_c(quoted, '"');
  return g_string_free(quoted, FALSE);
}

// Wayland has no window-icon protocol: KDE Plasma and GNOME resolve the
// taskbar icon through a .desktop file whose basename matches the GTK
// application id. Installed builds get one from install.sh; for portable
// bundle runs create (and keep in sync) a per-user launcher entry.
static gboolean ensure_wayland_desktop_entry(const gchar* icon_path) {
  if (g_getenv("WAYLAND_DISPLAY") == nullptr) {
    return FALSE;
  }

  g_autofree gchar* applications_dir =
      g_build_filename(g_get_user_data_dir(), "applications", nullptr);
  g_autofree gchar* desktop_path = g_build_filename(
      applications_dir, APPLICATION_ID ".desktop", nullptr);

  g_autofree gchar* existing = nullptr;
  const gboolean file_exists =
      g_file_get_contents(desktop_path, &existing, nullptr, nullptr);
  if (file_exists &&
      strstr(existing, "X-MiniHomeMusic-Managed=true") == nullptr) {
    // Respect a desktop entry written by the system/user installer.
    return FALSE;
  }

  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path == nullptr) {
    return FALSE;
  }
  g_autofree gchar* quoted_exec = quote_desktop_exec_arg(exe_path);

  g_autofree gchar* contents = g_strdup_printf(
      "[Desktop Entry]\n"
      "Type=Application\n"
      "Version=1.0\n"
      "Name=MiniHomeMusic\n"
      "Name[zh_CN]=小家音乐台\n"
      "Comment=Connect to your MiniHomeMusic server\n"
      "Comment[zh_CN]=连接你的 MiniHomeMusic 个人音乐服务\n"
      "Exec=%s\n"
      "Icon=%s\n"
      "Terminal=false\n"
      "Categories=AudioVideo;Audio;Player;\n"
      "StartupNotify=true\n"
      "StartupWMClass=" APPLICATION_ID "\n"
      "X-MiniHomeMusic-Managed=true\n",
      quoted_exec, icon_path);

  if (file_exists && existing != nullptr && strcmp(existing, contents) == 0) {
    return FALSE;
  }

  if (g_mkdir_with_parents(applications_dir, 0755) != 0) {
    g_warning("Failed to create applications directory: %s",
              applications_dir);
    return FALSE;
  }

  g_autoptr(GError) error = nullptr;
  if (!g_file_set_contents(desktop_path, contents, -1, &error)) {
    g_warning("Failed to write desktop entry %s: %s", desktop_path,
              error != nullptr ? error->message : "unknown error");
    return FALSE;
  }

  // Make KDE's service cache pick up the new launcher before the window is
  // mapped so Plasma can associate the taskbar entry with the app icon.
  g_autofree gchar* kbuildsycoca = g_find_program_in_path("kbuildsycoca6");
  if (kbuildsycoca != nullptr) {
    gchar* argv[] = {kbuildsycoca, const_cast<gchar*>("--noincremental"),
                     nullptr};
    g_spawn_sync(
        nullptr, argv, nullptr,
        static_cast<GSpawnFlags>(G_SPAWN_STDOUT_TO_DEV_NULL |
                                 G_SPAWN_STDERR_TO_DEV_NULL),
        nullptr, nullptr, nullptr, nullptr, nullptr, nullptr);
  }
  return TRUE;
}

// Attach the app icon to the GTK window so X11 taskbars/docks use it instead
// of the toolkit fallback. Wayland compositors additionally match the window
// application id (APPLICATION_ID) against the installed .desktop file name.
static void set_window_icon(GtkWindow* window) {
  g_autofree gchar* icon_path = find_app_icon_path();
  if (icon_path == nullptr) {
    g_warning("MiniHomeMusic app icon not found");
    return;
  }

  g_autoptr(GError) error = nullptr;
  GdkPixbuf* source = gdk_pixbuf_new_from_file(icon_path, &error);
  if (source == nullptr) {
    g_warning("Failed to load app icon %s: %s", icon_path,
              error != nullptr ? error->message : "unknown error");
    return;
  }

  const gint icon_sizes[] = {16, 24, 32, 48, 64, 128, 256};
  GList* icons = nullptr;
  for (const gint size : icon_sizes) {
    GdkPixbuf* scaled = gdk_pixbuf_scale_simple(
        source, size, size, GDK_INTERP_BILINEAR);
    if (scaled != nullptr) {
      icons = g_list_append(icons, scaled);
    }
  }
  g_object_unref(source);

  if (icons != nullptr) {
    gtk_window_set_icon_list(window, icons);
    g_list_free_full(icons, g_object_unref);
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // MiniHomeMusic draws its own title bar and window controls in Flutter.
  // Keep the GTK window undecorated so the desktop environment does not add a
  // system title bar or window border around the client. Wayland compositors
  // that prefer server-side decorations (such as KWin) ignore
  // gtk_window_set_decorated(FALSE), so supply an empty custom titlebar as
  // well; this makes GTK negotiate client-side decorations, leaving all
  // chrome to the Flutter title bar.
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_titlebar(window, gtk_fixed_new());
  gtk_window_set_title(window, "小家音乐台 · MiniHomeMusic");
  gtk_window_set_default_size(window, 1280, 800);
  set_window_icon(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000 for transparent.
  gdk_rgba_parse(&background_color, "#EEF1EB");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb), self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  // Flutter quits GApplication without destroying the implicit view. Stop the
  // raster thread while the view still owns its GL surface, before process
  // teardown starts releasing Mesa and Skia resources.
  g_signal_connect_object(application, "shutdown", G_CALLBACK(g_object_run_dispose),
                          fl_view_get_engine(view), G_CONNECT_SWAPPED);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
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
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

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
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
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

  g_autofree gchar* icon_path = find_app_icon_path();
  if (icon_path != nullptr) {
    ensure_wayland_desktop_entry(icon_path);
  }

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_NON_UNIQUE,
                                     nullptr));
}
