import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../dil/dil.dart';

/// Bu cihazdan gönderilecek bir dosya. [kaynak] ya bir yol ya da Android'in
/// içerik adresidir (content://); ikisi de kopyalanmadan, yerinden okunur.
class CihazDosyasi {
  const CihazDosyasi({
    required this.kaynak,
    required this.ad,
    this.boyut,
    this.zaman,
    this.alt = '',
    this.izin,
  });

  final String kaynak, ad;

  /// Bilinmiyorsa null (bulut uygulamalarının verdiği bazı dosyalar).
  final int? boyut;

  /// Değişme zamanı (milisaniye); bilgisayarda da korunur.
  final int? zaman;

  /// Klasörle seçildiyse onun içindeki yeri: 'alt/klasor'.
  final String alt;

  /// Android: kalıcı okuma izninin alındığı adres.
  final String? izin;
}

/// Birlikte seçilenler: [klasor] doluysa klasör olarak gider.
class Secilenler {
  const Secilenler({
    this.klasor,
    required this.dosyalar,
    this.boslar = const [],
    this.atlanan = 0,
    this.eksik = false,
  });
  final String? klasor;
  final List<CihazDosyasi> dosyalar;

  /// Klasörün içindeki boş klasörler.
  final List<String> boslar;

  /// Okunamayan dosya ve klasör sayısı.
  final int atlanan;

  /// Çok büyük klasör: bir kısmı alınmadı.
  final bool eksik;
}

enum SecimTuru { medya, dosya, klasor }

/// Cihazdaki dosyaları seçme, okuma ve inenleri yerleştirme (Android:
/// Dosyalar.kt). file_picker Android'de seçilen dosyanın tamamını önbelleğe
/// kopyalar; büyük videoda dakikalarca hiçbir şey görünmez ve iki katı yer
/// kaplar. Burada izin kalıcı alınır, dosya gönderilirken okunur.
abstract final class CihazDosyalari {
  static const _kanal = MethodChannel('atolye/dosyalar');

  static CihazDosyasi _coz(Map d, String? izin) => CihazDosyasi(
    kaynak: '${d['adres']}',
    ad: '${d['ad']}',
    boyut: (d['boyut'] as num?)?.toInt(),
    zaman: (d['zaman'] as num?)?.toInt(),
    alt: '${d['alt'] ?? ''}',
    izin: izin ?? '${d['adres']}',
  );

  /// Vazgeçilirse null.
  static Future<Secilenler?> sec(SecimTuru tur) async {
    if (Platform.isAndroid) {
      final r = await _kanal.invokeMapMethod<String, Object?>('sec', {
        'tur': tur.name,
      });
      if (r == null) return null;
      return Secilenler(
        klasor: r['klasor'] as String?,
        boslar: (r['boslar'] as List? ?? const []).cast<String>(),
        atlanan: (r['atlanan'] as num? ?? 0).toInt(),
        eksik: r['eksik'] == true,
        dosyalar: [
          for (final d in (r['dosyalar'] as List? ?? const []).cast<Map>())
            _coz(d, r['izin'] as String?),
        ],
      );
    }
    if (tur == SecimTuru.klasor) {
      final y = await FilePicker.pickDirectory();
      return y == null ? null : await yoldan(y.toFilePath());
    }
    final l = await FilePicker.pickFiles(
      type: tur == SecimTuru.medya ? FileType.media : FileType.any,
    );
    if (l.isEmpty) return null;
    return Secilenler(
      dosyalar: [
        for (final f in l)
          if (f.path case final y? when y.isNotEmpty) await _tek(y, ''),
      ],
    );
  }

  static String _ad(String yol) => yol
      .split(RegExp(r'[/\\]'))
      .lastWhere((x) => x.isNotEmpty, orElse: () => yol);

  static Future<CihazDosyasi> _tek(String yol, String alt) async {
    final s = await File(yol).stat();
    return CihazDosyasi(
      kaynak: yol,
      ad: _ad(yol),
      boyut: s.size,
      zaman: s.modified.millisecondsSinceEpoch,
      alt: alt,
    );
  }

