#include "masaustu.h"

// app_indicator_* GTK3 yöntemleri kütüphanede "deprecated" işaretli ama
// KDE/GNOME tepsisi (StatusNotifier) için hâlâ tek yol.
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
#include <libayatana-appindicator/app-indicator.h>

#include <string>

// --- ortak durum

static GtkWindow* pencere = nullptr;
static FlMethodChannel* bildirim_kanali = nullptr;
static FlMethodChannel* tepsi_kanali = nullptr;
static GDBusConnection* oturum_veriyolu = nullptr;

// Atölye kimliği → masaüstü bildiriminin numarası (aynı kimlik güncellenir).
static GHashTable* bildirimler = nullptr;  // gint → guint32
// Masaüstü bildirim numarası → "oturum" (dokununca o oturum açılsın).
static GHashTable* bildirim_oturumu = nullptr;  // guint32 → gchar*

static AppIndicator* tepsi = nullptr;
static GtkWidget* tepsi_durum = nullptr;  // menüde tıklanmayan durum satırı
static gboolean tepside_kal = FALSE;
// Tepsi menüsünün yazıları: Dart seçilen dile göre "dil" ile gönderir.
static gchar* yazi_ac = g_strdup("Atölye'yi aç");
static gchar* yazi_yeni = g_strdup("Yeni oturum");
static gchar* yazi_cik = g_strdup("Çık");
static GtkWidget* oge_ac = nullptr;
static GtkWidget* oge_yeni = nullptr;
static GtkWidget* oge_cik = nullptr;

// Simge dosyası: paketin içindeki flutter_assets/assets/ikon/ikon.png.
static gchar* simge_klasoru() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) return nullptr;
  g_autofree gchar* dizin = g_path_get_dirname(exe);
  return g_build_filename(dizin, "data", "flutter_assets", "assets", "ikon",
                          nullptr);
}

static void pencereyi_goster() {
  if (pencere == nullptr) return;
  gtk_widget_show(GTK_WIDGET(pencere));
  gtk_window_deiconify(pencere);
  gtk_window_present(pencere);
}

// --- bildirimler (org.freedesktop.Notifications)

static void dart_cagir(FlMethodChannel* kanal, const gchar* yontem,
                       FlValue* arg) {
  if (kanal == nullptr) return;
  fl_method_channel_invoke_method(kanal, yontem, arg, nullptr, nullptr,
                                  nullptr);
}

// Eylem anahtarı: "ac\x1f<oturum>" ya da "karar\x1f<izin|hep|red>\x1f<oturum>\x1f<rid>".
static void eylem_geldi(GDBusConnection*, const gchar*, const gchar*,
                        const gchar*, const gchar* sinyal, GVariant* deger,
                        gpointer) {
  if (g_strcmp0(sinyal, "ActionInvoked") == 0) {
    guint32 no = 0;
    const gchar* anahtar = nullptr;
    g_variant_get(deger, "(u&s)", &no, &anahtar);
    if (!g_hash_table_contains(bildirim_oturumu, GUINT_TO_POINTER(no))) return;
    g_auto(GStrv) p = g_strsplit(anahtar, "\x1f", 4);
    if (g_strcmp0(p[0], "karar") == 0 && g_strv_length(p) == 4) {
      g_autoptr(FlValue) m = fl_value_new_map();
      fl_value_set_string_take(m, "karar", fl_value_new_string(p[1]));
      fl_value_set_string_take(m, "oturum", fl_value_new_string(p[2]));
      fl_value_set_string_take(m, "rid", fl_value_new_string(p[3]));
      dart_cagir(bildirim_kanali, "karar", m);
    } else {
      // "default" ya da "ac": pencereyi öne getir, oturumu aç.
      const gchar* oturum = static_cast<const gchar*>(
          g_hash_table_lookup(bildirim_oturumu, GUINT_TO_POINTER(no)));
      pencereyi_goster();
      if (oturum != nullptr && *oturum) {
        g_autoptr(FlValue) v = fl_value_new_string(oturum);
        dart_cagir(bildirim_kanali, "acildi", v);
      }
    }
  } else if (g_strcmp0(sinyal, "NotificationClosed") == 0) {
    guint32 no = 0, neden = 0;
    g_variant_get(deger, "(uu)", &no, &neden);
    g_hash_table_remove(bildirim_oturumu, GUINT_TO_POINTER(no));
  }
}

