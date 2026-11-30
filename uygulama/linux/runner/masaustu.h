#ifndef RUNNER_MASAUSTU_H_
#define RUNNER_MASAUSTU_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Linux masaüstü eklemeleri: sistem tepsisi (libayatana-appindicator) ve
// masaüstü bildirimleri (org.freedesktop.Notifications, D-Bus). Uygulama
// tarafı Android'dekiyle aynı "atolye/bildirim" kanalını kullanır; tepsi
// "atolye/tepsi" kanalıyla açılıp kapanır ve durumunu alır.
void masaustu_kur(GtkWindow* window, FlView* view);

#endif  // RUNNER_MASAUSTU_H_