  /// Bilgisayarda bırakılan ya da seçilen yol: dosya ya da klasör.
  static Future<Secilenler?> yoldan(String yol) async {
    if (!await FileSystemEntity.isDirectory(yol)) {
      if (!await File(yol).exists()) return null;
      return Secilenler(dosyalar: [await _tek(yol, '')]);
    }
    final kok = Directory(yol).absolute.path;
    final l = <CihazDosyasi>[], boslar = <String>[];
    var atlanan = 0, eksik = false;
    final kuyruk = [''];
    for (var i = 0; i < kuyruk.length && !eksik; i++) {
      final alt = kuyruk[i];
      var bos = true;
      try {
        await for (final f in Directory(
          alt.isEmpty ? kok : '$kok/$alt',
        ).list(followLinks: false)) {
          bos = false;
          if (f is Directory) {
            kuyruk.add(alt.isEmpty ? _ad(f.path) : '$alt/${_ad(f.path)}');
          } else if (f is File) {
            if (l.length >= _enCok) {
              eksik = true;
              break;
            }
            l.add(await _tek(f.path, alt));
          }
        }
      } on FileSystemException {
        atlanan++;
        continue;
      }
      if (bos && alt.isNotEmpty) boslar.add(alt);
    }
    return Secilenler(
      klasor: _ad(kok),
      dosyalar: l,
      boslar: boslar,
      atlanan: atlanan,
      eksik: eksik,
    );
  }

  static const _enCok = 20000;

  /// Dosyanın şimdiki boyutu ve değişme zamanı; bilinmiyorsa null.
  static Future<({int? boyut, int? zaman})?> bilgi(String kaynak) async {
    if (denemeZamansiz) return null;
    try {
      if (kaynak.startsWith('content://')) {
        final d = await _kanal
            .invokeMapMethod<String, Object?>('bilgi', {'adres': kaynak})
            .timeout(const Duration(seconds: 20));
        return d == null
            ? null
            : (
                boyut: (d['boyut'] as num?)?.toInt(),
                zaman: (d['zaman'] as num?)?.toInt(),
              );
      }
      final s = await File(kaynak).stat();
      if (s.type == FileSystemEntityType.notFound) return null;
      return (boyut: s.size, zaman: s.modified.millisecondsSinceEpoch);
    } catch (_) {
      return null;
    }
  }

  static int _no = 0;

  /// [kaynak]ı [konum]dan okumaya açar. [iptal]e, açılmasını beklemekten
  /// vazgeçince çağrılacak işlev verilir.
  static Future<DosyaOkuyucu> ac(
    String kaynak,
    int konum, {
    void Function(Future<void> Function())? iptal,
  }) async {
    if (!kaynak.startsWith('content://')) {
      final f = await File(kaynak).open();
      await f.setPosition(konum);
      return DosyaOkuyucu._(f, null);
    }
    final o = DosyaOkuyucu._(null, ++_no);
    // Bulut uygulaması yanıt vermeyebilir: açma da kapatılabilir.
    iptal?.call(o.kapat);
    await _kanal.invokeMethod('ac', {
      'no': o._no,
      'adres': kaynak,
      'konum': konum,
    });
    return o;
  }

  /// Gönderme bitti ya da vazgeçildi: Android'in kalıcı okuma izni bırakılır.
  static Future<void> birak(String izin) async {
    if (!izin.startsWith('content://')) return;
    try {
      await _kanal.invokeMethod('birak', {'adres': izin});
    } catch (_) {}
  }

  /// Paylaşımdan gelen geçici kopya.
  static Future<void> geciciyiSil(String kaynak) async {
    try {
      if (Platform.isAndroid && kaynak.contains('/cache/paylasim/')) {
        await File(kaynak).delete();
      }
    } catch (_) {}
  }

