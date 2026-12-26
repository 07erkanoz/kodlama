import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../dil/dil.dart';
import 'indirme_io.dart';
import 'termux_indir_io.dart' show AccumulatorSink;

/// Deponun son sürümleri (GitHub API, giriş gerekmez).
Future<List<dynamic>> surumleriGetir(String depo) async {
  final h = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final istek = await h.getUrl(
      Uri.parse('https://api.github.com/repos/$depo/releases?per_page=10'),
    );
    istek.headers
      ..set(HttpHeaders.userAgentHeader, 'Atolye')
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final yanit = await istek.close();
    if (yanit.statusCode != 200) {
      throw HttpException(tx('GitHub yanıtı {k}', {'k': yanit.statusCode}));
    }
    return jsonDecode(await yanit.transform(utf8.decoder).join())
        as List<dynamic>;
  } finally {
    h.close();
  }
}

/// APK'yı önbelleğe indirir (yükleyici FileProvider'ın "derleme/" yolundan
/// alır) ve [sha256] verildiyse doğrular; eşleşmezse siler ve hata verir.
/// Yarım kalan indirme, uygulama kapansa da kaldığı yerden sürer; inmiş sürüm
/// yeniden inmez.
Future<String> surumuIndir(
  Uri adres,
  String? sha256, {
  void Function(double? oran)? ilerleme,
}) async {
  // Sürümün kendi klasörü: adres sürüm numarasını taşır.
  final i = Indirmeler.al('$adres', 'atolye-guncelleme.apk');
  void dinle() => ilerleme?.call(i.oran);
  i.addListener(dinle);
  final String yol;
  try {
    yol = await Indirmeler.indir(i, () => adres);
  } finally {
    i.removeListener(dinle);
  }
  if (sha256 != null) {
    final ozet = AccumulatorSink<Digest>();
    final ozetci = _ozetci(ozet);
    await for (final p in File(yol).openRead()) {
      ozetci.add(p);
    }
    ozetci.close();
    if (ozet.events.single.toString() != sha256) {
      await File(yol).delete();
      throw StateError(tx('İndirilen APK doğrulanamadı (SHA-256 eşleşmedi)'));
    }
  }
  await Indirmeler.eskileriniSil(i.ad, kalsin: yol);
  return yol;
}

ByteConversionSink _ozetci(Sink<Digest> hedef) =>
    sha256.startChunkedConversion(hedef);
