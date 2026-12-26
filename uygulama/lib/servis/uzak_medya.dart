import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Uzak masaüstünün videosu ve sesi, telefonun kendi çözücüsüyle
/// (UzakMedya.kt). Android dışında yok: orada görüntü parça parça gelir.
class UzakMedya {
  static const _kanal = MethodChannel('atolye/uzakmedya');

  static bool get destekleniyor =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Çözücü düşerse (ya da uygulama arkaya geçip yüzey giderse) çağrılır.
  static void hataDinle(void Function(String neden)? dinleyen) =>
      _kanal.setMethodCallHandler(
        dinleyen == null
            ? null
            : (c) async {
                if (c.method == 'videoHatasi') dinleyen('${c.arguments}');
              },
      );

  /// Görüntünün çizileceği doku.
  static Future<int> videoAc(int genislik, int yukseklik) async =>
      (await _kanal.invokeMethod<int>('videoAc', {
        'genislik': genislik,
        'yukseklik': yukseklik,
      }))!;

  /// Kareyi çözücüye verir; çözücüyü bekleyen kare sayısını döner.
  static Future<int> videoKare(int doku, Uint8List veri, bool anahtar) async =>
      await _kanal.invokeMethod<int>('videoKare', {
        'doku': doku,
        'veri': veri,
        'anahtar': anahtar,
      }) ??
      0;

  static Future<int> videoBekleyen(int doku) async =>
      await _kanal.invokeMethod<int>('videoBekleyen', {'doku': doku}) ?? 0;

  static Future<void> videoKapat(int doku) =>
      _kanal.invokeMethod('videoKapat', {'doku': doku});

  static Future<void> sesAc() => _kanal.invokeMethod('sesAc');

  static Future<void> sesPaketleri(List<Uint8List> paketler) =>
      _kanal.invokeMethod('sesPaketleri', {'paketler': paketler});

  static Future<void> sesKapat() => _kanal.invokeMethod('sesKapat');
}
