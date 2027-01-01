import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../dil/dil.dart';
import 'indirme_durumu.dart';
import 'indirme_iptali.dart';

export 'indirme_durumu.dart';

/// Yeniden denemenin işe yaramayacağı yanıt (dosya yok, yetki yok).
class KaliciIndirmeHatasi implements Exception {
  KaliciIndirmeHatasi(this.mesaj);
  final String mesaj;
  @override
  String toString() => mesaj;
}

/// Köprüden inen dosyalar: önbellekte `derleme/<iz>/<ad>` (yükleyiciye ve öteki
/// uygulamalara buradan verilir), yanında yarım kalanı ve künyesi. Uygulama
/// kapansa da yarım kalan indirme kaldığı yerden sürer; inmiş ve değişmemiş
/// dosya yeniden inmez.
class Indirmeler {
  static final _hepsi = <String, Indirme>{};
  static Future<void>? _temizlik;

  @visibleForTesting
  static void unut() {
    _hepsi.clear();
    _temizlik = null;
  }

  static Indirme al(String anahtar, String ad, {int? boyut, String? zip}) =>
      _hepsi.putIfAbsent(anahtar, () {
        final i = Indirme(
          anahtar,
          ad,
          // Zip'in içindekinin boyutu kesindir: boş dosya da olabilir.
          zip != null || (boyut ?? 0) > 0 ? boyut : null,
          zip: zip,
        );
        unawaited(_diskeBak(i).catchError((_) {}));
        return i;
      });

  static Future<Directory> _kok() async =>
      Directory('${(await getTemporaryDirectory()).path}/derleme');

  static Future<_Yer> _yer(Indirme i) async {
    final iz = sha1.convert(utf8.encode(i.anahtar)).toString().substring(0, 16);
    return _Yer(Directory('${(await _kok()).path}/$iz'), guvenliAd(i.ad));
  }

  /// Uygulama yeniden açıldı: inmiş mi, yarım mı?
  static Future<void> _diskeBak(Indirme i) async {
    final y = await _yer(i);
    final k = await y.kunyeOku();
    if (i.suren != null) return;
    if (await y.tam(i, k)) return i.bildir(IndirmeHali.indi, 1);
    final yarim = await y.yarimBoyu();
    if (i.suren != null || yarim == 0 || k.etiket == null) return;
    final toplam = i.zip == null ? i.boyut ?? k.toplam : k.toplam;
    i.bildir(
      IndirmeHali.yarim,
      toplam == null || toplam <= 0 ? null : math.min(1, yarim / toplam),
    );
  }

  /// İnmiş dosyanın yolu; inmediyse indirir (yarımsa kaldığı yerden). Aynı
  /// dosya için ikinci çağrı süren indirmeye katılır. [adres] her denemede
  /// yeniden sorulur: bağlantı koptuysa köprünün adresi değişmiş olabilir.
  static Future<String> indir(Indirme i, DosyaAdresi adres, {int deneme = 8}) {
    if (i.suren case final s?) return s;
    final iptal = i.iptal = IndirmeIptali();
    final is_ = _indir(i, adres, iptal, deneme);
    i.suren = is_;
    void bitti() {
      i.suren = null;
      i.iptal = null;
    }

    return is_.then(
      (yol) {
        bitti();
        i.bildir(IndirmeHali.indi, 1);
        return yol;
      },
      onError: (Object e, StackTrace s) async {
        bitti();
        i.bildir(IndirmeHali.yok, null);
        await _diskeBak(i).catchError((_) {});
        Error.throwWithStackTrace(e, s);
      },
    );
  }

