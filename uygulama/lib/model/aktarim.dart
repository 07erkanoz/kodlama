import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../dil/dil.dart';
import '../servis/cihaz_dosyasi.dart';
import '../servis/indirme_iptali.dart';
import '../servis/indirme_io.dart';
import '../servis/kanit.dart';
import '../servis/kopru_istemci.dart';
import '../servis/paylasim.dart';
import '../servis/ws_ac.dart';

enum AktarimHali { suruyor, durdu, hata, bitti }

/// Aktarımın içindeki bir dosya.
class AktarimDosyasi {
  AktarimDosyasi({
    required this.kaynak,
    required this.ad,
    this.alt = '',
    this.boyut,
    this.zaman,
    this.etiket,
    this.bitti = false,
  });

  /// Gönderirken cihazdaki yol ya da içerik adresi, alırken bilgisayardaki yol.
  final String kaynak, ad, alt;
  int? boyut;

  /// Değişme zamanı (milisaniye).
  int? zaman;

  /// İnen yarım parçanın hangi sürüme ait olduğu (ETag).
  String? etiket;
  bool bitti;
  int yapilan = 0;
  bool _suruyor = false;

  Map<String, dynamic> toJson() => {
    'kaynak': kaynak,
    'ad': ad,
    if (alt.isNotEmpty) 'alt': alt,
    'boyut': ?boyut,
    'zaman': ?zaman,
    'etiket': ?etiket,
    if (bitti) 'bitti': true,
    if (!bitti && yapilan > 0) 'yapilan': yapilan,
  };

  static AktarimDosyasi coz(Map d) =>
      AktarimDosyasi(
          kaynak: d['kaynak'] as String,
          ad: d['ad'] as String,
          alt: d['alt'] as String? ?? '',
          boyut: (d['boyut'] as num?)?.toInt(),
          zaman: (d['zaman'] as num?)?.toInt(),
          etiket: d['etiket'] as String?,
          bitti: d['bitti'] == true,
        )
        ..yapilan =
            ((d['bitti'] == true ? d['boyut'] : d['yapilan']) as num? ?? 0)
                .toInt();
}

/// Bir dosyanın ya da klasörün cihazla bilgisayar arasındaki yolculuğu.
class Aktarim {
  Aktarim({
    required this.id,
    required this.makine,
    required this.makineAdi,
    required this.gonder,
    required this.ad,
    required this.hedef,
    required this.dosyalar,
    this.klasor = false,
    this.hal = AktarimHali.suruyor,
    this.hata,
    this.sonuc,
    this.uyari,
    this.izin,
  });

  final String id, makineAdi, ad;
  String makine;

  /// true: cihazdan bilgisayara.
  final bool gonder;
  final bool klasor;

  /// Gönderirken bilgisayardaki klasör; alırken İndirilenler'in içindeki yer.
  String hedef;
  final List<AktarimDosyasi> dosyalar;
  AktarimHali hal;
  String? hata;

  /// Bitti ama eksik: okunamayan dosyalar gibi.
  String? uyari;

  /// Android'in kalıcı okuma izni verdiği adres (klasörde klasörün adresi).
  final String? izin;

  // Sıradaki dosya; şu an süren dosya sayısı; art arda boşa giden deneme.
  int _sira = 0, _suren = 0, _bosuna = 0;

  /// Bağlantı yok ya da takıldı; kendiliğinden yeniden denenecek.
  bool bekliyor = false;

  /// Biten dosyanın yeri (tek dosyaysa açılabilir).
  String? sonuc;

  int get yapilan => dosyalar.fold(0, (t, d) => t + d.yapilan);
  int? get boyut {
    var t = 0;
    for (final d in dosyalar) {
      if (d.boyut == null) return null;
      t += d.boyut!;
    }
    return t;
  }

  double? get oran {
    final b = boyut;
    if (b == null) return null;
    if (b == 0) {
      return dosyalar.isEmpty
          ? 1
          : dosyalar.where((d) => d.bitti).length / dosyalar.length;
    }
    return (yapilan / b).clamp(0, 1).toDouble();
  }

  // Hız: son birkaç saniyede geçen bayt.
  final _izler = <(DateTime, int)>[];
  @visibleForTesting
  void izle(DateTime an) {
    _izler.add((an, yapilan));
    while (_izler.length > 2 &&
        an.difference(_izler.first.$1).inMilliseconds > 6000) {
      _izler.removeAt(0);
    }
  }

  /// Bayt/sn; daha ölçülemediyse null.
  double? get hiz {
    if (hal != AktarimHali.suruyor || bekliyor || _izler.length < 2) {
      return null;
    }
    final sn = _izler.last.$1.difference(_izler.first.$1).inMilliseconds / 1000;
    final b = _izler.last.$2 - _izler.first.$2;
    return sn < .8 || b <= 0 ? null : b / sn;
  }

