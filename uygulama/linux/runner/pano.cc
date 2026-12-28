#include "pano.h"

#include <glib/gstdio.h>

// Panoda ne olduğuna sırayla bakılır: dosya yöneticisinden kopyalanan
// dosyalar, düz metin (Flutter kendisi yapıştırır: boş liste döner), resim.
// Bütün istekler eşzamansızdır; panonun sahibi yanıt vermese de arayüz donmaz.
struct Istek {
  FlMethodCall* cagri;
  gboolean metin;
  GdkAtom resim;           // olduğu gibi alınacak resim türü
  const gchar* uzanti;     // null: böyle bir tür yok
  gboolean cevrilebilir;   // GTK'nın PNG'ye çevirebileceği başka bir resim
};

static FlMethodChannel* pano_kanali = nullptr;

static void ekle(FlValue* liste, const gchar* yol) {
  GStatBuf bilgi;
  if (g_stat(yol, &bilgi) != 0 || !S_ISREG(bilgi.st_mode)) return;
  g_autofree gchar* ad = g_path_get_basename(yol);
  // Flutter yalnız UTF-8 yazı taşır.
  if (!g_utf8_validate(yol, -1, nullptr)) return;
  FlValue* d = fl_value_new_map();
  fl_value_set_string_take(d, "ad", fl_value_new_string(ad));
  fl_value_set_string_take(d, "yol", fl_value_new_string(yol));
  fl_value_set_string_take(d, "boyut", fl_value_new_int(bilgi.st_size));
  fl_value_append_take(liste, d);
}

static void bitir(Istek* i, FlValue* liste) {
  g_autoptr(FlMethodResponse) yanit =
      FL_METHOD_RESPONSE(fl_method_success_response_new(liste));
  fl_method_call_respond(i->cagri, yanit, nullptr);
  g_object_unref(i->cagri);
  g_free(i);
}

static void bos_bitir(Istek* i) {
  g_autoptr(FlValue) bos = fl_value_new_list();
  bitir(i, bos);
}

// Yapıştırılan resimler önbellekte durur; bir günden eskiler silinir.
static gchar* yeni_dosya(const gchar* uzanti) {
  g_autofree gchar* klasor =
      g_build_filename(g_get_user_cache_dir(), APPLICATION_ID, "pano", nullptr);
  if (g_mkdir_with_parents(klasor, 0700) != 0) return nullptr;
  const gint64 simdi = g_get_real_time();
  if (GDir* d = g_dir_open(klasor, 0, nullptr)) {
    while (const gchar* ad = g_dir_read_name(d)) {
      if (!g_str_has_prefix(ad, "pano_")) continue;
      g_autofree gchar* yol = g_build_filename(klasor, ad, nullptr);
      GStatBuf bilgi;
      if (g_lstat(yol, &bilgi) == 0 && S_ISREG(bilgi.st_mode) &&
          simdi / G_USEC_PER_SEC - bilgi.st_mtime > 24 * 60 * 60) {
        g_unlink(yol);
      }
    }
    g_dir_close(d);
  }
  g_autofree gchar* ad =
      g_strdup_printf("pano_%" G_GINT64_FORMAT ".%s", simdi / 1000, uzanti);
  return g_build_filename(klasor, ad, nullptr);
}

static void yaz_bitir(Istek* i, const gchar* veri, gsize boy,
                      const gchar* uzanti) {
  g_autoptr(FlValue) liste = fl_value_new_list();
  g_autofree gchar* yol = boy > 0 ? yeni_dosya(uzanti) : nullptr;
  if (yol != nullptr &&
      g_file_set_contents_full(yol, veri, boy, G_FILE_SET_CONTENTS_CONSISTENT,
                               0600, nullptr)) {
    ekle(liste, yol);
  }
  bitir(i, liste);
}

static void cevrilen_geldi(GtkClipboard*, GdkPixbuf* resim, gpointer veri) {
  Istek* i = static_cast<Istek*>(veri);
  g_autofree gchar* png = nullptr;
  gsize boy = 0;
  if (resim == nullptr ||
      !gdk_pixbuf_save_to_buffer(resim, &png, &boy, "png", nullptr, nullptr)) {
    bos_bitir(i);
    return;
  }
  yaz_bitir(i, png, boy, "png");
}