  static Future<String> _indir(
    Indirme i,
    DosyaAdresi adres,
    IndirmeIptali iptal,
    int deneme,
  ) async {
    final y = await _yer(i);
    var k = await y.kunyeOku();
    final tam = await y.tam(i, k);
    if (tam && i.boyut != null) return _kullanildi(y);
    await (_temizlik ??= _temizle());
    await y.klasor.create(recursive: true);
    if (!tam) i.bildir(IndirmeHali.suruyor, i.oran);
    try {
      await surdurerekIndir(
        i.zip == null ? adres : () async => _zipAdresi(await adres()),
        y.yarim,
        deneme: tam ? 1 : deneme,
        beklenen: i.zip == null ? i.boyut : null,
        etiket: k.etiket,
        inmis: tam,
        iptal: iptal,
        basladi: (etiket, toplam) async {
          // Künye artık yeni dosyayı anlatıyor: değişmiş eski kopya onunla
          // karıştırılmasın.
          if (tam && await y.dosya.exists()) await y.dosya.delete();
          k = _Kunye(etiket, toplam);
          await y.kunyeYaz(k, i.ad);
        },
        ilerleme: (o) => i.bildir(IndirmeHali.suruyor, o),
      );
    } on _Degismemis {
      return _kullanildi(y);
    } on KaliciIndirmeHatasi {
      rethrow;
    } catch (e) {
      // Bağlantı yok ama dosya daha önce inmiş: eldeki verilir.
      if (tam && !iptal.iptal && await y.dosya.exists()) return y.dosya.path;
      rethrow;
    }
    if (i.zip case final ic?) {
      await _ziptenCikar(y, ic, i.boyut);
      // Açılırken durduruldu: dosya durur (yeniden inmez) ama kurulum açılmaz.
      if (iptal.iptal) throw IndirmeIptal();
    } else {
      await y.yarim.rename(y.dosya.path);
    }
    return y.dosya.path;
  }

  /// Köprüye "zip'i kendim açarım" der; demezse dosyayı kendi indirip çıkarır.
  static Uri _zipAdresi(Uri u) =>
      u.replace(queryParameters: {...u.queryParameters, 'zip': '1'});

  /// Ayrı iş parçacığında: büyük APK açılırken ekran donmasın.
  static Future<void> _ziptenCikar(_Yer y, String ic, int? boyut) async {
    final zip = y.yarim.path, cikan = '${y.klasor.path}/.cikan';
    try {
      await Isolate.run(() => _zipDosyasi(zip, ic, cikan));
      if (boyut != null && await File(cikan).length() != boyut) {
        throw const FormatException('zip');
      }
      await File(cikan).rename(y.dosya.path);
    } catch (e) {
      try {
        await File(cikan).delete();
      } catch (_) {}
      throw Exception(tx('inen zip açılamadı: {e}', {'e': e}));
    } finally {
      // Bozuksa da silinir: sonraki deneme baştan indirsin.
      try {
        await y.yarim.delete();
      } catch (_) {}
    }
  }

  static Future<String> _kullanildi(_Yer y) async {
    try {
      await y.kunye.setLastModified(DateTime.now());
    } catch (_) {}
    return y.dosya.path;
  }

  // --- temizleme (Ayarlar › Uygulama)

  /// Windows'ta yollar "/" ile kurulur ama klasör listesi "\" ile döner:
  /// karşılaştırmadan önce eşitlenir (Linux'ta "\" adın parçası olabilir).
  static String _ayni(String yol) =>
      Platform.isWindows ? yol.replaceAll('\\', '/') : yol;

  static Future<Indirme?> _sahibi(String klasor) async {
    for (final i in [..._hepsi.values]) {
      if (_ayni((await _yer(i)).klasor.path) == _ayni(klasor)) return i;
    }
    return null;
  }

  /// Yer kaplayan bütün inenler, en büyüğü başta.
  static Future<List<InenDosya>> liste() async {
    final out = <InenDosya>[];
    final kok = await _kok();
    if (await kok.exists()) {
      await for (final f in kok.list()) {
        try {
          if (f is File) {
            out.add(await _tek(f));
          } else if (f is Directory) {
            var ad = '';
            var boy = 0, yarim = false;
            var zaman = DateTime(2000);
            await for (final x in f.list()) {
              if (x is! File) continue;
              final s = await x.stat();
              boy += s.size;
              if (s.modified.isAfter(zaman)) zaman = s.modified;
              final n = x.uri.pathSegments.last;
              if (n == '.yarim') yarim = true;
              if (!n.startsWith('.')) ad = n;
            }
            final sahip = await _sahibi(f.path);
            if (ad.isEmpty) {
              try {
                final k = File('${f.path}/.kunye');
                ad =
                    '${(jsonDecode(await k.readAsString()) as Map)['ad'] ?? ''}';
              } catch (_) {}
            }
            out.add(
              InenDosya(
                yol: f.path,
                ad: ad.isEmpty ? sahip?.ad ?? '' : ad,
                boyut: boy,
                zaman: zaman,
                yarim: yarim,
                suruyor: sahip?.suren != null,
              ),
            );
          }
        } catch (_) {} // o sırada silinmiş
      }
    }
    // Kurulum paketleri ve paylaşılmak için üretilen dosyalar. Masaüstünde
    // geçici klasör bütün uygulamaların: yalnız kendi klasörümüze bakılır.
    if (Platform.isAndroid) {
      final gecici = (await getTemporaryDirectory()).path;
      // paylasim: başka uygulamadan Atölye'ye paylaşılanların kopyası; yenisi
      // hâlâ gönderilmeyi bekliyor olabilir.
      for (final ad in const ['termux', 'tailscale', 'atolye', 'paylasim']) {
        final d = Directory('$gecici/$ad');
        if (!await d.exists()) continue;
        await for (final f in d.list(recursive: true)) {
          if (f is! File) continue;
          try {
            final t = await _tek(f);
            final yas = DateTime.now().difference(t.zaman);
            if (ad != 'paylasim' || yas.inHours >= 1) out.add(t);
          } catch (_) {}
        }
      }
    }
    return out..sort((a, b) => b.boyut.compareTo(a.boyut));
  }

