import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Uygulama genelinde tam ekran (Ayarlar › Görünüm): açıkken saat/bildirim ve
/// gezinme çubukları gizlenir, kenardan kaydırınca bir an görünür.
final tamEkran = ValueNotifier<bool>(false);

/// Sistem çubuklarını [tamEkran]'a göre ayarlar. Kendi tam ekranını açan
/// sayfalar (ör. Yankı) kapanırken bunu çağırıp kullanıcının seçimine döner.
Future<void> sistemCubuklariniUygula() => SystemChrome.setEnabledSystemUIMode(
  tamEkran.value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
);

AppLifecycleListener? _dinleyici;
_KlavyeGozcusu? _gozcu;

/// Açılışta bir kez: seçimi uygular; uygulamaya dönünce (Android bazen
/// çubukları geri getirir) yeniden uygular.
void tamEkranBaslat(bool acik) {
  tamEkran.value = acik;
  sistemCubuklariniUygula();
  _dinleyici ??= AppLifecycleListener(onResume: sistemCubuklariniUygula);
  if (_gozcu == null) {
    _gozcu = _KlavyeGozcusu();
    WidgetsBinding.instance.addObserver(_gozcu!);
    FocusManager.instance.addListener(_gozcu!.odakDegisti);
  }
}

/// Tam ekranda (immersiveSticky) Android klavye kapanınca alt boşluğu bazen
/// geri bildirmez: yazma kutusu klavyenin yerinde, yukarıda asılı kalır.
/// Klavye boşluğu değişince ya da yazı alanından çıkılınca çubuk kipi kısa
/// bir gecikmeyle yeniden uygulanır; Android pencere boşluklarını yeniden
/// gönderir ve kutu aşağı iner.
class _KlavyeGozcusu with WidgetsBindingObserver {
  Timer? _bekle;
  bool _yaziVardi = false;
  double _altBosluk = 0;
  DateTime _sonUygulama = DateTime(0);

  void _tazele() {
    if (!tamEkran.value) return;
    _bekle?.cancel();
    _bekle = Timer(const Duration(milliseconds: 350), () {
      _sonUygulama = DateTime.now();
      sistemCubuklariniUygula();
    });
  }

  /// Yalnız klavye boşluğu değişince; kendi yeniden uygulamamızın doğurduğu
  /// ölçü olayları döngü kurmasın diye bir saniye yok sayılır.
  @override
  void didChangeMetrics() {
    final g = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    if (g == null) return;
    final alt = g.viewInsets.bottom;
    if (alt == _altBosluk) return;
    _altBosluk = alt;
    if (DateTime.now().difference(_sonUygulama).inMilliseconds < 1000) return;
    _tazele();
  }

  void odakDegisti() {
    final yazi =
        FocusManager.instance.primaryFocus?.context?.widget is EditableText;
    if (_yaziVardi && !yazi) _tazele();
    _yaziVardi = yazi;
  }
}
