import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Köprüyle karşılıklı tanıma: anahtar hatta hiç gitmez.
///
/// Köprü kapalıyken portunu (ya da kopan tünelin ucunu) aynı cihazdaki başka
/// bir program tutabilir. Uygulama önce köprünün anahtarı bildiğini görür,
/// sonra kendisininkini kanıtlar. Bir kez kanıt veren köprüye, bir daha düz
/// anahtar gönderilmez; bu yöntemi bilmeyen eski köprüyle eskisi gibi konuşulur.
abstract final class Kanit {
  /// Bu önekli anahtarı kanıt verebilen bir uygulama ya da köprü üretmiştir:
  /// onunla düz anahtara hiç dönülmez.
  static const onek = 'ak1_';

  static final _kanitli = <String>{};
  static void Function(List<String>)? _yaz;
  static final _saatFarki = <String, Duration>{};
  static final _rastgele = Random.secure();

  /// Açılışta bir kez: kanıt verdiği bilinen anahtarların izleri ve yeni
  /// izlerin yazılacağı yer.
  static void sakla(List<String> kayit, void Function(List<String>) yaz) {
    _kanitli
      ..clear()
      ..addAll(kayit);
    _yaz = yaz;
  }

  static String _hmac(String token, String metin) =>
      '${Hmac(sha256, utf8.encode(token)).convert(utf8.encode(metin))}';

  static String iz(String token) => _hmac(token, 'atolye-iz').substring(0, 16);

  static bool kanitli(String token) =>
      token.startsWith(onek) || _kanitli.contains(iz(token));

  static void isaretle(String token) {
    if (token.isEmpty || kanitli(token)) return;
    _kanitli.add(iz(token));
    _yaz?.call(_kanitli.toList());
  }

  static String yeniSayi() => [
    for (var i = 0; i < 16; i++)
      _rastgele.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  /// İlk ileti: hangi anahtar olduğunu söyler, kendisini vermez.
  static Map<String, dynamic> selam(String token, String sayi) => {
    'op': 'selam',
    'iz': iz(token),
    'n': sayi,
  };

  /// Köprünün [yanit]ı doğruysa bizim kanıtımız; karşıdaki köprü değilse null.
  static String? yanitla(String token, String sayi, Object? yanit) {
    if (yanit is! Map || yanit['n'] is! String || yanit['kanit'] is! String) {
      return null;
    }
    final n = yanit['n'] as String, gelen = yanit['kanit'] as String;
    final beklenen = _hmac(token, 'kopru|$sayi|$n');
    if (gelen.length != beklenen.length) return null;
    var fark = 0;
    for (var i = 0; i < beklenen.length; i++) {
      fark |= beklenen.codeUnitAt(i) ^ gelen.codeUnitAt(i);
    }
    return fark == 0 ? _hmac(token, 'uygulama|$sayi|$n') : null;
  }

  /// Köprünün saati: imzadaki gün ona göredir, bu cihazın saati yanlış olsa da.
  static void saat(String token, Object? kopruSaati) {
    if (kopruSaati is! num) return;
    _saatFarki[iz(token)] = DateTime.fromMillisecondsSinceEpoch(
      (kopruSaati * 1000).round(),
    ).difference(DateTime.now());
  }

  /// Dosya adresindeki anahtar: yalnız [yol]daki dosyayı, birkaç gün açar.
  /// Gün boyunca aynı kalır (küçük resimler önbellekten gelir). Kanıt vermeyen
  /// eski köprüde null.
  static String? dosyaImzasi(String token, String islem, String yol) {
    if (!kanitli(token)) return null;
    final z = iz(token);
    final an = DateTime.now().add(_saatFarki[z] ?? Duration.zero);
    final gun = an.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    return 'i.$z.$gun.${_hmac(token, 'dosya|$islem|$gun|$yol')}';
  }
}