  /// İnen dosyayı İndirilenler'e koyar ([alt]: içindeki klasör). Dönen:
  /// açılabilecek adresi.
  static Future<String> indirilenlere(File f, String ad, String alt) async {
    if (Platform.isAndroid) {
      return (await const MethodChannel('atolye/paylas').invokeMethod<String>(
        'indirilenlere',
        {'yol': f.path, 'ad': ad, 'alt': alt},
      ))!;
    }
    final kok = await indirilenler();
    final klasor = Directory(alt.isEmpty ? kok : '$kok/$alt');
    await klasor.create(recursive: true);
    final n = ad.lastIndexOf('.');
    final kokAd = n > 0 ? ad.substring(0, n) : ad;
    final uz = n > 0 ? ad.substring(n) : '';
    // Ad önce boş bir dosyayla tutulur: aynı anda inen iki dosya birbirini,
    // hiçbiri de var olan bir dosyayı ezmez.
    var hedef = File('${klasor.path}/$ad');
    for (var i = 1; ; i++) {
      try {
        await hedef.create(exclusive: true);
        break;
      } on FileSystemException {
        if (await FileSystemEntity.type(hedef.path, followLinks: false) ==
            FileSystemEntityType.notFound) {
          rethrow; // dolu değil: yazılamıyor
        }
      }
      hedef = File('${klasor.path}/$kokAd ($i)$uz');
    }
    Directory? gecici;
    try {
      try {
        await f.rename(hedef.path);
      } on FileSystemException {
        // Başka disk: kopyası tamamlanınca adı konur.
        gecici = await klasor.createTemp('.atolye-');
        final kopya = await f.copy('${gecici.path}/yarim');
        await kopya.rename(hedef.path);
        await gecici.delete();
        await f.delete();
      }
    } catch (_) {
      for (final x in [?gecici, if (await hedef.length() == 0) hedef]) {
        try {
          await x.delete(recursive: true);
        } catch (_) {}
      }
      rethrow;
    }
    return hedef.path;
  }

  /// İnen klasörün içindeki boş klasörler (Android'in İndirilenler'inde boş
  /// klasör açılamaz).
  /// Dönen: açıldılar mı.
  static Future<bool> bosKlasorler(List<String> l) async {
    if (l.isEmpty) return true;
    if (Platform.isAndroid) return false;
    final kok = await indirilenler();
    for (final x in l) {
      if (x.split('/').contains('..')) continue;
      await Directory('$kok/$x').create(recursive: true);
    }
    return true;
  }

  /// Testler: değişme zamanını söylemeyen bir bulut uygulaması gibi.
  @visibleForTesting
  static bool denemeZamansiz = false;

  /// Testler gerçek İndirilenler klasörüne yazmasın.
  @visibleForTesting
  static String? denemeIndirilenler;

  static Future<String> indirilenler() async {
    if (denemeIndirilenler case final d?) return d;
    if (Platform.isLinux) {
      try {
        final r = await Process.run('xdg-user-dir', ['DOWNLOAD']);
        final y = '${r.stdout}'.trim();
        if (y.isNotEmpty && y != Platform.environment['HOME']) return y;
      } catch (_) {}
    }
    final ev =
        Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    if (ev == null) throw Exception(tx('İndirilenler klasörü bulunamadı'));
    return '$ev/Downloads';
  }

  /// İnmiş dosyayı ([indirilenlere]nin döndürdüğü adres) açar.
  static Future<bool> goster(String adres, String ad) async =>
      await _kanal.invokeMethod<bool>('goster', {'adres': adres, 'ad': ad}) ??
      false;

  /// Aktarım sürerken telefon işlemciyi ve Wi-Fi'ı uyutmasın.
  static Future<void> uyanik(bool acik) async {
    if (!Platform.isAndroid) return;
    try {
      await _kanal.invokeMethod('uyanik', {'acik': acik});
    } on MissingPluginException {
      // test
    } on PlatformException {
      // izin yok: ekran açıkken yine aktarır
    }
  }
}

class DosyaOkuyucu {
  DosyaOkuyucu._(this._f, this._no);
  final RandomAccessFile? _f;
  final int? _no;

  /// Bitince boş döner.
  Future<Uint8List> oku(int boy) async =>
      await _f?.read(boy) ??
      await CihazDosyalari._kanal.invokeMethod<Uint8List>('oku', {
        'no': _no,
        'boy': boy,
      }) ??
      Uint8List(0);

  Future<void> kapat() async {
    try {
      await _f?.close();
      if (_no != null) {
        await CihazDosyalari._kanal.invokeMethod('kapat', {'no': _no});
      }
    } catch (_) {}
  }
}