  Duration? get kalan {
    final h = hiz, b = boyut;
    if (h == null || b == null) return null;
    return Duration(seconds: math.max(1, ((b - yapilan) / h).ceil()));
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'makine': makine,
    'makineAdi': makineAdi,
    'gonder': gonder,
    'ad': ad,
    'hedef': hedef,
    if (klasor) 'klasor': true,
    'hal': hal.name,
    'hata': ?hata,
    'sonuc': ?sonuc,
    'uyari': ?uyari,
    'izin': ?izin,
    'dosyalar': [for (final d in dosyalar) d.toJson()],
  };

  static Aktarim coz(Map d) => Aktarim(
    id: d['id'] as String,
    makine: d['makine'] as String,
    makineAdi: d['makineAdi'] as String? ?? '',
    gonder: d['gonder'] == true,
    ad: d['ad'] as String,
    hedef: d['hedef'] as String? ?? '',
    klasor: d['klasor'] == true,
    hal: AktarimHali.values.byName(d['hal'] as String),
    hata: d['hata'] as String?,
    sonuc: d['sonuc'] as String?,
    uyari: d['uyari'] as String?,
    izin: d['izin'] as String?,
    dosyalar: [
      for (final x in d['dosyalar'] as List) AktarimDosyasi.coz(x as Map),
    ],
  );
}

/// Yeniden denemenin çözmeyeceği hata (yer yok, izin yok, dosya silinmiş).
class KaliciAktarimHatasi implements Exception {
  KaliciAktarimHatasi(this.mesaj);
  final String mesaj;
  @override
  String toString() => mesaj;
}

typedef KopruYolu = ({String host, int port, String token});

/// Cihazla bilgisayarlar arasındaki dosya aktarımları. Sohbetinkinden ayrı
/// bağlantıdan gider; hat kopsa, uygulama kapansa da kaldığı bayttan sürer.
class Aktarimlar extends ChangeNotifier {
  Aktarimlar({required this.yol, required this.iste, this._klasor});

  /// Makinenin köprüsüne dosya taşıyacak yol.
  final Future<KopruYolu> Function(String makine) yol;

  /// Makinenin köprüsünde küçük bir iş (sohbetin bağlantısından).
  final Future<Map<String, dynamic>> Function(
    String makine,
    String op,
    Map<String, dynamic> arg,
  )
  iste;

  static const _ayniAnda = 3;

  /// Gönderirken karşıdan alındığı bildirilmeden yola çıkabilecek en çok veri.
  static const _pencere = 4 << 20;
  static const _parca = 256 << 10;

  /// Testler kısaltır.
  @visibleForTesting
  Duration enUzunBekleme = const Duration(seconds: 30);

  /// Testler yalnız çizsin.
  @visibleForTesting
  bool yalnizListe = false;

  final liste = <Aktarim>[];

  /// Biten ya da kalıcı hatayla duran her aktarım.
  final _sonlanan = StreamController<Aktarim>.broadcast();
  Stream<Aktarim> get sonlanan => _sonlanan.stream;

  Iterable<Aktarim> get surenler =>
      liste.where((a) => a.hal == AktarimHali.suruyor);

  /// Hattı kesen işlevler: aktarım kimliği → süren dosyalarınki.
  final _kesiciler = <String, Set<void Function()>>{};

  /// Yeniden denemeyi bekleyen aktarımlar. Beklerken sıra işgal etmezler:
  /// kapalı bir bilgisayar ötekilere gönderilenleri durdurmaz.
  final _bekleme = <String, Timer>{};

  /// Bağlantı var mı diye yoklayan dosyalar ve makineleri.
  final _yoklayan = <AktarimDosyasi, String>{};
  int _calisan = 0;
  final _yollar = <String, (DateTime, Future<KopruYolu>)>{};

  /// Yarım parçalar ve kuyruk; verilmezse uygulamanın kendi klasörü.
  Directory? _klasor;
  bool _bitti = false, _uyanik = false;
  Timer? _yazici, _tikTak;
  Future<void>? _yukleme;

  Future<Directory> _yer() async {
    final d = _klasor ??= Directory(
      '${(await getApplicationSupportDirectory()).path}/aktarim',
    );
    await d.create(recursive: true);
    return d;
  }

  /// Önceki açılıştan kalanlar; yarım kalanlar kendiliğinden sürer.
  Future<void> yukle() => _yukleme ??= () async {
    try {
      final yer = (await _yer()).path;
      final f = File('$yer/kuyruk.json');
      // Bozulan kuyruğun yarımları kurtarılabilir: silinmez.
      var saglam = !await File('${f.path}.bozuk').exists();
      if (await f.exists()) {
        try {
          final l = jsonDecode(await f.readAsString()) as List;
          liste.insertAll(0, [for (final x in l) Aktarim.coz(x as Map)]);
        } catch (_) {
          saglam = false;
          await f.rename('${f.path}.bozuk');
        }
      }
      if (saglam && !_bitti) await _artiklariSil();
    } catch (_) {} // okunamayan kuyruk yeni aktarımları engellemesin
    if (_bitti) return;
    _bildir();
    _yurut();
  }();

