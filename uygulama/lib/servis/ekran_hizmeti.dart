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

  static Future<void> Function()? _durdur;
  static Future<void> Function(String kod, int? port)? _adbKodu;

  /// Ekrandaki şeritte "Durdur"a basılınca [f] çağrılır (köprüye ekran_durdur).
  static void durdurulunca(Future<void> Function() f) {
    _durdur = f;
    _dinle();
  }

  /// adb eşleştirme kodu Ayarlar'daki pencereden okununca ya da bildirimden
  /// yazılınca [f] çağrılır.
  static void adbKoduGelince(Future<void> Function(String kod, int? port) f) {
    _adbKodu = f;
    _dinle();
  }

  static void _dinle() {
    if (!destekleniyor) return;
    try {
      _kanal.setMethodCallHandler((c) async {
        if (c.method == 'durdur') await _durdur?.call();
        if (c.method == 'adb_kod') {
          final a = (c.arguments as Map).cast<String, dynamic>();
          await _adbKodu?.call(a['kod'] as String, a['port'] as int?);
        }
        return null;
      });
    } catch (_) {
      // Platform kanalı yok (birim testleri): şerit de yok, dinlenecek bir şey yok.
    }
  }

  /// Telefonun Erişilebilirlik ayarlarını açar.
  static Future<void> ayarAc() => _kanal.invokeMethod('ayarAc');

  /// Kablosuz hata ayıklama ayarını açar ve birkaç dakika eşleştirme kodunu
  /// bekler ([adbKoduGelince]). false: telefonda geliştirici seçenekleri kapalı.
  static Future<bool> adbEslemeBasla() async =>
      await _kanal.invokeMethod<bool>('adbEslemeBasla') ?? false;

  /// Eşleştirmenin sonucu: olduysa Atölye öne gelir, olmadıysa bildirim yeni
  /// kodu bekler.
  static Future<void> adbEslemeSonuc(bool tamam, [String metin = '']) =>
      _kanal.invokeMethod('adbEslemeSonuc', {'tamam': tamam, 'metin': metin});

  static Future<void> adbEslemeVazgec() =>
      _kanal.invokeMethod('adbEslemeVazgec');

  /// Kablosuz hata ayıklamanın durumu; [ac] ise (izin verilmişse) açar.
  static Future<({bool wifi, bool izin, bool acik})> kablosuzHataAyiklama({
    bool ac = false,
  }) async {
    final r = await _kanal.invokeMapMethod<String, dynamic>(
      'kablosuzHataAyiklama',
      {'ac': ac},
    );
    return (
      wifi: r?['wifi'] == true,
      izin: r?['izin'] == true,
      acik: r?['acik'] == true,
    );
  }

  /// Köprünün istediği işlem (goruntu, dokun, kaydir, yaz, tus).
  static Future<dynamic> cagir(String islem, Map<String, dynamic> arg) =>
      _kanal.invokeMethod(islem, arg);
}