static const gchar* metin(FlValue* m, const gchar* ad) {
  FlValue* v = fl_value_lookup_string(m, ad);
  return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(v)
             : nullptr;
}

static void bildirim_goster(FlValue* m) {
  if (oturum_veriyolu == nullptr) return;
  FlValue* k = fl_value_lookup_string(m, "kimlik");
  gint kimlik = k != nullptr ? static_cast<gint>(fl_value_get_int(k)) : 0;
  const gchar* baslik = metin(m, "baslik");
  const gchar* govde = metin(m, "metin");
  const gchar* oturum = metin(m, "oturum");
  const gchar* rid = metin(m, "rid");
  FlValue* o = fl_value_lookup_string(m, "onemli");
  gboolean onemli = o != nullptr && fl_value_get_bool(o);

  guint32 eski = GPOINTER_TO_UINT(
      g_hash_table_lookup(bildirimler, GINT_TO_POINTER(kimlik)));

  GVariantBuilder eylemler;
  g_variant_builder_init(&eylemler, G_VARIANT_TYPE("as"));
  g_autofree gchar* ac = g_strconcat("ac\x1f", oturum ? oturum : "", nullptr);
  g_variant_builder_add(&eylemler, "s", "default");
  g_variant_builder_add(&eylemler, "s", "Aç");
  if (rid != nullptr && oturum != nullptr) {
    const char* kararlar[][2] = {
        {"izin", "İzin ver"}, {"hep", "Bu oturumda hep"}, {"red", "Reddet"}};
    for (auto& k2 : kararlar) {
      g_autofree gchar* a =
          g_strjoin("\x1f", "karar", k2[0], oturum, rid, nullptr);
      g_variant_builder_add(&eylemler, "s", a);
      g_variant_builder_add(&eylemler, "s", k2[1]);
    }
  } else {
    g_variant_builder_add(&eylemler, "s", ac);
    g_variant_builder_add(&eylemler, "s", "Oturumu aç");
  }

  GVariantBuilder ipuclari;
  g_variant_builder_init(&ipuclari, G_VARIANT_TYPE("a{sv}"));
  // Onay bekleyen bildirim kendiliğinden kaybolmasın (kritik): karar verilene dek durur.
  g_variant_builder_add(&ipuclari, "{sv}", "urgency",
                        g_variant_new_byte(onemli ? 2 : 1));
  g_variant_builder_add(&ipuclari, "{sv}", "desktop-entry",
                        g_variant_new_string("tr.com.lifeos.atolye"));
  g_variant_builder_add(&ipuclari, "{sv}", "category",
                        g_variant_new_string(rid ? "im.received" : "transfer.complete"));
  g_autofree gchar* klasor = simge_klasoru();
  g_autofree gchar* simge =
      klasor ? g_build_filename(klasor, "ikon.png", nullptr) : nullptr;
  if (simge != nullptr) {
    g_variant_builder_add(&ipuclari, "{sv}", "image-path",
                          g_variant_new_string(simge));
  }

  g_autoptr(GError) hata = nullptr;
  g_autoptr(GVariant) sonuc = g_dbus_connection_call_sync(
      oturum_veriyolu, "org.freedesktop.Notifications",
      "/org/freedesktop/Notifications", "org.freedesktop.Notifications",
      "Notify",
      g_variant_new("(susssasa{sv}i)", "LifeOS Atölye", eski,
                    simge ? simge : "tr.com.lifeos.atolye", baslik ? baslik : "",
                    govde ? govde : "", &eylemler, &ipuclari,
                    onemli ? 0 : -1),
      G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 3000, nullptr, &hata);
  if (sonuc == nullptr) return;
  guint32 no = 0;
  g_variant_get(sonuc, "(u)", &no);
  g_hash_table_insert(bildirimler, GINT_TO_POINTER(kimlik),
                      GUINT_TO_POINTER(no));
  g_hash_table_insert(bildirim_oturumu, GUINT_TO_POINTER(no),
                      g_strdup(oturum ? oturum : ""));
}