  /// Listede olmayan aktarımların yarım parçaları.
  Future<void> _artiklariSil() async {
    final bilinen = {for (final a in liste) a.id};
    try {
      await for (final f in (await _yer()).list()) {
        final ad = f.path.split(Platform.pathSeparator).last;
        if (f is Directory && !bilinen.contains(ad)) {
          await f.delete(recursive: true);
        }
      }
    } catch (_) {}
  }

  void _bildir() {
    if (!_bitti) notifyListeners();
  }

  /// Kuyruk diske: birkaç değişiklik birlikte, büyük klasörlerde daha seyrek.
  void _kaydet() {
    if (_bitti) return;
    final buyuk = liste.fold(0, (t, a) => t + a.dosyalar.length) > 1000;
    _yazici ??= Timer(Duration(milliseconds: buyuk ? 3000 : 400), _yaz);
  }

  Future<void> _yazma = Future.value();

  /// Yazmalar sırayla: ikisi aynı geçici dosyaya birden yazmasın.
  void _yaz() {
    if (_bitti) return;
    _yazici?.cancel();
    _yazici = null;
    final metin = jsonEncode(liste);
    _yazma = _yazma.then((_) async {
      try {
        final f = File('${(await _yer()).path}/kuyruk.json');
        final g = File('${f.path}.yeni');
        await g.writeAsString(metin, flush: true);
        await g.rename(f.path);
      } catch (_) {}
    });
  }

  /// Uygulama arka plana geçti: bekleyen kayıt hemen yazılsın.
  void kaydet() {
    if (_yazici != null) _yaz();
  }

  static final _rasgele = math.Random.secure();
  static String _yeniKimlik() => [
    DateTime.now().millisecondsSinceEpoch.toRadixString(36),
    for (var i = 0; i < 3; i++)
      _rasgele.nextInt(1 << 30).toRadixString(36).padLeft(6, '0'),
  ].join('-');

  // --- başlatma

  /// Seçilenleri [makine]deki [klasor]e gönderir: her dosya ya da klasör ayrı
  /// satır.
  Future<void> gonder(
    String makine,
    String makineAdi,
    String klasor,
    Secilenler s,
  ) async {
    if (s.dosyalar.isEmpty && s.klasor == null) return;
    final eksik = _eksikYazisi(s.eksik, s.atlanan);
    await yukle();
    AktarimDosyasi dosya(CihazDosyasi d) => AktarimDosyasi(
      kaynak: d.kaynak,
      ad: d.ad,
      alt: d.alt,
      boyut: d.boyut,
      zaman: d.zaman,
    );
    Aktarim yeni(
      String ad,
      List<AktarimDosyasi> l,
      String hedef,
      bool k,
      String? izin,
    ) => Aktarim(
      id: _yeniKimlik(),
      makine: makine,
      makineAdi: makineAdi,
      gonder: true,
      ad: ad,
      hedef: hedef,
      dosyalar: l,
      klasor: k,
      uyari: eksik,
      izin: izin,
    );
    if (s.klasor case final ad?) {
      final izin = s.dosyalar.firstOrNull?.izin;
      final Map<String, dynamic> r;
      try {
        r = await iste(makine, 'dosyalar_klasor', {
          'yol': klasor,
          'ad': ad,
          'benzersiz': true,
          if (s.boslar.isNotEmpty) 'altlar': s.boslar,
        });
      } catch (_) {
        if (izin != null) _izniBirak(izin);
        rethrow;
      }
      final a = yeni(
        ad,
        [for (final d in s.dosyalar) dosya(d)],
        r['yol'] as String,
        true,
        izin,
      );
      a.sonuc = a.hedef;
      _ekle([a]);
    } else {
      _ekle([
        for (final d in s.dosyalar)
          yeni(d.ad, [dosya(d)], klasor, false, d.izin),
      ]);
    }
  }

  static String? _eksikYazisi(bool eksik, int atlanan) => eksik
      ? tx('Klasörde çok fazla dosya var; ilk 20.000 dosya alınıyor.')
      : atlanan > 0
      ? tx('{n} öge okunamadı, alınmadı', {'n': atlanan})
      : null;

  /// Paylaş menüsünden gelen ya da sayfaya bırakılan dosya ve klasörler.
  Future<void> paylasilaniGonder(
    String makine,
    String makineAdi,
    String klasor,
    Paylasim p,
  ) async {
    for (final d in p.dosyalar) {
      final s = await CihazDosyalari.yoldan(d.yol);
      if (s == null) continue;
      await gonder(
        makine,
        makineAdi,
        klasor,
        s.klasor != null
            ? s
            : Secilenler(
                dosyalar: [
                  CihazDosyasi(
                    kaynak: d.yol,
                    ad: d.asilAd,
                    boyut: s.dosyalar.first.boyut,
                    zaman: s.dosyalar.first.zaman,
                  ),
                ],
              ),
      );
    }
  }