  static Future<InenDosya> _tek(File f) async {
    final s = await f.stat();
    return InenDosya(
      yol: f.path,
      ad: f.uri.pathSegments.last,
      boyut: s.size,
      zaman: s.modified,
      // Az önce yazılan hâlâ iniyor olabilir.
      suruyor: DateTime.now().difference(s.modified).inSeconds < 30,
    );
  }

  /// Siler ve boşalan baytı döner. O sırada inen dosyaya dokunulmaz. Silinen
  /// dosyanın kartı yeniden indirmeye hazır olur.
  static Future<int> sil(Iterable<InenDosya> dosyalar) async {
    var bosalan = 0;
    for (final d in dosyalar) {
      if (d.suruyor) continue;
      final sahip = await _sahibi(d.yol);
      if (sahip?.suren != null) continue;
      try {
        final klasor = await FileSystemEntity.isDirectory(d.yol);
        await (klasor ? Directory(d.yol) : File(d.yol)).delete(
          recursive: klasor,
        );
        bosalan += d.boyut;
        if (sahip?.suren == null) sahip?.bildir(IndirmeHali.yok, null);
      } catch (_) {}
    }
    return bosalan;
  }

  /// Uygulamanın yeni sürümü indi: öncekilerin paketleri artık gerekmez.
  static Future<void> eskileriniSil(String ad, {required String kalsin}) async {
    try {
      await sil([
        for (final d in await liste())
          if (d.ad == ad && !_ayni(kalsin).startsWith('${_ayni(d.yol)}/')) d,
      ]);
    } catch (_) {}
  }

  /// İki haftadır açılmayanlar silinir; toplam 1,5 GB'ı geçerse en eskiler.
  static Future<void> _temizle() async {
    try {
      final kok = await _kok();
      if (!await kok.exists()) return;
      final simdi = DateTime.now();
      final kalan = <(Directory, DateTime, int)>[];
      await for (final f in kok.list()) {
        try {
          if (f is File) {
            // önceki sürümlerin düz dosyaları
            if (simdi.difference(await f.lastModified()).inHours > 24) {
              await f.delete();
            }
          } else if (f is Directory) {
            var son = DateTime(2000);
            var boy = 0;
            await for (final x in f.list()) {
              if (x is! File) continue;
              final s = await x.stat();
              if (s.modified.isAfter(son)) son = s.modified;
              boy += s.size;
            }
            if (simdi.difference(son).inDays >= 14) {
              await f.delete(recursive: true);
            } else {
              kalan.add((f, son, boy));
            }
          }
        } catch (_) {}
      }
      kalan.sort((a, b) => b.$2.compareTo(a.$2));
      var toplam = 0;
      for (final (d, son, boy) in kalan) {
        toplam += boy;
        // Son bir saatte dokunulan sürüyor olabilir.
        if (toplam > 1536 * 1048576 && simdi.difference(son).inHours >= 1) {
          await d.delete(recursive: true);
        }
      }
    } catch (_) {}
  }
}

class _Yer {
  _Yer(this.klasor, String ad)
    : dosya = File('${klasor.path}/$ad'),
      yarim = File('${klasor.path}/.yarim'),
      kunye = File('${klasor.path}/.kunye');
  final Directory klasor;
  final File dosya, yarim, kunye;

  Future<int> yarimBoyu() async =>
      await yarim.exists() ? await yarim.length() : 0;

  /// Yalnız tamamlanınca yerine konur; boyutu tutuyorsa sağlamdır.
  Future<bool> tam(Indirme i, _Kunye k) async {
    if (!await dosya.exists()) return false;
    final boy = await dosya.length();
    return i.boyut != null ? boy == i.boyut : boy == k.toplam;
  }

