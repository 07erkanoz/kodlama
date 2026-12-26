import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Açılan sohbetlerin son bölümü bu cihazda da durur: sohbet bağlantı
/// beklenmeden açılır, köprüden yalnız yenileri gelir. Android'in önbellek
/// klasöründe olduğundan buluta yedeklenmez, yer daralırsa sistem siler.
class SohbetOnbellegi {
  SohbetOnbellegi({this.klasor, this.kopru = 'yerel'});

  /// Hangi köprünün sohbetleri: kopyalanmış bir kurulumda aynı kimlikli iki
  /// sohbet birbirine karışmasın diye her köprünün klasörü ayrıdır.
  final String kopru;

  /// Testte verilir; yoksa uygulamanın önbellek klasörü.
  final Directory? klasor;

  static const _enCok = 40;
  static const _enBuyuk = 1500000; // bayt
  static const _enCokOlay = 600;
  Future<Directory?>? _yer;

  Future<Directory?> _dizin() => _yer ??= () async {
    try {
      final d =
          klasor ??
          Directory(
            '${(await getApplicationCacheDirectory()).path}/sohbetler/'
            '${kopru.replaceAll(RegExp(r'[^\w-]'), '_')}',
          );
      return await d.create(recursive: true);
    } catch (_) {
      return null;
    }
  }();

  static final _kimlik = RegExp(r'^[\w-]{1,64}$');

  Future<File?> _dosya(String id) async {
    if (!_kimlik.hasMatch(id)) return null;
    final d = await _dizin();
    return d == null ? null : File('${d.path}/$id.json');
  }

  /// Aynı sohbete yazmalar sırayla: biri ötekinin eklediğini silmesin.
  final _isler = <String, Future<void>>{};

  Future<void> _sirayla(String id, Future<void> Function() is_) {
    final f = (_isler[id] ?? Future<void>.value()).then((_) => is_());
    final son = f.catchError((Object _) {});
    _isler[id] = son;
    return son.whenComplete(() {
      if (identical(_isler[id], son)) _isler.remove(id);
    });
  }

  /// Büyük bölüm çözülürken ekran takılmasın; küçüğü için ayrı iş parçacığı
  /// açmak çözmekten uzun sürer.
  static Future<T> _arkada<T>(int boy, T Function() is_) =>
      boy > 150000 ? Isolate.run(is_) : Future.sync(is_);

