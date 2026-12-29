#ifndef RUNNER_PANO_H_
#define RUNNER_PANO_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// "atolye/pano" kanalı: mesaj kutusuna yapıştırılacak resim ya da dosyalar.
// Flutter'ın panosu yalnızca metin okur.
void pano_kur(FlView* view);

// "atolye/paylas" kanalı: dosya yöneticisinden sürüklenip pencereye bırakılan
// dosya ve klasörler.
void birakma_kur(FlView* view);

#endif  // RUNNER_PANO_H_