  /// [makine]deki dosya ve klasörleri bu cihazın İndirilenler'ine alır.
  /// Dönen: çok büyük olduğu için bir kısmı alınamayan klasör var mı.
  Future<bool> al(
    String makine,
    String makineAdi,
    List<({String yol, String ad, bool klasor, int boyut})> ogeler,
  ) async {
    await yukle();
    var eksik = false;
    final yeniler = <Aktarim>[];
    for (final o in ogeler) {
      var dosyalar = [AktarimDosyasi(kaynak: o.yol, ad: o.ad, boyut: o.boyut)];
      String? uyari;
      if (o.klasor) {
        final r = await iste(makine, 'dosyalar_agac', {
          'yollar': [o.yol],
        });
        eksik = eksik || r['eksik'] == true;
        uyari = _eksikYazisi(
          r['eksik'] == true,
          (r['atlanan'] as num? ?? 0).toInt(),
        );
        final boslar = (r['klasorler'] as List? ?? const []).cast<String>();
        if (!await CihazDosyalari.bosKlasorler(boslar)) {
          uyari ??= tx('{n} boş klasör alınmadı', {'n': boslar.length});
        }
        dosyalar = [
          for (final d in (r['dosyalar'] as List).cast<Map>())
            () {
              final g = (d['goreli'] as String).split('/');
              return AktarimDosyasi(
                kaynak: d['yol'] as String,
                ad: g.last,
                alt: g.sublist(0, g.length - 1).join('/'),
                boyut: (d['boyut'] as num).toInt(),
              );
            }(),
        ];
      }
      yeniler.add(
        Aktarim(
          id: _yeniKimlik(),
          makine: makine,
          makineAdi: makineAdi,
          gonder: false,
          ad: o.ad,
          hedef: '',
          dosyalar: dosyalar,
          klasor: o.klasor,
          uyari: uyari,
        ),
      );
    }
    _ekle(yeniler);
    return eksik;
  }

  void _ekle(List<Aktarim> l) {
    liste.addAll(l);
    // Bitenler birikmesin.
    final bitenler = liste.where((a) => a.hal == AktarimHali.bitti).toList();
    for (final a in bitenler.take(math.max(0, bitenler.length - 30))) {
      liste.remove(a);
    }
    _yaz();
    _bildir();
    _yurut();
  }

  // --- kullanıcının düğmeleri

  void _kes(Aktarim a) {
    for (final k in [...?_kesiciler[a.id]]) {
      k();
    }
    _bekleme.remove(a.id)?.cancel();
  }

  void durdur(Aktarim a) {
    if (a.hal != AktarimHali.suruyor) return;
    a
      ..hal = AktarimHali.durdu
      ..bekliyor = false;
    _kes(a);
    _yaz();
    _bildir();
    _yurut();
  }

  void surdur(Aktarim a) {
    if (a.hal != AktarimHali.durdu && a.hal != AktarimHali.hata) return;
    if (a.makine.endsWith(_eskiEk)) return; // köprüsü değişti, yolu geçersiz
    a
      ..hal = AktarimHali.suruyor
      ..hata = null
      .._bosuna = 0
      .._izler.clear();
    _kaydet();
    _bildir();
    _yurut();
  }

