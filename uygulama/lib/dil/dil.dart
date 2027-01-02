import 'package:flutter/widgets.dart';

import 'en.dart';

/// Uygulamanın görünen adı; cümle içinde kısaca "Atölye".
const uygulamaAdi = 'LifeOS Atölye';

/// Uygulamanın dili. Metinler kaynakta Türkçe yazılır ve [tx] ile sarılır;
/// İngilizce seçiliyse karşılığı [ingilizceMetinler]'den gelir (yoksa Türkçe
/// kalır). Seçim: 'sistem' (cihazın dili Türkçeyse Türkçe, değilse
/// İngilizce), 'tr' ya da 'en'.
class Dil {
  Dil._();

  static String secim = 'sistem';
  static String kod = 'tr';

  static bool get ingilizce => kod == 'en';

  /// Cihazın dilinden: Türkçe dışındaki her dil İngilizceye düşer.
  static String get sistemDili =>
      WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'tr'
      ? 'tr'
      : 'en';

  /// Seçimi uygular; dil değiştiyse true.
  static bool ayarla(String s) {
    secim = (s == 'tr' || s == 'en') ? s : 'sistem';
    final yeni = secim == 'sistem' ? sistemDili : secim;
    final degisti = yeni != kod;
    kod = yeni;
    return degisti;
  }

  /// Dil değişince bütün ekranlar yeniden çizilir (açık sayfalar dahil,
  /// durum kaybolmadan).
  static void hepsiniYenile() {
    void gez(Element e) {
      e.markNeedsBuild();
      e.visitChildren(gez);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(gez);
  }
}

/// Çevrilebilir metin. [tr] Türkçe asıl metindir ve İngilizce tablonun
/// anahtarıdır; değişkenler `{ad}` biçiminde yazılır ve [p] ile doldurulur:
/// `tx('{n} dosya okudu', {'n': n})`.
String tx(String tr, [Map<String, Object?>? p]) {
  var s = Dil.kod == 'en' ? (ingilizceMetinler[tr] ?? tr) : tr;
  if (p != null) {
    for (final e in p.entries) {
      s = s.replaceAll('{${e.key}}', '${e.value}');
    }
  }
  return s;
}
