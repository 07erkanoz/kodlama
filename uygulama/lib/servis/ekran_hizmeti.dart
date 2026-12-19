import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Telefon kontrolü: Android'deki Atölye erişilebilirlik hizmeti (EkranHizmeti.kt).
/// Köprü (telefondaki Termux) ajanların ekran isteklerini "cihaz_istek" olayıyla
/// gönderir; uygulama bunları bu kanaldan hizmete iletir.
class EkranHizmeti {
  EkranHizmeti._();

  static const _kanal = MethodChannel('atolye/ekran');

  static bool get destekleniyor =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// {etkin: hizmet açık mı, surum: Android API düzeyi}
  static Future<Map<String, dynamic>> durum() async {
    if (!destekleniyor) return const {'etkin': false};
    final r = await _kanal.invokeMapMethod<String, dynamic>('durum');
    return r ?? const {'etkin': false};
  }

  /// Ekrandaki şeritte "Durdur"a basılınca [f] çağrılır (köprüye ekran_durdur).
  static void durdurulunca(Future<void> Function() f) {
    if (!destekleniyor) return;
    try {
      _kanal.setMethodCallHandler((c) async {
        if (c.method == 'durdur') await f();
        return null;
      });
    } catch (_) {
      // Platform kanalı yok (birim testleri): şerit de yok, dinlenecek bir şey yok.
    }
  }

  /// Telefonun Erişilebilirlik ayarlarını açar.
  static Future<void> ayarAc() => _kanal.invokeMethod('ayarAc');

  /// Geliştirici seçeneklerini açar (bölünmüş ekrandaysa yan tarafta).
  static Future<void> gelistiriciAc() => _kanal.invokeMethod('gelistiriciAc');

  /// Köprünün istediği işlem (goruntu, dokun, kaydir, yaz, tus).
  static Future<dynamic> cagir(String islem, Map<String, dynamic> arg) =>
      _kanal.invokeMethod(islem, arg);
}
