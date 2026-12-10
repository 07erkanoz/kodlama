import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../dil/dil.dart';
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
///
/// Mobil ağda 100 MB'lık indirme sık takılır ya da kopar: 30 sn veri gelmezse
/// bağlantı bırakılır ve indirme kaldığı yerden (HTTP Range) sürer; en çok
/// [deneme] kez. Baştan başlamak gerekmez.
Future<String> surumuIndir(
  Uri adres,
  String? sha256, {
  void Function(double? oran)? ilerleme,
  int deneme = 8,
}) async {
  final klasor = Directory('${(await getTemporaryDirectory()).path}/derleme');
  if (await klasor.exists()) await klasor.delete(recursive: true);
  await klasor.create(recursive: true);
  final hedef = File('${klasor.path}/atolye-guncelleme.apk');
  await surdurerekIndir(adres, hedef, ilerleme: ilerleme, deneme: deneme);
  if (sha256 != null) {
    final ozet = AccumulatorSink<Digest>();
    final ozetci = _ozetci(ozet);
    await for (final p in hedef.openRead()) {
      ozetci.add(p);
    }
    ozetci.close();
    if (ozet.events.single.toString() != sha256) {
      await hedef.delete();
      throw StateError(tx('İndirilen APK doğrulanamadı (SHA-256 eşleşmedi)'));
    }
  }
  return hedef.path;
}

/// [adres]i [hedef]e indirir; takılır ya da koparsa kaldığı yerden sürer.
/// Yönlendirmeler (GitHub → depolama) elle izlenir: Range başlığı son adrese
/// de gitsin.
Future<void> surdurerekIndir(
  Uri adres,
  File hedef, {
  void Function(double? oran)? ilerleme,
  int deneme = 8,
  Duration sessizlik = const Duration(seconds: 30),
  Duration bekleme = const Duration(seconds: 2),
}) async {
  var gelen = 0;
  int? toplam;
  var sonOran = -1.0;
  Object? sonHata;
  for (var i = 0; i < deneme; i++) {
    if (i > 0) {
      await Future<void>.delayed(bekleme * math.min(i, 5));
    }
    final h = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 15);
    IOSink? yazici;
    try {
      var u = adres;
      late HttpClientResponse yanit;
      for (var y = 0; ; y++) {
        final istek = await h.getUrl(u);
        istek.followRedirects = false;
        istek.headers.set(HttpHeaders.userAgentHeader, 'Atolye');
        if (gelen > 0) {
          istek.headers.set(HttpHeaders.rangeHeader, 'bytes=$gelen-');
        }
        yanit = await istek.close().timeout(const Duration(seconds: 40));
        final yer = yanit.headers.value(HttpHeaders.locationHeader);
        if (!yanit.isRedirect || yer == null || y >= 5) break;
        await yanit.drain<void>();
        u = u.resolve(yer);
      }
      if (gelen > 0 && yanit.statusCode == 200) {
        gelen = 0; // sunucu kaldığı yerden vermedi: baştan
      } else if (yanit.statusCode != 200 && yanit.statusCode != 206) {
        throw HttpException(tx('APK alınamadı ({k})', {'k': yanit.statusCode}));
      }
      if (yanit.statusCode == 200 && yanit.contentLength > 0) {
        toplam = yanit.contentLength;
      } else if (yanit.statusCode == 206) {
        final m = RegExp(
          r'/(\d+)',
        ).firstMatch(yanit.headers.value(HttpHeaders.contentRangeHeader) ?? '');
        if (m != null) toplam = int.parse(m.group(1)!);
      }
      yazici = hedef.openWrite(
        mode: gelen > 0 ? FileMode.writeOnlyAppend : FileMode.writeOnly,
      );
      // 30 sn hiç veri gelmezse takıldı say: bağlantıyı bırak, kaldığı yerden.
      await for (final parca in yanit.timeout(sessizlik)) {
        yazici.add(parca);
        gelen += parca.length;
        final t = toplam;
        final oran = t != null && t > 0 ? gelen / t : null;
        // her parçada değil, binde bir adımda bildir (arayüz boğulmasın)
        if (oran == null || oran - sonOran >= .002 || oran >= 1) {
          sonOran = oran ?? sonOran;
          ilerleme?.call(oran);
        }
      }
      await yazici.close();
      yazici = null;
      final t = toplam;
      if (t != null && gelen < t) {
        throw HttpException(
          tx('bağlantı erken kapandı ({a} / {b})', {'a': gelen, 'b': t}),
        );
      }
      sonHata = null;
      break;
    } catch (e) {
      sonHata = e;
      try {
        await yazici?.close();
      } catch (_) {}
    } finally {
      h.close(force: true);
    }
  }
  if (sonHata != null) {
    throw HttpException(
      tx('indirme {n} denemede tamamlanamadı ({mb} MB alındı): {e}', {
        'n': deneme,
        'mb': (gelen / 1048576).toStringAsFixed(1),
        'e': sonHata,
      }),
    );
  }
}

ByteConversionSink _ozetci(Sink<Digest> hedef) =>
    sha256.startChunkedConversion(hedef);