  /// Vazgeçer ya da biteni listeden kaldırır. Yarım parçalar iki tarafta da
  /// silinir; bitmiş dosyalar kalır.
  Future<void> kaldir(Aktarim a) async {
    final yarim = a.hal != AktarimHali.bitti;
    a.hal = AktarimHali.durdu;
    liste.remove(a);
    _kes(a);
    _yaz();
    _bildir();
    _yurut();
    if (!yarim) return;
    if (a.izin case final z?) _izniBirak(z);
    for (var i = 0; i < 200 && a._suren > 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    try {
      await Directory('${(await _yer()).path}/${a.id}').delete(recursive: true);
    } catch (_) {}
    if (!a.gonder) return;
    for (final (i, d) in a.dosyalar.indexed) {
      unawaited(CihazDosyalari.geciciyiSil(d.kaynak));
      if (d.bitti || d.yapilan == 0) continue;
      try {
        await iste(a.makine, 'dosyalar_yukleme_sil', {'id': '${a.id}-$i'});
      } catch (_) {} // bağlı değil: köprü birkaç gün sonra kendisi temizler
    }
  }

  void bitenleriTemizle() {
    liste.removeWhere((a) => a.hal == AktarimHali.bitti);
    _kaydet();
    _bildir();
  }

  /// Android'in kalıcı izni: aynı dosyayı ya da klasörü bekleyen başka aktarım
  /// kalmayınca.
  void _izniBirak(String z) {
    if (liste.any((x) => x.izin == z && x.hal != AktarimHali.bitti)) return;
    unawaited(CihazDosyalari.birak(z));
  }

  /// Bağlantı geri geldi ya da uygulama öne geldi: beklemeden yeniden dene.
  void durtukle() {
    if (_bekleme.isEmpty) return;
    _yollar.clear();
    _beklemeyiBitir(surenler);
    _yurut();
  }

  void _beklemeyiBitir(Iterable<Aktarim> l) {
    for (final a in l) {
      _bekleme.remove(a.id)?.cancel();
    }
  }

  // --- yürütme

  void _yurut() {
    if (_bitti || yalnizListe) return;
    for (final a in [...surenler]) {
      final l = a.dosyalar;
      while (!_bekleme.containsKey(a.id) && _calisan < _ayniAnda) {
        while (a._sira < l.length &&
            (l[a._sira].bitti || l[a._sira]._suruyor)) {
          a._sira++;
        }
        if (a._sira >= l.length) break;
        // Ulaşılamayan makineyi tek dosya yoklar; ötekilere yer kalır.
        if (a.bekliyor &&
            (_yoklayan.length >= 2 || _yoklayan.values.contains(a.makine))) {
          break;
        }
        final i = a._sira++;
        l[i]._suruyor = true;
        a._suren++;
        _calisan++;
        if (a.bekliyor) _yoklayan[l[i]] = a.makine;
        unawaited(_dosya(a, i, l[i]));
      }
      if (a._suren == 0 && l.skip(a._sira).every((d) => d.bitti)) _tamam(a);
    }
    _nabiz();
  }

  void _nabiz() {
    final akan = surenler.any((a) => !a.bekliyor);
    if (akan != _uyanik) {
      _uyanik = akan;
      unawaited(CihazDosyalari.uyanik(akan));
    }
    if (akan && !_bitti) {
      _tikTak ??= Timer.periodic(const Duration(milliseconds: 300), (_) {
        final an = DateTime.now();
        for (final a in surenler) {
          a.izle(an);
        }
        _bildir();
      });
    } else {
      _tikTak?.cancel();
      _tikTak = null;
    }
  }

  void _tamam(Aktarim a) {
    a
      ..hal = AktarimHali.bitti
      ..bekliyor = false;
    if (a.izin case final z?) _izniBirak(z);
    unawaited(() async {
      try {
        await Directory('${(await _yer()).path}/${a.id}')
            .delete(recursive: true);
      } catch (_) {}
    }());
    _kaydet();
    if (!_sonlanan.isClosed) _sonlanan.add(a);
    _bildir();
  }

  /// Makinedeki dosyanın (her klasörden) adresi, ayrı bağlantıdan.
  Future<Uri> adres(String makine, String yolu) async {
    final y = await _yolu(makine);
    return Uri(
      scheme: 'http',
      host: y.host,
      port: y.port,
      path: '/al',
      queryParameters: {
        'yol': yolu,
        't': Kanit.dosyaImzasi(y.token, 'al', yolu) ?? y.token,
      },
    );
  }

  Future<KopruYolu> _yolu(String makine) {
    final v = _yollar[makine];
    if (v != null && DateTime.now().difference(v.$1).inSeconds < 60) {
      return v.$2;
    }
    final f = yol(makine).timeout(const Duration(seconds: 45));
    _yollar[makine] = (DateTime.now(), f);
    return f;
  }

  /// Köprüsü değişmiş, sürdürülemeyen aktarımın makinesine eklenir.
  static const _eskiEk = ':eski';

  /// [makine] adıyla artık başka bir köprüye gidiliyor (Termux'takinden
  /// Atölye'nin içindekine geçildi): yarım kalan aktarımlar eskisinindi.
  Future<void> kopruDegisti(String makine) async {
    _yollar.remove(makine);
    await yukle();
    final l = [
      for (final a in liste)
        if (a.makine == makine && a.hal != AktarimHali.bitti) a,
    ];
    if (l.isEmpty) return;
    for (final a in l) {
      a
        ..makine = '$makine$_eskiEk'
        ..hal = AktarimHali.hata
        ..bekliyor = false
        ..hata = tx(
          'Bu cihazın köprüsü değişti; bunu kaldırıp yeniden gönder ya da indir.',
        );
      _kes(a);
    }
    _beklemeyiBitir(l);
    _yaz();
    _bildir();
  }

  Future<void> _dosya(Aktarim a, int i, AktarimDosyasi d) async {
    final once = d.yapilan;
    try {
      a.gonder ? await _yolla(a, i, d) : await _indir(a, i, d);
      d
        ..bitti = true
        ..boyut ??= d.yapilan
        ..yapilan = d.boyut!;
      a
        ..bekliyor = false
        .._bosuna = 0;
    } on KaliciAktarimHatasi catch (e) {
      _basarisiz(a, d, e.mesaj);
    } on IndirmeIptal {
      // Duraklatıldı ya da vazgeçildi.
    } catch (_) {
      if (a.hal == AktarimHali.suruyor && !_bitti) {
        _sonraDene(a, ilerledi: d.yapilan > once);
      }
    } finally {
      d._suruyor = false;
      a._suren--;
      _calisan--;
      _yoklayan.remove(d);
      if (!d.bitti) a._sira = math.min(a._sira, i);
      _kaydet();
      _bildir();
      _yurut();
    }
  }

  /// Kopan hat hemen, süren sorun gittikçe seyrek denenir; hiç vazgeçilmez:
  /// bilgisayar uyanınca kaldığı yerden sürer.
  void _sonraDene(Aktarim a, {required bool ilerledi}) {
    _yollar.remove(a.makine);
    a.bekliyor = true;
    if (_bekleme.containsKey(a.id)) return; // öteki dosyası da aynı an koptu
    a._bosuna = ilerledi ? 1 : a._bosuna + 1;
    final sn = Duration(seconds: math.min(1 << math.min(a._bosuna, 5), 30));
    _bekleme[a.id] = Timer(sn < enUzunBekleme ? sn : enUzunBekleme, () {
      _bekleme.remove(a.id);
      _yurut();
    });
  }

  void _basarisiz(Aktarim a, AktarimDosyasi d, String mesaj) {
    if (a.hal != AktarimHali.suruyor) return;
    a
      ..hal = AktarimHali.hata
      ..bekliyor = false
      ..hata = a.dosyalar.length > 1 ? '${d.ad}: $mesaj' : mesaj;
    _kes(a);
    if (!_sonlanan.isClosed) _sonlanan.add(a);
  }

  void _akiyor(Aktarim a) {
    if (!a.bekliyor) return;
    a
      ..bekliyor = false
      .._izler.clear();
    _yurut();
  }

  /// Makineye gerçekten veri gitti ya da geldi: ötekiler de beklemesin.
  void _veriAkti(Aktarim a) {
    if (_bekleme.isEmpty && _yoklayan.isEmpty) return;
    _yoklayan.removeWhere((_, m) => m == a.makine);
    _beklemeyiBitir(surenler.where((x) => x.makine == a.makine));
    _yurut();
  }

  Future<void> _indir(Aktarim a, int i, AktarimDosyasi d) async {
    final klasor = Directory('${(await _yer()).path}/${a.id}');
    await klasor.create(recursive: true);
    final yarim = File('${klasor.path}/$i');
    final iptal = IndirmeIptali();
    final kesici = iptal.iptalEt;
    (_kesiciler[a.id] ??= {}).add(kesici);
    try {
      if (a.hal != AktarimHali.suruyor) throw IndirmeIptal();
      if (d.etiket == null ||
          !await yarim.exists() ||
          await yarim.length() != d.boyut) {
        await surdurerekIndir(
          () => adres(a.makine, d.kaynak),
          yarim,
          etiket: d.etiket,
          beklenen: d.boyut,
          deneme: 1,
          iptal: iptal,
          basladi: (etiket, toplam) async {
            _akiyor(a);
            if (toplam != null) d.boyut = toplam;
            if (etiket != d.etiket) {
              d.etiket = etiket;
              _kaydet();
            }
          },
          ilerleme: (o) {
            if (o != null && d.boyut != null) {
              final n = (o * d.boyut!).round();
              if (n > d.yapilan) _veriAkti(a);
              d.yapilan = n;
            }
          },
        );
      }
      if (iptal.iptal) throw IndirmeIptal();
      final y = await CihazDosyalari.indirilenlere(yarim, d.ad, d.alt);
      if (!a.klasor) a.sonuc = y;
    } on KaliciIndirmeHatasi catch (e) {
      throw KaliciAktarimHatasi('$e');
    } on FileSystemException catch (e) {
      throw KaliciAktarimHatasi(_diskHatasi(e));
    } on Exception catch (e) {
      // Kanaldan gelen hata (İndirilenler'e konamadı): yeniden denemek çözmez.
      if ('$e'.startsWith('PlatformException')) {
        throw KaliciAktarimHatasi(
          tx('İndirilenler klasörüne konamadı: {e}', {'e': e}),
        );
      }
      rethrow;
    } finally {
      _kesiciler[a.id]?.remove(kesici);
    }
  }

  static String _diskHatasi(FileSystemException e) =>
      e.osError?.errorCode == 28 || e.osError?.errorCode == 122
      ? tx('Bu cihazda yer kalmadı.')
      : tx('Dosya okunamadı ya da yazılamadı: {e}', {
          'e': e.osError?.message ?? e.message,
        });

  static bool _degisti(AktarimDosyasi d, ({int? boyut, int? zaman}) s) =>
      s.boyut != null && s.boyut != d.boyut ||
      s.zaman != null && s.zaman != d.zaman;

  Future<void> _yolla(Aktarim a, int i, AktarimDosyasi d) async {
    var kesildi = false;
    void Function()? vazgec;
    // Duraklatınca, yanıt vermeyen bir şey beklenirken de hemen bırakılır.
    Future<T> yada<T>(Future<T> f) {
      final c = Completer<T>();
      void iptal() {
        if (!c.isCompleted) c.completeError(IndirmeIptal());
      }

      f.then(
        (v) {
          if (!c.isCompleted) c.complete(v);
        },
        onError: (Object e, StackTrace s) {
          if (!c.isCompleted) c.completeError(e, s);
        },
      );
      kesildi ? iptal() : vazgec = iptal;
      return c.future;
    }

    void birak() {
      kesildi = true;
      vazgec?.call();
    }

    (_kesiciler[a.id] ??= {}).add(birak);
    final KopruYolu y;
    try {
      y = await yada(_yolu(a.makine));
      // Yarıda kalmışken değiştiyse baştan gider: iki sürüm karışmasın.
      final s = await yada(CihazDosyalari.bilgi(d.kaynak));
      if (s != null && _degisti(d, s)) {
        d
          ..boyut = s.boyut
          ..zaman = s.zaman
          ..yapilan = 0;
      } else if (s?.zaman == null) {
        // Zaman artık öğrenilemiyor: eskisine güvenilmez, bilgisayar yarımı
        // eşleştirmez ve dosya baştan gider.
        d.zaman = null;
      }
    } finally {
      _kesiciler[a.id]?.remove(birak);
    }
    if (a.hal != AktarimHali.suruyor) throw IndirmeIptal();
    final kanal = wsAc(Uri(scheme: 'ws', host: y.host, port: y.port));
    DosyaOkuyucu? okuyucu;
    var kapali = false;
    Object? sorun;
    Completer<void>? uyari;
    void durt() {
      final u = uyari;
      uyari = null;
      if (u != null && !u.isCompleted) u.complete();
    }

    void kes() {
      birak();
      kapali = true;
      durt();
      unawaited(kanal.sink.close().catchError((_) => null));
    }

    var alinan = -1;
    String? biten, ozet, kanit;
    final sayi = Kanit.yeniSayi();
    (_kesiciler[a.id] ??= {}).add(kes);
    final abone = kanal.stream.listen(
      (ham) {
        final m = jsonDecode(ham as String) as Map;
        if (m['hata'] != null) {
          final kalici =
              (m['hata_ayrinti'] as Map?)?['kalici'] == true ||
              (m['hata_ayrinti'] as Map?)?['degisti'] == true;
          sorun = m['kod'] == 'izin_yok'
              ? KaliciAktarimHatasi(
                  tx(
                    'Bu cihazın izni kaldırılmış; bilgisayara yeniden bağlan.',
                  ),
                )
              : kalici
              ? KaliciAktarimHatasi('${m['hata']}')
              : KopruHatasi('${m['hata']}');
        }
        final s = m['sonuc'] as Map? ?? m;
        if (m['no'] == 0 && sorun == null) {
          kanit = Kanit.yanitla(y.token, sayi, s);
          if (kanit == null) {
            sorun = KopruHatasi(tx('Bağlanılan yer Atölye köprüsü değil.'));
          }
          return durt();
        }
        if (s['alinan'] != null) {
          final n = (s['alinan'] as num).toInt();
          final akti = alinan >= 0 && n > alinan;
          alinan = d.yapilan = n;
          _akiyor(a);
          if (akti) _veriAkti(a);
        }
        if (s['surum'] != null) {
          // Eski köprü gönderilen dosyayı tanımaz.
          sorun = KaliciAktarimHatasi(
            tx('Bilgisayardaki köprü eski; güncelleyince gönderilir.'),
          );
        }
        ozet ??= s['ozet'] as String?;
        if (s['bitti'] == true) biten = s['yol'] as String;
        durt();
      },
      onDone: () {
        kapali = true;
        durt();
      },
      onError: (Object e) {
        sorun ??= e;
        kapali = true;
        durt();
      },
    );
    Future<void> bekle(bool Function() olsun, Duration sure) async {
      while (!olsun()) {
        if (sorun != null) throw sorun!;
        if (kesildi) throw IndirmeIptal();
        if (kapali) throw KopruHatasi(tx('bağlantı koptu'));
        await (uyari ??= Completer<void>()).future.timeout(
          sure,
          onTimeout: () =>
              throw TimeoutException(tx('bağlantı yanıt vermiyor')),
        );
      }
    }

    Future<DosyaOkuyucu> ac(int konum) async {
      try {
        Future<void> Function()? acmaktanVazgec;
        final acilan = CihazDosyalari.ac(
          d.kaynak,
          konum,
          iptal: (f) => acmaktanVazgec = f,
        );
        try {
          return await yada(acilan).timeout(const Duration(seconds: 60));
        } catch (_) {
          unawaited(acmaktanVazgec?.call());
          // Geç açılırsa açık kalmasın.
          unawaited(acilan.then((o) => o.kapat(), onError: (_) {}));
          rethrow;
        }
      } on IndirmeIptal {
        rethrow;
      } on TimeoutException {
        rethrow; // bulut uygulaması yanıt vermiyor: yeniden denenir
      } catch (_) {
        throw KaliciAktarimHatasi(
          tx('Dosya bu cihazda artık okunamıyor; yeniden seç.'),
        );
      }
    }

    /// Dosyanın ilk [boy] baytı bilgisayardaki yarımla aynı mı.
    Future<bool> ayni(DosyaOkuyucu o, int boy) async {
      Digest? iz;
      final h = sha1.startChunkedConversion(
        ChunkedConversionSink.withCallback((l) => iz = l.single),
      );
      for (var kalan = boy; kalan > 0;) {
        final b = await yada(o.oku(math.min(kalan, _parca)))
            .timeout(const Duration(seconds: 90));
        if (b.isEmpty) return false;
        h.add(b);
        kalan -= b.length;
      }
      h.close();
      return '$iz' == ozet;
    }

    try {
      await kanal.ready.timeout(const Duration(seconds: 25));
      // Kanıt vermeyen eski köprüde anahtarın kendisi gider (Kanit).
      if (Kanit.kanitli(y.token)) {
        kanal.sink.add(jsonEncode({'no': 0, ...Kanit.selam(y.token, sayi)}));
        await bekle(() => kanit != null, const Duration(seconds: 40));
      }
      kanal.sink.add(
        jsonEncode({
          'no': 1,
          'op': 'hello',
          if (kanit != null) 'kanit': kanit else 'token': y.token,
          'abone': false,
          'dil': Dil.kod,
          'yukleme': {
            'id': '${a.id}-$i',
            'klasor': a.hedef,
            'alt': d.alt,
            'ad': d.ad,
            'boyut': d.boyut,
            'zaman': d.zaman == null ? null : d.zaman! / 1000,
          },
        }),
      );
      await bekle(
        () => alinan >= 0 || biten != null,
        // Zaman bilinmiyorsa bilgisayar yarımı baştan sona okur.
        Duration(seconds: d.zaman == null ? 180 : 40),
      );
      if (biten == null) {
        // Değişme zamanı bilinmiyorsa (bazı bulut uygulamaları), dosyanın
        // başı gerçekten aynı mı diye bakılır; değilse baştan gider.
        final bak = d.zaman == null && alinan > 0;
        okuyucu = await ac(bak ? 0 : alinan);
        if (bak && !await ayni(okuyucu, alinan)) {
          kanal.sink.add(jsonEncode({'bastan': true}));
          await bekle(() => alinan == 0, const Duration(seconds: 40));
          unawaited(okuyucu.kapat());
          okuyucu = await ac(0);
        }
        var giden = alinan;
        while (true) {
          await bekle(
            () => giden - alinan < _pencere,
            const Duration(seconds: 90),
          );
          final b = await yada(okuyucu.oku(_parca))
              .timeout(const Duration(seconds: 90));
          if (b.isEmpty) break;
          if (sorun != null) throw sorun!;
          if (kapali) throw KopruHatasi(tx('bağlantı koptu'));
          kanal.sink.add(b);
          giden += b.length;
        }
        if (sorun != null) throw sorun!;
        if (kapali) throw KopruHatasi(tx('bağlantı koptu'));
        final s = await yada(CihazDosyalari.bilgi(d.kaynak));
        if (s != null &&
            _degisti(d, (
              boyut: s.boyut,
              zaman: d.zaman == null ? null : s.zaman,
            ))) {
          throw KaliciAktarimHatasi(
            tx('Dosya gönderilirken değişti; yeniden gönder.'),
          );
        }
        kanal.sink.add(jsonEncode({'son': true, 'boyut': giden}));
        await bekle(() => biten != null, const Duration(minutes: 3));
      }
      if (!a.klasor) a.sonuc = biten;
      unawaited(CihazDosyalari.geciciyiSil(d.kaynak));
    } finally {
      _kesiciler[a.id]?.remove(kes);
      if (okuyucu != null) unawaited(okuyucu.kapat());
      await abone.cancel();
      unawaited(kanal.sink.close().catchError((_) => null));
    }
  }

  @override
  void dispose() {
    kaydet();
    _bitti = true;
    _tikTak?.cancel();
    if (_uyanik) unawaited(CihazDosyalari.uyanik(false));
    for (final a in surenler.toList()) {
      _kes(a);
    }
    for (final t in _bekleme.values) {
      t.cancel();
    }
    _bekleme.clear();
    _sonlanan.close();
    super.dispose();
  }
}