  Future<_Kunye> kunyeOku() async {
    try {
      final d = jsonDecode(await kunye.readAsString()) as Map;
      return _Kunye(d['etiket'] as String?, (d['toplam'] as num?)?.toInt());
    } catch (_) {
      return const _Kunye(null, null);
    }
  }

  Future<void> kunyeYaz(_Kunye k, String ad) => kunye.writeAsString(
    jsonEncode({'etiket': k.etiket, 'toplam': k.toplam, 'ad': ad}),
    flush: true,
  );
}

class _Kunye {
  const _Kunye(this.etiket, this.toplam);
  final String? etiket;
  final int? toplam;
}

class _Degismemis implements Exception {}

void _zipDosyasi(String zip, String ic, String cikan) {
  final giris = InputFileStream(zip);
  try {
    final f = ZipDecoder().decodeStream(giris).find(ic);
    if (f == null) throw const FormatException('zip');
    final cikis = OutputFileStream(cikan);
    try {
      f.writeContent(cikis);
    } finally {
      cikis.closeSync();
    }
  } finally {
    giris.closeSync();
  }
}

/// Dosya adı olarak kullanılabilir; harfleri korunur (açan uygulama gösterir).
String guvenliAd(String ad) {
  var t = ad.replaceAll(RegExp(r'[\x00-\x1f/\\:*?"<>|]'), '_').trim();
  t = t.replaceAll(RegExp(r'^\.+'), '_');
  if (t.length > 90) {
    final n = t.lastIndexOf('.');
    final uz = n > 0 && t.length - n <= 12 ? t.substring(n) : '';
    t = t.substring(0, 90 - uz.length) + uz;
  }
  return t.isEmpty ? 'dosya' : t;
}