static void bildirim_iptal(gint kimlik) {
  guint32 no = GPOINTER_TO_UINT(
      g_hash_table_lookup(bildirimler, GINT_TO_POINTER(kimlik)));
  if (no == 0 || oturum_veriyolu == nullptr) return;
  g_dbus_connection_call(oturum_veriyolu, "org.freedesktop.Notifications",
                         "/org/freedesktop/Notifications",
                         "org.freedesktop.Notifications", "CloseNotification",
                         g_variant_new("(u)", no), nullptr,
                         G_DBUS_CALL_FLAGS_NONE, -1, nullptr, nullptr, nullptr);
  g_hash_table_remove(bildirimler, GINT_TO_POINTER(kimlik));
}

static void tepsi_durumu(const gchar* yazi);

static void bildirim_cagrisi(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* ad = fl_method_call_get_name(call);
  FlValue* arg = fl_method_call_get_args(call);
  g_autoptr(FlValue) sonuc = nullptr;
  if (g_strcmp0(ad, "goster") == 0 && arg != nullptr &&
      fl_value_get_type(arg) == FL_VALUE_TYPE_MAP) {
    bildirim_goster(arg);
  } else if (g_strcmp0(ad, "iptal") == 0 && arg != nullptr) {
    FlValue* k = fl_value_lookup_string(arg, "kimlik");
    if (k != nullptr) bildirim_iptal(static_cast<gint>(fl_value_get_int(k)));
  } else if (g_strcmp0(ad, "izinVar") == 0 || g_strcmp0(ad, "izinIste") == 0) {
    sonuc = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(ad, "servis") == 0 && arg != nullptr) {
    // Android'in kalıcı "çalışıyor" bildirimi masaüstünde tepsinin durum satırıdır.
    FlValue* c = fl_value_lookup_string(arg, "calisiyor");
    const gchar* baslik = metin(arg, "baslik");
    const gchar* govde = metin(arg, "metin");
    g_autofree gchar* yazi =
        c != nullptr && fl_value_get_bool(c) && baslik && *baslik
            ? (govde && *govde ? g_strdup_printf("%s · %s", baslik, govde)
                               : g_strdup(baslik))
            : g_strdup("LifeOS Atölye");
    tepsi_durumu(yazi);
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

// --- sistem tepsisi

static void tepsi_ac(GtkMenuItem*, gpointer) { pencereyi_goster(); }

static void tepsi_yeni(GtkMenuItem*, gpointer) {
  pencereyi_goster();
  g_autoptr(FlValue) v = fl_value_new_string("yeni");
  dart_cagir(bildirim_kanali, "eylem", v);
}

// Kapatmayı Flutter karşılar (pencere kapanınca uygulamaya "çıkılsın mı" sorulur;
// tepside kalma açıksa uygulama "gizle" der). Tepsiden "Çık" doğrudan çıkar.
static void tepsi_cik(GtkMenuItem*, gpointer) {
  g_application_quit(g_application_get_default());
}

static void tepsi_durumu(const gchar* yazi) {
  if (tepsi_durum != nullptr) {
    gtk_menu_item_set_label(GTK_MENU_ITEM(tepsi_durum), yazi);
  }
  if (tepsi != nullptr) app_indicator_set_title(tepsi, yazi);
}

static void tepsiyi_kur() {
  if (tepsi != nullptr) return;
  g_autofree gchar* klasor = simge_klasoru();
  tepsi = app_indicator_new("tr.com.lifeos.atolye", "ikon",
                            APP_INDICATOR_CATEGORY_APPLICATION_STATUS);
  if (klasor != nullptr) app_indicator_set_icon_theme_path(tepsi, klasor);
  app_indicator_set_icon_full(tepsi, "ikon", "LifeOS Atölye");
  app_indicator_set_title(tepsi, "LifeOS Atölye");

  GtkWidget* menu = gtk_menu_new();
  GtkWidget* ac = oge_ac = gtk_menu_item_new_with_label(yazi_ac);
  g_signal_connect(ac, "activate", G_CALLBACK(tepsi_ac), nullptr);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), ac);
  tepsi_durum = gtk_menu_item_new_with_label("LifeOS Atölye");
  gtk_widget_set_sensitive(tepsi_durum, FALSE);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), tepsi_durum);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  GtkWidget* yeni = oge_yeni = gtk_menu_item_new_with_label(yazi_yeni);
  g_signal_connect(yeni, "activate", G_CALLBACK(tepsi_yeni), nullptr);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), yeni);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  GtkWidget* cik = oge_cik = gtk_menu_item_new_with_label(yazi_cik);
  g_signal_connect(cik, "activate", G_CALLBACK(tepsi_cik), nullptr);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), cik);
  gtk_widget_show_all(menu);
  app_indicator_set_menu(tepsi, GTK_MENU(menu));
  // Sol tık (destekleyen panellerde) pencereyi açsın.
  app_indicator_set_secondary_activate_target(tepsi, ac);
}