static void resim_geldi(GtkClipboard*, GtkSelectionData* gelen,
                        gpointer veri) {
  Istek* i = static_cast<Istek*>(veri);
  gint boy = 0;
  const guchar* bayt = gtk_selection_data_get_data_with_length(gelen, &boy);
  if (bayt == nullptr || boy <= 0) {
    bos_bitir(i);
    return;
  }
  yaz_bitir(i, reinterpret_cast<const gchar*>(bayt), boy, i->uzanti);
}

static void dosyadan_sonra(GtkClipboard* pano, Istek* i) {
  if (i->metin) {
    bos_bitir(i);
  } else if (i->uzanti != nullptr) {
    gtk_clipboard_request_contents(pano, i->resim, resim_geldi, i);
  } else if (i->cevrilebilir) {
    gtk_clipboard_request_image(pano, cevrilen_geldi, i);
  } else {
    bos_bitir(i);
  }
}

static void adresler_geldi(GtkClipboard* pano, gchar** adresler,
                           gpointer veri) {
  Istek* i = static_cast<Istek*>(veri);
  g_autoptr(FlValue) liste = fl_value_new_list();
  for (gchar** a = adresler; a != nullptr && *a != nullptr; a++) {
    g_autofree gchar* makine = nullptr;
    g_autofree gchar* yol = g_filename_from_uri(*a, &makine, nullptr);
    // Başka makinedeki dosyanın yolu burada başka bir dosyayı gösterebilir.
    const gboolean yerel = makine == nullptr || *makine == '\0' ||
                           g_ascii_strcasecmp(makine, "localhost") == 0 ||
                           g_ascii_strcasecmp(makine, g_get_host_name()) == 0;
    if (yol != nullptr && yerel) ekle(liste, yol);
  }
  if (fl_value_get_length(liste) > 0) {
    bitir(i, liste);
  } else {
    dosyadan_sonra(pano, i);
  }
}

static void turler_geldi(GtkClipboard* pano, GdkAtom* turler, gint say,
                         gpointer veri) {
  Istek* i = static_cast<Istek*>(veri);
  if (turler == nullptr || say <= 0) {
    bos_bitir(i);
    return;
  }
  static const struct {
    const gchar* tur;
    const gchar* uzanti;
  } olduguGibi[] = {{"image/png", "png"},
                    {"image/jpeg", "jpg"},
                    {"image/webp", "webp"},
                    {"image/gif", "gif"}};
  for (const auto& o : olduguGibi) {
    GdkAtom aranan = gdk_atom_intern_static_string(o.tur);
    for (gint n = 0; n < say && i->uzanti == nullptr; n++) {
      if (turler[n] == aranan) {
        i->resim = aranan;
        i->uzanti = o.uzanti;
      }
    }
  }
  i->metin = gtk_targets_include_text(turler, say);
  i->cevrilebilir = gtk_targets_include_image(turler, say, FALSE);
  if (gtk_targets_include_uri(turler, say)) {
    gtk_clipboard_request_uris(pano, adresler_geldi, i);
  } else {
    dosyadan_sonra(pano, i);
  }
}

static void pano_cagrisi(FlMethodChannel*, FlMethodCall* cagri, gpointer) {
  if (g_strcmp0(fl_method_call_get_name(cagri), "icerik") != 0) {
    g_autoptr(FlMethodResponse) yok =
        FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    fl_method_call_respond(cagri, yok, nullptr);
    return;
  }
  Istek* i = g_new0(Istek, 1);
  i->cagri = FL_METHOD_CALL(g_object_ref(cagri));
  gtk_clipboard_request_targets(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD),
                                turler_geldi, i);
}

void pano_kur(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  pano_kanali = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "atolye/pano",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(pano_kanali, pano_cagrisi, nullptr,
                                            nullptr);
}
