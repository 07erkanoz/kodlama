import 'package:flutter/services.dart';

/// Ajanların telefon araçları (TelefonAraclari.kt): kamera, pano, konum, SMS…
/// İş köprüden "cihaz_istek" olayıyla gelir; eksik izni Android sorar.
class TelefonAraclari {
  TelefonAraclari._();

  static const _kanal = MethodChannel('atolye/araclar');

  /// [rid]: köprünün isteği, [iptal] bununla durdurur; [sure]: köprünün
  /// bekleyeceği saniye, sonra iş kendiliğinden bırakılır.
  static Future<Map<String, dynamic>> yap(
    Map<String, dynamic> arg, {
    String? rid,
    int? sure,
  }) async =>
      await _kanal.invokeMapMethod<String, dynamic>('yap', {
        ...arg,
        '_rid': ?rid,
        '_sure': ?sure,
      }) ??
      const {};

  static Future<void> iptal(String rid) =>
      _kanal.invokeMethod<void>('iptal', {'rid': rid});

  static Map<String, String>? _cihaz;

  /// Bu telefonun değişmeyen kimliği ve adı: köprüye birden çok telefon
  /// bağlıyken iş, onay hangisi için verildiyse ona gider.
  static Future<Map<String, String>?> cihaz() async {
    try {
      return _cihaz ??= await _kanal.invokeMapMethod<String, String>('cihaz');
    } catch (_) {
      return null; // kanal yok (birim testleri)
    }
  }

  /// İzin grubu → verildi mi (gösterileceği sırayla).
  static Future<Map<String, bool>> izinler() async =>
      await _kanal.invokeMapMethod<String, bool>('izinler') ?? const {};

  /// İzni Android'e sordurur; verilmezse [PlatformException].
  static Future<Map<String, bool>> izinIste(String grup) async =>
      await _kanal.invokeMapMethod<String, bool>('izinIste', {'grup': grup}) ??
      const {};
}