/// [adres]i [hedef]e indirir. [hedef]te yarım kalmış bölüm varsa ve sunucudaki
/// dosya aynıysa ([etiket]) oradan sürer; takılan ya da kopan bağlantı yeniden
/// kurulur. İlerleme olmadan art arda [deneme] kez başarısız olursa vazgeçer.
/// Yönlendirmeler (GitHub → depolama) elle izlenir: Range başlığı son adrese
/// de gitsin.
Future<void> surdurerekIndir(
  DosyaAdresi adres,
  File hedef, {
  void Function(double? oran)? ilerleme,
  Future<void> Function(String? etiket, int? toplam)? basladi,
  String? etiket,
  int? beklenen,
  bool inmis = false,
  bool etiketsizSur = false,
  IndirmeIptali? iptal,
  int deneme = 8,
  Duration sessizlik = const Duration(seconds: 30),
  Duration bekleme = const Duration(seconds: 2),
}) async {
  var gelen = await hedef.exists() ? await hedef.length() : 0;
  if (inmis || (gelen > 0 && etiket == null && !etiketsizSur)) gelen = 0;
  int? toplam = beklenen;
  var sonOran = -1.0;
  var bosuna = 0;
  void dur() {
    if (iptal?.iptal ?? false) throw IndirmeIptal();
  }

  while (true) {
    dur();
    final basta = gelen;
    final h = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 15);
    iptal?.kapat = () => h.close(force: true);
    IOSink? yazici;
    try {
      var u = await adres();
      late HttpClientResponse yanit;
      for (var y = 0; ; y++) {
        final istek = await h.getUrl(u);
        istek.followRedirects = false;
        istek.headers.set(HttpHeaders.userAgentHeader, 'Atolye');
        if (gelen > 0) {
          istek.headers.set(HttpHeaders.rangeHeader, 'bytes=$gelen-');
          if (etiket != null) {
            istek.headers.set(HttpHeaders.ifRangeHeader, etiket);
          }
        } else if (inmis && etiket != null) {
          istek.headers.set(HttpHeaders.ifNoneMatchHeader, etiket);
        }
        yanit = await istek.close().timeout(const Duration(seconds: 40));
        final yer = yanit.headers.value(HttpHeaders.locationHeader);
        if (!yanit.isRedirect || yer == null || y >= 5) break;
        await yanit.drain<void>();
        u = u.resolve(yer);
      }
      final kod = yanit.statusCode;
      if (kod == 304) throw _Degismemis();
      if (kod == 404 || kod == 410) {
        throw KaliciIndirmeHatasi(tx('dosya artık orada yok'));
      }
      if (kod == 403 && u.path == '/al') {
        throw KaliciIndirmeHatasi(
          tx('Bu cihazın izni kaldırılmış; bilgisayara yeniden bağlan.'),
        );
      }
      if (kod == 416) {
        // Yarım dosya sunucudakiyle uyuşmuyor: baştan.
        gelen = 0;
        etiket = null;
        throw HttpException(tx('dosya alınamadı ({kod})', {'kod': kod}));
      }
      if (kod == 200) {
        gelen = 0; // ilk istek ya da sunucudaki dosya değişmiş: baştan
        if (yanit.contentLength >= 0) toplam = yanit.contentLength;
      } else if (kod == 206) {
        final m = RegExp(
          r'bytes (\d+)-\d+/(\d+)',
        ).firstMatch(yanit.headers.value(HttpHeaders.contentRangeHeader) ?? '');
        if (m == null || int.parse(m.group(1)!) != gelen) {
          gelen = 0;
          etiket = null;
          throw HttpException(tx('dosya alınamadı ({kod})', {'kod': kod}));
        }
        toplam = int.parse(m.group(2)!);
      } else {
        throw HttpException(tx('dosya alınamadı ({kod})', {'kod': kod}));
      }
      inmis = false;
      etiket = yanit.headers.value(HttpHeaders.etagHeader) ?? etiket;
      yazici = hedef.openWrite(
        mode: gelen > 0 ? FileMode.writeOnlyAppend : FileMode.writeOnly,
      );
      // Künye yarım dosyadan sonra değil önce: ikisi hep aynı dosyayı anlatsın.
      if (gelen == 0) await yazici.flush();
      await basladi?.call(etiket, toplam);
      if (toplam != null && toplam > 0) ilerleme?.call(gelen / toplam);
      await for (final parca in yanit.timeout(sessizlik)) {
        dur();
        yazici.add(parca);
        gelen += parca.length;
        final t = toplam;
        final oran = t != null && t > 0 ? gelen / t : null;
        // her parçada değil, binde iki adımda bildir (arayüz boğulmasın)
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
      return;
    } catch (e) {
      try {
        await yazici?.close();
      } catch (_) {}
      // Diskte yer yok ya da yazılamıyor: yeniden bağlanmak çözmez.
      if (e is _Degismemis ||
          e is KaliciIndirmeHatasi ||
          e is FileSystemException) {
        rethrow;
      }
      dur();
      // Diske gerçekten yazılan: bağlantı koparken tamponda kalan sayılmaz.
      if (gelen > 0) gelen = await hedef.exists() ? await hedef.length() : 0;
      bosuna = gelen > basta ? 1 : bosuna + 1;
      if (bosuna >= deneme) {
        throw HttpException(
          tx('indirme tamamlanamadı ({mb} MB alındı): {e}', {
            'mb': (gelen / 1048576).toStringAsFixed(1),
            'e': e,
          }),
        );
      }
      sonOran = -1;
    } finally {
      iptal?.kapat = null;
      h.close(force: true);
    }
    for (var b = bekleme * math.min(bosuna, 5); b > Duration.zero;) {
      dur();
      final adim = b < const Duration(milliseconds: 300)
          ? b
          : const Duration(milliseconds: 300);
      await Future<void>.delayed(adim);
      b -= adim;
    }
  }
}

/// Köprüdeki resim: bir kez iner, sonra diskten açılır. Sohbeti kaydırınca ya
/// da resme dokununca yeniden inmez; köprüdeki dosya değiştiyse yenisi iner.
ImageProvider kopruResmi(String anahtar, DosyaAdresi adres) =>
    _KopruResmi(anahtar, adres);

@immutable
class _KopruResmi extends ImageProvider<_KopruResmi> {
  const _KopruResmi(this.anahtar, this.adres);
  final String anahtar;
  final DosyaAdresi adres;

  @override
  Future<_KopruResmi> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _KopruResmi key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _yukle(key, decode),
    scale: 1,
    debugLabel: anahtar,
  );

  Future<ui.Codec> _yukle(_KopruResmi key, ImageDecoderCallback decode) async {
    try {
      final ad = anahtar.split(RegExp(r'[/\\|]')).last;
      final yol = await Indirmeler.indir(
        Indirmeler.al(anahtar, ad),
        adres,
        deneme: 3,
      );
      return await decode(await ui.ImmutableBuffer.fromFilePath(yol));
    } catch (_) {
      // Hata önbellekte kalmasın: yeniden görününce yeniden denensin.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is _KopruResmi && other.anahtar == anahtar;

  @override
  int get hashCode => anahtar.hashCode;
}
