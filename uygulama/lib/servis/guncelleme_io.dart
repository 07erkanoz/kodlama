import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../dil/dil.dart';
import 'indirme_io.dart';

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

/// Kurulacak dosyayı önbelleğe indirir (Android'de yükleyici onu FileProvider'ın
/// "derleme/" yolundan alır) ve [sha256] verildiyse doğrular; eşleşmezse siler ve hata verir.
/// Yarım kalan indirme, uygulama kapansa da kaldığı yerden sürer; inmiş sürüm
/// yeniden inmez.
Future<String> surumuIndir(
  Uri adres,
  String? sha256, {
  void Function(double? oran)? ilerleme,
}) async {
  // Sürümün kendi klasörü: adres sürüm numarasını taşır.
  final i = Indirmeler.al(
    '$adres',
    'atolye-guncelleme.${Platform.isWindows ? 'exe' : 'apk'}',
  );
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
      throw StateError(tx('indirilen dosya doğrulanamadı (SHA-256 eşleşmedi)'));
    }
  }
  await Indirmeler.eskileriniSil(i.ad, kalsin: yol);
  return yol;
}

/// Kurulum dosyası (windows/kurulum/atolye.iss) kaldırıcısını uygulamanın yanına
/// koyar.
final bool kurulumlaKuruldu =
    Platform.isWindows &&
    File('${File(Platform.resolvedExecutable).parent.path}\\unins000.exe')
        .existsSync();

/// Kurulumu başlatıp uygulamayı kapatır: açıkken dosyaları değiştirilemez.
/// Kurulum yalnız ilerlemeyi gösterir, soru sormaz; bitince Atölye'yi açar.
Future<void> windowsKur(String yol) async {
  await Process.start(yol, const [
    '/SILENT',
    '/SUPPRESSMSGBOXES',
    '/NORESTART',
    '/YENIDENAC=1',
  ], mode: ProcessStartMode.detached);
  exit(0);
}

ByteConversionSink _ozetci(Sink<Digest> hedef) =>
    sha256.startChunkedConversion(hedef);

/// crypto paketinin özet toplayıcısı (convert'in AccumulatorSink'i yerine
/// bağımlılık eklememek için küçük bir eşdeğer).
class AccumulatorSink<T> implements Sink<T> {
  final events = <T>[];
  @override
  void add(T event) => events.add(event);
  @override
  void close() {}
}