  Future<Map<String, dynamic>?> oku(String id) async {
    try {
      final f = await _dosya(id);
      if (f == null || !await f.exists()) return null;
      return await _cozArkada(await f.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  // Statik: arka plana giden iş bu nesneyi (ve açık yazmaları) taşımasın.
  static Future<Map<String, dynamic>?> _cozArkada(Uint8List ham) =>
      _arkada(ham.length, () => _coz(ham));

  /// Yeni dosya içeriği (null: saklanmasın); saklanan bölüm [sonra]da
  /// bitmiyorsa ya da bozuksa hiçbiri.
  static Future<(Uint8List?,)?> _ekleArkada(
    Uint8List ham,
    int sonra,
    Map<String, dynamic> yanit,
  ) => _arkada(ham.length, () {
    final eski = _coz(ham);
    if (eski == null || eski['son'] != sonra) return null;
    return (_kodla(birlestir(eski, yanit)),);
  });

  static Map<String, dynamic>? _coz(Uint8List ham) {
    final m = jsonDecode(utf8.decode(ham)) as Map<String, dynamic>;
    return m['son'] is int && m['olaylar'] is List ? m : null;
  }

  /// Köprünün "gecmis" yanıtı (son bölüm). Yarım kalan yazma eskisini bozmaz.
  Future<void> yaz(String id, Map<String, dynamic> yanit) =>
      _sirayla(id, () async {
        final f = await _dosya(id);
        if (f == null) return;
        await _koy(f, _kodla(yanit));
      });

  /// Saklanan bölümün ardından gelenler. Çok uzadıysa en yeni turlar kalır,
  /// öncekiler yukarı kaydırınca köprüden gelir.
  Future<void> ekle(String id, int sonra, Map<String, dynamic> yanit) async {
    if ((yanit['olaylar'] as List).isEmpty) return;
    return _sirayla(id, () async {
      final f = await _dosya(id);
      if (f == null || !await f.exists()) return;
      final yeni = await _ekleArkada(await f.readAsBytes(), sonra, yanit);
      if (yeni != null) await _koy(f, yeni.$1);
    });
  }

  Future<void> _koy(File f, Uint8List? veri) async {
    if (veri == null) {
      if (await f.exists()) await f.delete();
      return;
    }
    final gecici = File('${f.path}.${_sayac++}');
    await gecici.writeAsBytes(veri);
    await gecici.rename(f.path);
    await _buda();
  }

  /// "turlar": [olayın sırası, kayıttaki yeri]; bölüm ancak bunlardan bölünür.
  static Map<String, dynamic> birlestir(
    Map<String, dynamic> eski,
    Map<String, dynamic> yeni,
  ) {
    final onceki = eski['olaylar'] as List;
    return {
      ...yeni,
      'olaylar': [...onceki, ...yeni['olaylar'] as List],
      'bas': eski['bas'],
      'eski': eski['eski'],
      'turlar': [
        ...(eski['turlar'] as List?) ?? const [],
        for (final t in (yeni['turlar'] as List?) ?? const [])
          [((t as List)[0] as int) + onceki.length, t[1]],
      ],
    };
  }

  /// Sınıra sığan hâli; en yeni tur bile sığmıyorsa null (saklanmaz).
  static Uint8List? _kodla(Map<String, dynamic> m) {
    final olaylar = m['olaylar'] as List;
    if (olaylar.length <= _enCokOlay) {
      final v = utf8.encode(jsonEncode(m));
      if (v.length <= _enBuyuk) return v;
    }
    // Yarıya iner: her yeni olayda baştan bölünmesin.
    final parca = [for (final o in olaylar) jsonEncode(o)];
    final boy = [for (final p in parca) utf8.encode(p).length + 1];
    final turlar = [
      for (final t in (m['turlar'] as List?) ?? const [])
        ((t as List)[0] as int, t[1] as int),
    ];
    var toplam = 0, i = olaylar.length;
    (int, int)? kesme;
    for (final t in turlar.reversed) {
      while (i > t.$1) {
        toplam += boy[--i];
      }
      final sigar = olaylar.length - i <= _enCokOlay && toplam < _enBuyuk * .9;
      if (!sigar) break;
      kesme = t;
      if (olaylar.length - i > _enCokOlay ~/ 2 || toplam > _enBuyuk ~/ 2) break;
    }
    if (kesme == null) return null;
    final (sira, yer) = kesme;
    return utf8.encode(
      jsonEncode({
        ...m,
        'olaylar': olaylar.sublist(sira),
        'bas': yer,
        'eski': yer > 0,
        'turlar': [
          for (final (n, y) in turlar)
            if (n >= sira) [n - sira, y],
        ],
      }),
    );
  }

  static int _sayac = 0;

  Future<void> sil(String id) async {
    try {
      await (await _dosya(id))?.delete();
    } catch (_) {}
  }

  /// Köprü makine listesinden silindi.
  Future<void> bosalt() async {
    try {
      await (await _dizin())?.delete(recursive: true);
    } catch (_) {}
    _yer = null;
  }

  Future<void> _buda() async {
    final d = await _dizin();
    if (d == null) return;
    final hepsi = <(DateTime, File)>[
      await for (final f in d.list())
        if (f is File) ((await f.stat()).modified, f),
    ];
    if (hepsi.length <= _enCok) return;
    hepsi.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, f) in hepsi.take(hepsi.length - _enCok)) {
      await f.delete();
    }
  }
}
