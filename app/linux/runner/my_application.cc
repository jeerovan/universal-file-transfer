#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_arp.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static FlValue* lan_links() {
  FlValue* result = fl_value_new_list();
  struct ifaddrs* interfaces = nullptr;
  if (getifaddrs(&interfaces) != 0) return result;
  for (auto* it = interfaces; it; it = it->ifa_next) {
    if (!it->ifa_addr || it->ifa_addr->sa_family != AF_INET ||
        !it->ifa_netmask || !(it->ifa_flags & IFF_UP) ||
        !(it->ifa_flags & IFF_RUNNING) ||
        (it->ifa_flags & (IFF_LOOPBACK | IFF_POINTOPOINT))) continue;
    // Managed Wi-Fi and Ethernet both use ARPHRD_ETHER. Bridges and TAP
    // interfaces can also use that type but have no backing device.
    g_autofree gchar* device =
        g_build_filename("/sys/class/net", it->ifa_name, "device", nullptr);
    g_autofree gchar* type_file =
        g_build_filename("/sys/class/net", it->ifa_name, "type", nullptr);
    g_autofree gchar* type = nullptr;
    if (!g_file_test(device, G_FILE_TEST_IS_DIR) ||
        !g_file_get_contents(type_file, &type, nullptr, nullptr) ||
        g_ascii_strtoull(type, nullptr, 10) != ARPHRD_ETHER) continue;
    // Some mobile broadband drivers also expose Ethernet frames.
    g_autofree gchar* event_file =
        g_build_filename("/sys/class/net", it->ifa_name, "uevent", nullptr);
    g_autofree gchar* event = nullptr;
    if (!g_file_get_contents(event_file, &event, nullptr, nullptr) ||
        g_strstr_len(event, -1, "DEVTYPE=wwan")) continue;
    auto* addr = reinterpret_cast<sockaddr_in*>(it->ifa_addr);
    auto* mask = reinterpret_cast<sockaddr_in*>(it->ifa_netmask);
    char ip[INET_ADDRSTRLEN];
    if (!inet_ntop(AF_INET, &addr->sin_addr, ip, sizeof(ip))) continue;
    g_autofree gchar* link = g_strdup_printf("%s/%d", ip,
        __builtin_popcount(mask->sin_addr.s_addr));
    fl_value_append_take(result, fl_value_new_string(link));
  }
  freeifaddrs(interfaces);
  return result;
}

static void wifi_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  if (g_strcmp0(fl_method_call_get_name(call), "links") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  g_autoptr(FlValue) value = lan_links();
  fl_method_call_respond_success(call, value, nullptr);
}

static void open_file(FlMethodChannel*, FlMethodCall* call, gpointer) {
  if (g_strcmp0(fl_method_call_get_name(call), "open") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  const gchar* path = fl_value_get_string(fl_method_call_get_args(call));
  g_autofree gchar* uri = g_filename_to_uri(path, nullptr, nullptr);
  const bool opened =
      uri && g_app_info_launch_default_for_uri(uri, nullptr, nullptr);
  g_autoptr(FlValue) value = fl_value_new_bool(opened);
  fl_method_call_respond_success(call, value, nullptr);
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
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, g_get_application_name());

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  g_autofree gchar* icon_path = g_build_filename(
      fl_dart_project_get_assets_path(project), "assets", "logo.png", nullptr);
  gtk_window_set_icon_from_file(window, icon_path, nullptr);
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  GtkSettings* settings = gtk_settings_get_default();
  gboolean prefer_dark = FALSE;
  g_autofree gchar* theme_name = nullptr;
  g_object_get(settings, "gtk-application-prefer-dark-theme", &prefer_dark,
               "gtk-theme-name", &theme_name, nullptr);
  g_autofree gchar* lower = g_ascii_strdown(theme_name ? theme_name : "", -1);
  const bool dark = prefer_dark || g_strrstr(lower, "dark") != nullptr;
  gdk_rgba_parse(&background_color, dark ? "#181812" : "#FFFFF0");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) wifi = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "com.jeerovan.uft/wifi", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(wifi, wifi_call, nullptr, nullptr);
  g_autoptr(FlMethodChannel) files = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "com.jeerovan.uft/files", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(files, open_file, nullptr, nullptr);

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
  g_set_application_name("GlobalSend");

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