static void tepsi_cagrisi(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* ad = fl_method_call_get_name(call);
  FlValue* arg = fl_method_call_get_args(call);
  if (g_strcmp0(ad, "gizle") == 0) {
    if (pencere != nullptr) gtk_widget_hide(GTK_WIDGET(pencere));
  } else if (g_strcmp0(ad, "dil") == 0 && arg != nullptr &&
             fl_value_get_type(arg) == FL_VALUE_TYPE_MAP) {
    struct {
      const gchar* anahtar;
      gchar** yazi;
      GtkWidget** oge;
    } yazilar[] = {{"ac", &yazi_ac, &oge_ac},
                   {"yeni", &yazi_yeni, &oge_yeni},
                   {"cik", &yazi_cik, &oge_cik}};
    for (auto& y : yazilar) {
      FlValue* v = fl_value_lookup_string(arg, y.anahtar);
      if (v == nullptr || fl_value_get_type(v) != FL_VALUE_TYPE_STRING) continue;
      g_free(*y.yazi);
      *y.yazi = g_strdup(fl_value_get_string(v));
      if (*y.oge != nullptr) gtk_menu_item_set_label(GTK_MENU_ITEM(*y.oge), *y.yazi);
    }
  } else if (g_strcmp0(ad, "kur") == 0) {
    tepside_kal = arg != nullptr &&
                  fl_value_get_type(arg) == FL_VALUE_TYPE_BOOL &&
                  fl_value_get_bool(arg);
    if (tepside_kal) {
      tepsiyi_kur();
      app_indicator_set_status(tepsi, APP_INDICATOR_STATUS_ACTIVE);
    } else if (tepsi != nullptr) {
      app_indicator_set_status(tepsi, APP_INDICATOR_STATUS_PASSIVE);
    }
  }
  g_autoptr(FlMethodResponse) yanit =
      FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  fl_method_call_respond(call, yanit, nullptr);
}

void masaustu_kur(GtkWindow* window, FlView* view) {
  pencere = window;
  bildirimler = g_hash_table_new(g_direct_hash, g_direct_equal);
  bildirim_oturumu =
      g_hash_table_new_full(g_direct_hash, g_direct_equal, nullptr, g_free);
  oturum_veriyolu = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (oturum_veriyolu != nullptr) {
    g_dbus_connection_signal_subscribe(
        oturum_veriyolu, "org.freedesktop.Notifications",
        "org.freedesktop.Notifications", nullptr,
        "/org/freedesktop/Notifications", nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
        eylem_geldi, nullptr, nullptr);
  }
  FlBinaryMessenger* ileti =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  bildirim_kanali =
      fl_method_channel_new(ileti, "atolye/bildirim", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(bildirim_kanali, bildirim_cagrisi,
                                            nullptr, nullptr);
  tepsi_kanali =
      fl_method_channel_new(ileti, "atolye/tepsi", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(tepsi_kanali, tepsi_cagrisi,
                                            nullptr, nullptr);
}
