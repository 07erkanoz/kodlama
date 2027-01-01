import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Panodan yapıştırılan dosya: uygulamanın okuyabildiği bir yolda durur.
typedef PanoDosyasi = ({String ad, String yol, int boyut});

/// Panodaki resim ve dosyalar (Android: Pano.kt, Linux: linux/runner/pano.cc,
/// Windows: windows/runner/pano.cpp).
/// Flutter'ın kendi panosu yalnızca metin okur.
abstract final class Pano {
  static const _kanal = MethodChannel('atolye/pano');

  /// Bundan büyük dosya köprüye ek olarak gönderilemez.
  static const enBuyuk = 45 * 1024 * 1024;

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Android'in ek menüsünde "Panodaki resim" (kamera ve galeriyle birlikte).
  static bool get destekleniyor => _android;

  /// Mesaj kutusunda Yapıştır (Ctrl+V, menü) resim ve dosya da alır.
  static bool get yapistirilir =>
      _android ||
      !kIsWeb &&
          const {
            TargetPlatform.linux,
            TargetPlatform.windows,
          }.contains(defaultTargetPlatform);

  /// Panoda resim varsa önbelleğe kopyalanmış hali; yoksa null.
  static Future<PanoDosyasi?> resim() async {
    if (!destekleniyor) return null;
    try {
      final r = await _kanal.invokeMapMethod<String, Object?>('resim');
      return r == null ? null : _dosya(r);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Yapıştırılacak resim ya da dosyalar. Panoda metin varsa boştur: metin
  /// her zamanki gibi yapıştırılır.
  static Future<List<PanoDosyasi>> yapistirilacak() async {
    if (!yapistirilir) return const [];
    try {
      if (_android) {
        return await Clipboard.hasStrings() ? const [] : [?await resim()];
      }
      // Panonun sahibi yanıt vermezse bekleyen mesaj sonsuza dek beklemesin.
      final l = await _kanal
          .invokeListMethod<Map>('icerik')
          .timeout(const Duration(seconds: 10), onTimeout: () => null);
      return [for (final d in l ?? const <Map>[]) _dosya(d)];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  static PanoDosyasi _dosya(Map d) => (
    ad: '${d['ad']}',
    yol: '${d['yol']}',
    boyut: (d['boyut'] as num?)?.toInt() ?? 0,
  );
}
