#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "masaustu.h"
#include "pano.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// "atolye/pencere" kanalı: GTK'nın başlık çubuğu yok, onu uygulama kendisi
// çizer (lib/arayuz/pencere_cubugu.dart). Buradan pencere sürüklenir,
// küçültülür, büyütülür, kapatılır; büyütme durumu uygulamaya bildirilir.
// "tema" GTK'ya koyu tema tercihini verir (dosya seçici gibi GTK pencereleri).
static FlMethodChannel* pencere_kanali = nullptr;

static void pencere_cagrisi(FlMethodChannel* channel, FlMethodCall* call,
                            gpointer user_data) {
  GtkWindow* window = GTK_WINDOW(user_data);
  const gchar* ad = fl_method_call_get_name(call);
  FlValue* arg = fl_method_call_get_args(call);
  g_autoptr(FlValue) sonuc = nullptr;
  if (g_strcmp0(ad, "tema") == 0) {
    gboolean koyu = arg != nullptr &&
                    fl_value_get_type(arg) == FL_VALUE_TYPE_BOOL &&
                    fl_value_get_bool(arg);
    g_object_set(gtk_settings_get_default(),
                 "gtk-application-prefer-dark-theme", koyu, nullptr);
  } else if (g_strcmp0(ad, "surukle") == 0) {
    // Fare basılıyken çağrılır; Wayland'de GTK son basışı kendisi kullanır.
    GdkDisplay* ekran = gtk_widget_get_display(GTK_WIDGET(window));
    GdkDevice* fare = gdk_seat_get_pointer(gdk_display_get_default_seat(ekran));
    gint x = 0, y = 0;
    gdk_device_get_position(fare, nullptr, &x, &y);
    gtk_window_begin_move_drag(window, 1, x, y, GDK_CURRENT_TIME);
  } else if (g_strcmp0(ad, "boyutla") == 0) {
    // Kenar: "u" üst, "a" alt, "s" sol, "g" sağ; köşeler "us", "ug", "as", "ag".
    const gchar* k =
        arg != nullptr && fl_value_get_type(arg) == FL_VALUE_TYPE_STRING
            ? fl_value_get_string(arg)
            : "";
    GdkWindowEdge kenar = GDK_WINDOW_EDGE_SOUTH_EAST;
    if (g_strcmp0(k, "u") == 0) kenar = GDK_WINDOW_EDGE_NORTH;
    else if (g_strcmp0(k, "a") == 0) kenar = GDK_WINDOW_EDGE_SOUTH;
    else if (g_strcmp0(k, "s") == 0) kenar = GDK_WINDOW_EDGE_WEST;
    else if (g_strcmp0(k, "g") == 0) kenar = GDK_WINDOW_EDGE_EAST;
    else if (g_strcmp0(k, "us") == 0) kenar = GDK_WINDOW_EDGE_NORTH_WEST;
    else if (g_strcmp0(k, "ug") == 0) kenar = GDK_WINDOW_EDGE_NORTH_EAST;
    else if (g_strcmp0(k, "as") == 0) kenar = GDK_WINDOW_EDGE_SOUTH_WEST;
    GdkDisplay* ekran = gtk_widget_get_display(GTK_WIDGET(window));
    GdkDevice* fare = gdk_seat_get_pointer(gdk_display_get_default_seat(ekran));
    gint x = 0, y = 0;
    gdk_device_get_position(fare, nullptr, &x, &y);
    gtk_window_begin_resize_drag(window, kenar, 1, x, y, GDK_CURRENT_TIME);
  } else if (g_strcmp0(ad, "kucult") == 0) {
    gtk_window_iconify(window);
  } else if (g_strcmp0(ad, "buyut") == 0) {
    if (gtk_window_is_maximized(window)) {
      gtk_window_unmaximize(window);
    } else {
      gtk_window_maximize(window);
    }
  } else if (g_strcmp0(ad, "kapat") == 0) {
    gtk_window_close(window);
  } else if (g_strcmp0(ad, "buyuk") == 0) {
    sonuc = fl_value_new_bool(gtk_window_is_maximized(window));
  } else {
    g_autoptr(FlMethodResponse) yok =
        FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    fl_method_call_respond(call, yok, nullptr);
    return;
  }
  g_autoptr(FlMethodResponse) yanit =
      FL_METHOD_RESPONSE(fl_method_success_response_new(sonuc));
  fl_method_call_respond(call, yanit, nullptr);
}

// Büyütülünce ya da eski boyuna dönünce uygulamanın çubuğu simgesini değiştirir.
static gboolean pencere_durumu(GtkWidget* widget, GdkEventWindowState* olay,
                               gpointer user_data) {
  if (pencere_kanali != nullptr &&
      (olay->changed_mask & GDK_WINDOW_STATE_MAXIMIZED)) {
    g_autoptr(FlValue) buyuk = fl_value_new_bool(
        (olay->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0);
    fl_method_channel_invoke_method(pencere_kanali, "buyuk", buyuk, nullptr,
                                    nullptr, nullptr);
  }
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

  // Pencereyi uygulama kendisi çizer. GTK'ya boş bir başlık çubuğu verilir:
  // pencere "süslemeyi istemci çiziyor" kipinde kalır, böylece KDE kendi
  // çubuğunu eklemez. GTK'nın gölgesi, kenarlığı ve payı CSS ile sıfırlanır;
  // boyutlandırmayı
  // uygulamanın kenarları "boyutla" ile başlatır. (Saydam pencere ve yuvarlak
  // köşe denendi: Flutter'ın Linux çizimi köşeleri saydam bırakmıyor.)
  gtk_window_set_title(window, "LifeOS Atölye");
  GtkWidget* bos = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  // Gösterilmez: GTK görünen başlığa en az 1 piksel verir, üstte ince bir çizgi
  // kalıyordu.
  gtk_window_set_titlebar(window, bos);
  GdkScreen* ekran = gtk_window_get_screen(window);
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(
      css,
      "window.atolye { background: transparent; }"
      "window.atolye decoration { box-shadow: none; border: none; margin: 0;"
      " border-radius: 0; background: transparent; }"
      "window.atolye > box { min-height: 0; }",
      -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      ekran, GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  gtk_style_context_add_class(gtk_widget_get_style_context(GTK_WIDGET(window)),
                              "atolye");
  g_signal_connect(window, "window-state-event", G_CALLBACK(pencere_durumu),
                   nullptr);

  gtk_window_set_default_size(window, 1280, 720);

  // Pencere ikonu: paketin içindeki flutter_assets'ten.
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe != nullptr) {
    g_autofree gchar* dizin = g_path_get_dirname(exe);
    g_autofree gchar* ikon = g_build_filename(
        dizin, "data", "flutter_assets", "assets", "ikon", "ikon.png", nullptr);
    gtk_window_set_icon_from_file(window, ikon, nullptr);
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#121214");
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
  pencere_kanali = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "atolye/pencere",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(pencere_kanali, pencere_cagrisi,
                                            window, nullptr);
  masaustu_kur(window, view);
  pano_kur(view);
  birakma_kur(view);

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

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
