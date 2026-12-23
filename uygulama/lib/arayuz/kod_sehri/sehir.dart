import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../dil/dil.dart';
import '../../model/yol.dart';

/// Kod şehri: proje bir ada, klasörler mahalle, dosyalar bina (yüksekliği
/// satır sayısıyla). Ajanın olayları ([SehirOyunu.olay]) robotun hareketine
/// ve şehirdeki efektlere çevrilir; [SehirOyunu.ilerle] her karede çağrılır.

class V3 {
  const V3(this.x, this.y, this.z);
  final double x, y, z;
  V3 operator +(V3 o) => V3(x + o.x, y + o.y, z + o.z);
  V3 operator -(V3 o) => V3(x - o.x, y - o.y, z - o.z);
  V3 operator *(double k) => V3(x * k, y * k, z * k);
  double get uzunluk => math.sqrt(x * x + y * y + z * z);
  V3 lerp(V3 o, double t) =>
      V3(x + (o.x - x) * t, y + (o.y - y) * t, z + (o.z - z) * t);
  double get yatay => math.sqrt(x * x + z * z);
}

const mahalleRenkleri = [
  Color(0xFF62D0FF),
  Color(0xFFA78BFA),
  Color(0xFF34D399),
  Color(0xFFF472B6),
  Color(0xFFFBBF24),
  Color(0xFF60A5FA),
  Color(0xFFFB923C),
  Color(0xFF2DD4BF),
  Color(0xFFE879F9),
  Color(0xFF94A3B8),
];

class Bina {
  Bina(this.yol, this.mahalle, this.x, this.z, this.h, this.renk)
    : hedefH = h,
      katlar = List.generate(
        30,
        (i) => math.Random(yol.hashCode + i).nextDouble() > .35,
      );
  final String yol, mahalle;
  final double x, z;
  double h, hedefH;
  final Color renk;
  final List<bool> katlar;
  double parlak = 0;
  bool gorunur = true;

  /// Kısa süreli renkli vurgu (test geçti: yeşil, hata: kırmızı, arama: mor).
  Color? vurgu;
  double vurguO = 0;

  /// Okunurken tarama çizgisinin üstündeki katlar yanar (0..1, üstten).
  double okunan = 0;
  String get ad => yol.yolAdi;
}

double binaBoyu(int satir) =>
    (0.9 + math.log(math.max(satir, 20) / 30) / math.ln2 * 1.25).clamp(
      0.7,
      12.0,
    );

class Sehir {
  Sehir._(this.binalar, this.yaricap, this.kule, this.mahalleler);
  final List<Bina> binalar;
  final Map<String, (Color, double, double, double)>
  mahalleler; // ad → renk, x, z, yarım boy
  double yaricap;
  final V3 kule;
  late final Map<String, Bina> yoldan = {for (final b in binalar) b.yol: b};

  static String mahalleAdi(String yol) {
    final p = yol.split('/');
    if (p.length >= 3) return '${p[0]}/${p[1]}';
    if (p.length == 2) return p[0];
    return '·';
  }

  /// Dosyalardan (göreli yol, satır) şehri kurar: büyük mahalleler ortada,
  /// ötekiler bir sarmal üstünde.
  factory Sehir.kur(List<(String, int)> dosyalar) {
    final gruplar = <String, List<(String, int)>>{};
    for (final d in dosyalar) {
      (gruplar[mahalleAdi(d.$1)] ??= []).add(d);
    }
    final sirali = gruplar.entries.toList()
      ..sort(
        (a, b) => b.value
            .fold<int>(0, (s, d) => s + d.$2)
            .compareTo(a.value.fold<int>(0, (s, d) => s + d.$2)),
      );
    const aralik = 1.9;
    // Raf yerleşimi: mahalleler (büyükten küçüğe) kare bir alana satır satır
    // dizilir, alan ortalanır; şehir sıkı ve yuvarlağa yakın olur.
    final boyutlar = [for (final g in sirali) math.sqrt(g.value.length).ceil()];
    final alan = boyutlar.fold<double>(
      0,
      (t, n) => t + math.pow(n * aralik + 1.2, 2),
    );
    final genislik = math.max(
      math.sqrt(alan) * 1.08,
      (boyutlar.firstOrNull ?? 1) * aralik + 1.2,
    );
    final konum = <(double, double)>[];
    var x = 0.0, z = 0.0, satirBoy = 0.0;
    for (final n in boyutlar) {
      final w = n * aralik + 1.2;
      if (x > 0 && x + w > genislik) {
        x = 0;
        z += satirBoy;
        satirBoy = 0;
      }
      konum.add((x + w / 2, z + w / 2));
      x += w;
      satirBoy = math.max(satirBoy, w);
    }
    final toplamZ = z + satirBoy;
    final binalar = <Bina>[];
    final mahalleler = <String, (Color, double, double, double)>{};
    var r = 4.0;
    for (final (i, g) in sirali.indexed) {
      final renk = mahalleRenkleri[i % mahalleRenkleri.length];
      final mx = konum[i].$1 - genislik / 2, mz = konum[i].$2 - toplamZ / 2;
      final dosyalarim = g.value..sort((a, b) => a.$1.compareTo(b.$1));
      final satir = boyutlar[i];
      mahalleler[g.key] = (renk, mx, mz, satir * aralik / 2 + .4);
      for (final (j, d) in dosyalarim.indexed) {
        final bx = mx + (j % satir - (satir - 1) / 2) * aralik;
        final bz = mz + (j ~/ satir - (satir - 1) / 2) * aralik;
        binalar.add(Bina(d.$1, g.key, bx, bz, binaBoyu(d.$2), renk));
        r = math.max(r, math.sqrt(bx * bx + bz * bz) + .9);
      }
    }
    r += 2.4;
    return Sehir._(binalar, r, V3(0, 0, -(r - 1.6)), mahalleler);
  }

  /// Şehirde olmayan bir dosya (ajan yeni yazdı): mahallesinin yanına yeni bina.
  Bina binaEkle(String yol) {
    final m = mahalleAdi(yol);
    final mh = mahalleler[m];
    final renk = mh?.$1 ?? mahalleRenkleri[mahalleler.length % 10];
    final komsu = binalar.where((b) => b.mahalle == m).length;
    final cx = mh?.$2 ?? yaricap * .5, cz = mh?.$3 ?? 0;
    final a = komsu * 2.39996; // altın açı: üst üste binmesin
    final d = (mh?.$4 ?? 1) + 1.1 + (komsu % 3) * .4;
    final b = Bina(
      yol,
      m,
      cx + math.cos(a) * d,
      cz + math.sin(a) * d,
      .02,
      renk,
    )..hedefH = binaBoyu(40);
    binalar.add(b);
    yoldan[yol] = b;
    yaricap = math.max(yaricap, math.sqrt(b.x * b.x + b.z * b.z) + 2);
    return b;
  }
}

class Parcacik {
  Parcacik(this.p, this.v, this.renk, {this.yercekimi = -.004});
  V3 p, v;
  final Color renk;
  final double yercekimi;
  double o = 1;
}

class Dalga {
  Dalga(this.merkez, this.renk, {this.buyume = .3});
  final V3 merkez;
  final Color renk;
  final double buyume;
  double r = 1, o = 1;
}

/// Komut çalışırken kuleden binalara sokak boyunca giden veri paketi.
class Paket {
  Paket(this.yol, this.renk, {this.hiz = .018});
  final List<V3> yol; // köşe noktaları
  final Color renk;
  final double hiz;
  double t = 0; // 0..1
  V3 get konum {
    final n = yol.length - 1;
    final u = (t * n).clamp(0.0, n - 1e-9);
    final i = u.floor();
    return yol[i].lerp(yol[i + 1], u - i);
  }
}

/// Süren (ya da yeni biten) çapraz inceleme.
class Inceleme {
  Inceleme(
    this.ajan,
    this.model,
    this.robot,
    this.dosyalar, {
    this.sayi,
    this.ust,
    this.elle = false,
  });
  final String ajan;
  final String? model;
  final Robot robot;
  final List<Bina> dosyalar; // incelenen binalar
  final int? sayi, ust;
  final bool elle;

  /// inceliyor, rapor, bitti, hata
  String durum = 'inceliyor';
  String? karar; // onay, duzelt, rapor, itiraz, sinir…
  List<(String, String)> bulgular = const []; // (önem, metin)

  /// İnceleyenin son açtığı dosyanın binası ve o anki adım metni.
  Bina? acik;
  String adim = '';
  final adimlar = <String>[];
  double zaman = 0;

  /// Bittiyse robotun şehirden ayrılmasına kalan süre (kare).
  double ayrilis = -1;
}

/// Robotun yapacağı bir iş (bir araç çağrısı).
class Eylem {
  Eylem(
    this.tur,
    this.metin, {
    this.yol,
    this.arti = 0,
    this.eksi = 0,
    this.aid,
    List<Bina> duraklar = const [],
    this.bolge = const [],
  }) : duraklar = duraklar;
  final String tur; // oku, ara, yaz, yeni, komut, test, web, yan, dusun
  final String metin;
  final String? yol;
  final int arti, eksi;

  /// Aracın kimliği: sonucu (başarı/hata) eşlemek için.
  final String? aid;

  /// Aramada robotun sırayla uğradığı binalar: aramanın sonucunda gerçekten
  /// eşleşen dosyalar (sonuç gelince dolar).
  List<Bina> duraklar;

  /// Aramanın kapsadığı bölge (aranan klasörün binaları): sonuç gelene dek
  /// robot bölgenin üstünde tarar, rastgele binalara gitmez.
  final List<Bina> bolge;

  /// Aracın sonucu geldiyse: true başarı, false hata.
  bool? basarili;

  /// Sonuç şehirde gösterildi mi (bir kez).
  bool gosterildi = false;
}

class Robot {
  Robot(this.renk, this.p);
  final Color renk;
  V3 p;
  V3 hiz = const V3(0, 0, 0);
  V3 hedef = const V3(0, 7, 2);

  /// Son konumlar (iz), en yenisi sonda.
  final iz = <V3>[];

  /// Dönüşte yatma (−1..1) ve hata sarsıntısı (0..1).
  double yatma = 0, sarsinti = 0;

  /// Yay çizen, yaylı bir uçuş: hedefe ivmelenir, sönümlenir; uzak hedefe
  /// giderken yükselir. [dt] 60 fps'te 1.
  void uc(double dt, {double guc = 1}) {
    final fark = hedef - p;
    final mesafe = fark.yatay;
    // uzak hedefe yükselerek git (yay), yaklaşınca in
    final kalkis = math.min(3.5, mesafe * .35);
    final h = V3(hedef.x, hedef.y + kalkis, hedef.z);
    final f = h - p;
    final k = .0042 * guc, sonum = math.pow(.88, dt).toDouble();
    hiz = (hiz + f * (k * dt)) * sonum;
    final hz = hiz.uzunluk, enFazla = .55 * guc;
    if (hz > enFazla) hiz = hiz * (enFazla / hz);
    p = p + hiz * dt;
    // yatma: yatay hızın kameraya göre yanal bileşeni yerine basitçe x hızı
    final hedefYatma = (hiz.x * 2.2 - hiz.z * 1.1).clamp(-1.0, 1.0);
    yatma += (hedefYatma - yatma) * (1 - math.pow(.9, dt).toDouble());
    sarsinti = math.max(0, sarsinti - .02 * dt);
    if (iz.isEmpty || (iz.last - p).uzunluk > .12) {
      iz.add(p);
      if (iz.length > 28) iz.removeAt(0);
    }
  }
}

/// Ajanın başlattığı bir alt ajan (Claude'un Task/Agent aracı): kendi
/// robotuyla şehre iner, kendi okuduğu ve düzenlediği binalara gider; işi
/// bitince ana robota döner ve kaybolur.
class AltAjan {
  AltAjan(this.aid, this.robot, this.aciklama, this.no);
  final String aid;
  final Robot robot;
  String aciklama;
  final int no;

  /// Arka planda mı (sonucu araç sonucu değil, görev bildirimiyle gelir).
  bool arka = false;

  /// Şu anki işi: oku, ara, yaz, yeni, komut, test, web, arac, bekle.
  String tur = 'bekle';
  Bina? hedef;
  List<Bina> bolge = const [];
  bool? basarili;

  /// Son olaydan beri geçen süre (kare): sessiz kalan alt ajan unutulur.
  double sessiz = 0;

  /// Bittiyse ayrılmasına kalan süre (kare); −1 sürüyor.
  double ayrilis = -1;
  int araclar = 0;
}

class SehirOyunu {
  SehirOyunu({required this.sehir, required this.cwd, required this.ajan})
    : robot = Robot(switch (ajan) {
        'codex' => const Color(0xFFDCEFFF),
        'agy' => const Color(0xFF7AA7FF),
        'opencode' => const Color(0xFFE5E7EB),
        'gemini' => const Color(0xFF9BB8FF),
        _ => const Color(0xFFFF8A5C),
      }, const V3(0, 9, 6));

  final Sehir sehir;
  final String cwd;
  final String ajan;
  final Robot robot;

  /// Alt ajanlar (başlatan aracın kimliği → alt ajan), başlama sırasıyla.
  final altlar = <String, AltAjan>{};
  int _altNo = 0;

  /// API yanıt vermedi, ajan bekleyip yeniden deniyor: (deneme, üst sınır).
  /// Ajandan yeni bir şey gelince kalkar.
  (int, int?)? yeniden;

  final kuyruk = <Eylem>[];
  Eylem? simdiki;

  /// Sonucu henüz gelmemiş ya da yeni bitmiş eylemler (aid → eylem).
  final _aidden = <String, Eylem>{};

  /// Bu turda yapılanlar: tür → sayı ("12 dosya okundu").
  final sayac = <String, int>{};

  final paketler = <Paket>[];

  /// Kameranın bakacağı yer ve ne kadar yaklaşacağı (0 uzak, 1 yakın).
  V3 odak = const V3(0, 0, 0);
  double yakinlik = 0;

  /// Çapraz inceleme: inceleyen ajanın robotu ve durumu.
  Inceleme? inceleme;

  /// Bulgu bayrakları: bina → (önem, metin). Yazan ajan binaya yeniden
  /// yazınca bayrak iner.
  final bayraklar = <Bina, (String, String)>{};

  /// Kulenin ve şehrin sonuç ışığı (test geçti/kaldı): renk ve güç.
  Color? sonucRenk;
  double sonucO = 0;
  double sure = 0;
  bool calisiyor = false;
  bool dusunuyor = false;
  double zaman = 0;

  /// Bekleyen onaylar, geliş sırasıyla: (rid, araç, özet, hedef bina). Biri
  /// kapanınca ötekiler sürer; robot ilkinde bekler.
  final onaylar = <({String rid, String arac, String ozet, Bina? bina})>[];
  ({String rid, String arac, String ozet, Bina? bina})? get onay =>
      onaylar.isEmpty ? null : onaylar.first;
  set onay(({String rid, String arac, String ozet, Bina? bina})? v) {
    onaylar.clear();
    if (v != null) onaylar.add(v);
  }

  /// Değişen dosyalar (oturum boyunca): göreli yol → (+, −).
  final degisen = <String, (int, int)>{};

  /// Yalnız bu turda değişenler: tur sonucu bundan sayılır.
  final turDegisen = <String, (int, int)>{};

  /// Son adımlar (alttaki şerit), en yenisi başta.
  final gecmis = <String>[];

  final parcaciklar = <Parcacik>[];
  final dalgalar = <Dalga>[];
  double bittiParlama = 0;
  String? bittiMetni;

  /// Tur hatayla mı durdu (bittiMetni'nin dili değişebilir).
  bool bittiHata = false;
  final _r = math.Random();

  String goreli(String yol) {
    if (yol.startsWith('$cwd/')) return yol.substring(cwd.length + 1);
    return yol.startsWith('./') ? yol.substring(2) : yol;
  }

  Bina? bina(String? yol) {
    if (yol == null || yol.isEmpty) return null;
    final g = goreli(yol);
    return sehir.yoldan[g];
  }

  void _ekle(Eylem e) {
    kuyruk.add(e);
    if (e.aid != null) _aidden[e.aid!] = e;
    sayac[e.tur] = (sayac[e.tur] ?? 0) + 1;
    // Canlı kalsın: ajan çok hızlıysa eski işler atlanır (sayaçta kalır).
    while (kuyruk.length > 8) {
      _bitir(kuyruk.removeAt(0), atlandi: true);
    }
  }

  static Map<String, dynamic> _girdi(dynamic g) {
    if (g is Map) return g.cast<String, dynamic>();
    if (g is String && g.startsWith('{')) {
      try {
        return (jsonDecode(g) as Map).cast<String, dynamic>();
      } catch (_) {}
    }
    return const {};
  }

  static int _satir(String? s) =>
      s == null || s.isEmpty ? 0 : '\n'.allMatches(s).length + 1;

  /// Köprü olayı (yalnız bu oturumun).
  void olay(Map<String, dynamic> e) {
    if (const {
      'parca',
      'metin',
      'arac',
      'arac_sonuc',
      'dusunce_parca',
      'bitti',
    }.contains(e['ev'])) {
      yeniden = null;
    }
    final alt = e['alt'] as String?;
    if (alt != null && (e['ev'] == 'arac' || e['ev'] == 'arac_sonuc')) {
      _altOlay(alt, e);
      return;
    }
    switch (e['ev']) {
      case 'yeniden':
        yeniden = (
          (e['deneme'] as num?)?.toInt() ?? 1,
          (e['ust'] as num?)?.toInt(),
        );
      case 'alt_ajan':
        final aid = e['aid'] as String? ?? '';
        final a = _altBaslat(aid, e['aciklama'] as String? ?? '');
        if (a == null) break;
        a.sessiz = 0;
        if (e['arka'] == true) a.arka = true;
        final ac = e['aciklama'] as String?;
        if (ac != null && ac.isNotEmpty) a.aciklama = ac;
        if (e['durum'] == 'bitti') _altBitir(a, e['basarili'] != false);
      case 'durum':
        final once = calisiyor;
        calisiyor = e['durum'] == 'calisiyor';
        if (calisiyor && !once) {
          // yeni tur
          sayac.clear();
          turDegisen.clear();
        }
        if (!calisiyor) dusunuyor = false;
      case 'inceleme':
        _inceleme(e);
      case 'inceleme_arac':
        final i = inceleme;
        if (i == null) break;
        final g = _girdi(e['girdi']);
        final yol =
            g['file_path'] as String? ??
            g['path'] as String? ??
            (e['ozet'] as String? ?? '')
                .split(' ')
                .firstWhere((s) => s.mutlakYol, orElse: () => '');
        final b = bina(yol);
        if (b != null) i.acik = b;
        i.adim = '${e['ad'] ?? ''} · ${_kisa(e['ozet'] as String?, 40)}';
        i.adimlar.insert(0, i.adim);
        if (i.adimlar.length > 6) i.adimlar.removeLast();
      case 'arac_sonuc':
        // Alt ajanı başlatan aracın sonucu: arka planda değilse iş bitti.
        final a = altlar[e['aid']];
        if (a != null && !a.arka) _altBitir(a, e['hata'] != true);
        final x = _aidden[e['aid']];
        if (x != null) {
          x.basarili = e['hata'] != true;
          if (x.tur == 'ara' && x.duraklar.isEmpty) {
            // Arama bitti: robot artık gerçekten eşleşen dosyalara uğrar.
            x.duraklar = _eslesenler(e['cikti'] as String?);
            if (identical(x, simdiki)) sure = 0;
          }
          // eylem çoktan bittiyse sonucu hemen göster; sürüyorsa robot
          // yerine varınca gösterilir (ilerle)
          if (!identical(x, simdiki) && !kuyruk.contains(x)) _sonuc(x);
        }
      case 'dusunce_parca' || 'dusunce':
        dusunuyor = true;
      case 'parca' || 'metin':
        dusunuyor = false;
      case 'arac':
        dusunuyor = false;
        calisiyor = true;
        _arac(e);
      case 'dosya':
        final g = goreli(e['yol'] as String? ?? '');
        if (g.isEmpty) break;
        if (!sehir.yoldan.containsKey(g) && e['eylem'] != 'silindi') {
          sehir.binaEkle(g);
        }
        degisen.putIfAbsent(g, () => (0, 0));
        turDegisen.putIfAbsent(g, () => (0, 0));
      case 'onay':
        final g = _girdi(e['girdi']);
        final rid = e['rid'] as String? ?? '';
        if (onaylar.any((o) => o.rid == rid)) break;
        onaylar.add((
          rid: rid,
          arac: e['arac'] as String? ?? '',
          ozet: e['ozet'] as String? ?? '',
          bina: bina(g['file_path'] as String? ?? g['path'] as String?),
        ));
      case 'onay_kapandi':
        final n = onaylar.length;
        onaylar.removeWhere((o) => o.rid == e['rid']);
        if (onaylar.length < n) {
          _sac(robot.p, const Color(0xFF4ADE80), 50, .22);
        }
      case 'bitti':
        onaylar.clear();
        calisiyor = false;
        dusunuyor = false;
        if (e['hata'] != null) {
          for (final a in altlar.values) {
            _altBitir(a, false);
          }
        }
        _bitti(e['hata'] as String?);
    }
  }

  static const _altRenkleri = [
    Color(0xFFDCEFFF),
    Color(0xFFFFD38A),
    Color(0xFF86EFAC),
    Color(0xFFF0ABFC),
    Color(0xFF93C5FD),
  ];

  /// Alt ajanı şehre indirir (zaten varsa onu döndürür).
  AltAjan? _altBaslat(String aid, String aciklama) {
    if (aid.isEmpty) return null;
    final var_ = altlar[aid];
    if (var_ != null) return var_;
    // Kalabalık olmasın: en çok 5 alt ajan; fazlası en eskisinin yerine.
    if (altlar.length >= 5) altlar.remove(altlar.keys.first);
    final no = ++_altNo;
    final a = AltAjan(
      aid,
      Robot(_altRenkleri[(no - 1) % _altRenkleri.length], robot.p),
      aciklama,
      no,
    );
    altlar[aid] = a;
    _sac(robot.p, a.robot.renk, 24, .12);
    return a;
  }

  void _altBitir(AltAjan a, bool basarili) {
    if (a.ayrilis >= 0) return;
    a
      ..basarili = basarili
      ..tur = 'bitti'
      ..hedef = null
      ..ayrilis = 150;
    if (!basarili) a.robot.sarsinti = 1;
  }

  /// Alt ajanın bir aracı ya da aracının sonucu: ana robotun sırasına
  /// girmez, alt ajanın robotu o binaya gider.
  void _altOlay(String aid, Map<String, dynamic> e) {
    final a = _altBaslat(aid, '');
    if (a == null || a.ayrilis >= 0) return;
    a.sessiz = 0;
    if (e['ev'] == 'arac_sonuc') {
      a.basarili = e['hata'] != true;
      if (e['hata'] == true) a.robot.sarsinti = .7;
      if (a.tur == 'ara') {
        final m = _eslesenler(e['cikti'] as String?);
        if (m.isNotEmpty) a.hedef = m.first;
      }
      return;
    }
    final ad = e['ad'] as String? ?? '';
    final g = _girdi(e['girdi']);
    final yol = g['file_path'] as String? ?? g['notebook_path'] as String?;
    a
      ..araclar += 1
      ..basarili = null
      ..bolge = const [];
    switch (ad) {
      case 'Read' || 'NotebookRead':
        a
          ..tur = 'oku'
          ..hedef = bina(yol);
      case 'Edit' || 'MultiEdit' || 'NotebookEdit' || 'Write':
        if (ad == 'Write' && bina(yol) == null && yol != null) {
          sehir.binaEkle(goreli(yol));
        }
        a
          ..tur = 'yaz'
          ..hedef = bina(yol);
        sayac['yaz'] = (sayac['yaz'] ?? 0) + 1;
      case 'Grep' || 'Glob' || 'LS':
        final ar = _arama('', g['path'] as String?);
        a
          ..tur = 'ara'
          ..hedef = ar.duraklar.firstOrNull
          ..bolge = ar.bolge;
      case 'Bash':
        final komut = g['command'] as String? ?? '';
        a
          ..tur =
              RegExp(r'\b(test|pytest|jest|vitest|analyze|lint)\b')
                  .hasMatch(komut)
              ? 'test'
              : 'komut'
          ..hedef = null;
      case 'WebSearch' || 'WebFetch':
        a
          ..tur = 'web'
          ..hedef = null;
      default:
        a
          ..tur = 'arac'
          ..hedef = null;
    }
  }

  /// Alt ajan robotunun hedefi: işinin binası, kule, uydu ya da ana robotun
  /// çevresinde kendi yeri.
  V3 _altHedefi(AltAjan a) {
    if (a.ayrilis >= 0) return robot.p + const V3(0, .4, 0);
    final b = a.hedef;
    if (b != null) return V3(b.x, b.h + 1.6, b.z - .3);
    if (a.tur == 'ara' && a.bolge.isNotEmpty) {
      var x = 0.0, z = 0.0, ust = 0.0;
      for (final q in a.bolge) {
        x += q.x;
        z += q.z;
        ust = math.max(ust, q.h);
      }
      final t = zaman * .06 + a.no;
      return V3(
        x / a.bolge.length + math.sin(t) * 1.3,
        ust + 2.6,
        z / a.bolge.length + math.cos(t) * 1,
      );
    }
    switch (a.tur) {
      case 'komut' || 'test':
        final aci = a.no * 1.3;
        return V3(
          sehir.kule.x + math.cos(aci) * 1.6,
          6.6,
          sehir.kule.z + math.sin(aci) * 1.6,
        );
      case 'web':
        return uydu * .5 + V3(0, -1, 0);
    }
    // ana robotun çevresinde, her alt ajan kendi açısında dolanır
    final aci = a.no * 2.1 + zaman * .012;
    return robot.p + V3(math.cos(aci) * 2.4, .8, math.sin(aci) * 2.4);
  }

  void _altlariIlerlet(double dt) {
    final giden = <String>[];
    for (final a in altlar.values) {
      a.sessiz += dt;
      a.robot.hedef = _altHedefi(a);
      a.robot.uc(dt, guc: 1.3);
      final b = a.hedef;
      final vardi = (a.robot.p - a.robot.hedef).uzunluk < 1;
      if (b != null && vardi && a.ayrilis < 0) {
        b.parlak = math.max(b.parlak, .55);
        if (a.tur == 'oku') b.okunan = math.max(b.okunan, .5);
        if (a.tur == 'yaz') b.vurguO = math.max(b.vurguO, .5);
        if (_r.nextDouble() < .2 * dt) {
          _sac(V3(b.x, b.h, b.z), a.robot.renk, 1, .06, yukari: .03);
        }
      }
      // Bildirimi kaçan alt ajan sonsuza dek kalmasın: 2 dk sessizse ayrılır.
      if (a.ayrilis < 0 && a.sessiz > 7200) _altBitir(a, true);
      if (a.ayrilis >= 0) {
        a.ayrilis -= dt;
        if (a.ayrilis < 0) {
          // ana robota rapor verip kaybolur
          _sac(
            robot.p,
            a.basarili == false ? const Color(0xFFFF5A6A) : a.robot.renk,
            30,
            .16,
          );
          giden.add(a.aid);
        }
      }
    }
    giden.forEach(altlar.remove);
  }

  void _arac(Map<String, dynamic> e) {
    final ad = e['ad'] as String? ?? '';
    final ozet = e['ozet'] as String? ?? '';
    final g = _girdi(e['girdi']);
    final yol = g['file_path'] as String? ?? g['notebook_path'] as String?;
    final aid = e['aid'] as String?;
    void ekle(Eylem x) => _ekle(
      Eylem(
        x.tur,
        x.metin,
        yol: x.yol,
        arti: x.arti,
        eksi: x.eksi,
        aid: aid,
        duraklar: x.duraklar,
        bolge: x.bolge,
      ),
    );
    switch (ad) {
      case 'Read' || 'NotebookRead':
        ekle(
          Eylem(
            'oku',
            tx('Oku · {yol}', {'yol': _kisa(yol ?? ozet)}),
            yol: yol,
          ),
        );
      case 'Grep' || 'Glob' || 'LS':
        ekle(
          _arama(
            '$ad · ${_kisa(g['pattern'] as String? ?? ozet)}',
            g['path'] as String?,
          ),
        );
      case 'Edit' || 'MultiEdit' || 'NotebookEdit':
        var arti = 0, eksi = 0;
        final duzenler = ad == 'MultiEdit'
            ? (g['edits'] as List? ?? const []).whereType<Map>()
            : [g];
        for (final d in duzenler) {
          arti += _satir(d['new_string'] as String?);
          eksi += _satir(d['old_string'] as String?);
        }
        ekle(
          Eylem(
            'yaz',
            tx('Düzenle · {yol}', {'yol': _kisa(yol)}),
            yol: yol,
            arti: arti,
            eksi: eksi,
          ),
        );
      case 'Write':
        final yeni = bina(yol) == null;
        ekle(
          Eylem(
            yeni ? 'yeni' : 'yaz',
            tx('Yaz · {yol}', {'yol': _kisa(yol)}),
            yol: yol,
            arti: _satir(g['content'] as String?),
          ),
        );
      case 'Düzenle': // Codex: değişen dosyalar
        for (final c in (g['changes'] as List? ?? const []).whereType<Map>()) {
          final p = c['path'] as String?;
          final diff = c['diff'] as String? ?? '';
          var arti = 0, eksi = 0;
          for (final s in const LineSplitter().convert(diff)) {
            if (s.startsWith('+') && !s.startsWith('+++')) arti++;
            if (s.startsWith('-') && !s.startsWith('---')) eksi++;
          }
          ekle(
            Eylem(
              bina(p) == null ? 'yeni' : 'yaz',
              tx('Düzenle · {yol}', {'yol': _kisa(p)}),
              yol: p,
              arti: arti,
              eksi: eksi,
            ),
          );
        }
      case 'Bash' || 'Komut':
        final komut = g['command'] as String? ?? ozet;
        // Codex komutu ne yaptığını ayrıca bildirir (commandActions): okuma
        // ve arama komutları kuleye değil, gerçek dosyaya ya da bölgeye gider.
        final eylemler = [
          for (final x in (g['eylemler'] as List? ?? const []).whereType<Map>())
            x,
        ];
        final okunan = [
          for (final x in eylemler)
            if (x['type'] == 'read' && x['path'] is String) x['path'] as String,
        ];
        final arama = eylemler
            .where((x) => x['type'] == 'search' || x['type'] == 'listFiles')
            .firstOrNull;
        if (eylemler.isNotEmpty && okunan.length == eylemler.length) {
          for (final y in okunan) {
            ekle(
              Eylem(
                'oku',
                tx('Oku · {yol}', {'yol': _kisa(y)}),
                yol: _mutlak(y),
              ),
            );
          }
        } else if (arama != null &&
            eylemler.every((x) => x['type'] != 'unknown')) {
          ekle(
            _arama(
              '${arama['type'] == 'search' ? tx('Ara') : tx('Listele')} · '
              '${_kisa(arama['query'] as String? ?? arama['path'] as String? ?? komut)}',
              arama['path'] as String?,
            ),
          );
        } else {
          final test = RegExp(r'\b(test|pytest|jest|vitest|analyze|lint)\b')
              .hasMatch(komut);
          ekle(Eylem(test ? 'test' : 'komut', _kisa(komut, 46)));
        }
      case 'WebSearch' || 'WebFetch' || 'Web araması':
        ekle(Eylem('web', 'Web · ${_kisa(ozet, 40)}'));
      case 'Task' || 'Agent':
        ekle(Eylem('yan', tx('Yan ajan · {ne}', {'ne': _kisa(ozet, 40)})));
      case 'TodoWrite':
        ekle(Eylem('dusun', tx('Plan güncellendi')));
      default:
        // Tanınmayan araç (MCP vb.): web değil, genel araç; şehrin üstünde.
        ekle(Eylem('arac', '${_kisa(ad, 18)} · ${_kisa(ozet, 30)}'));
    }
  }

  /// Göreli yolu çalışma klasörüne göre mutlak yapar (bina() ikisini de bulur).
  String _mutlak(String y) => y.mutlakYol || cwd.isEmpty ? y : '$cwd/$y';

  /// Arama eylemi: kapsadığı bölge bilinir, durakları sonuç gelince dolar.
  Eylem _arama(String metin, String? yol) {
    final kok = goreli(yol ?? '');
    final tek = bina(yol);
    if (tek != null) {
      // tek bir dosyada arama: doğrudan o bina
      return Eylem('ara', metin, duraklar: [tek], bolge: [tek]);
    }
    final bolge =
        sehir.binalar
            .where(
              (b) =>
                  kok.isEmpty ||
                  kok == '.' ||
                  kok == cwd ||
                  b.yol.startsWith(kok.endsWith('/') ? kok : '$kok/'),
            )
            .toList()
          ..sort((a, b) => (a.x + a.z).compareTo(b.x + b.z)); // tarama yönü
    return Eylem('ara', metin, bolge: bolge);
  }

  /// Arama çıktısındaki dosyalar (Grep/Glob/rg: "yol" ya da "yol:satır:…").
  List<Bina> _eslesenler(String? cikti) {
    final out = <Bina>[];
    for (final s in const LineSplitter().convert(cikti ?? '')) {
      final t = s.trim();
      if (t.isEmpty) continue;
      final b = bina(t) ?? bina(t.split(':').first);
      if (b != null && !out.contains(b)) out.add(b);
      if (out.length >= 5) break;
    }
    return out;
  }

  String _kisa(String? s, [int n = 34]) {
    if (s == null || s.isEmpty) return '';
    final t = s.contains('/') && !s.contains(' ') ? goreli(s) : s;
    final tek = t.replaceAll('\n', ' ');
    return tek.length > n ? '…${tek.substring(tek.length - n + 1)}' : tek;
  }

  void _bitti(String? hata) {
    bittiParlama = 1;
    final t = turDegisen.values.fold((
      0,
      0,
    ), (s, v) => (s.$1 + v.$1, s.$2 + v.$2));
    bittiHata = hata != null;
    bittiMetni = hata != null
        ? tx('Durdu · {hata}', {'hata': _kisa(hata, 40)})
        : turDegisen.isEmpty
        ? tx('Tamamlandı')
        : turDegisen.length == 1
        ? tx('Tamamlandı · 1 dosya · +{a} −{e}', {'a': t.$1, 'e': t.$2})
        : tx('Tamamlandı · {n} dosya · +{a} −{e}', {
            'n': turDegisen.length,
            'a': t.$1,
            'e': t.$2,
          });
    for (final y in turDegisen.keys) {
      final b = sehir.yoldan[y];
      if (b != null) _sac(V3(b.x, b.h, b.z), b.renk, 40, .14, yukari: .1);
    }
    dalgalar.add(
      Dalga(
        const V3(0, 0, 0),
        hata == null ? const Color(0xFF4ADE80) : const Color(0xFFFF5A6A),
        buyume: .5,
      ),
    );
  }

  void _sac(V3 p, Color renk, int n, double hiz, {double yukari = .04}) {
    for (var i = 0; i < n; i++) {
      parcaciklar.add(
        Parcacik(
          p,
          V3(
            (_r.nextDouble() - .5) * hiz,
            _r.nextDouble() * hiz + yukari,
            (_r.nextDouble() - .5) * hiz,
          ),
          renk,
        ),
      );
    }
    if (parcaciklar.length > 700) {
      parcaciklar.removeRange(0, parcaciklar.length - 700);
    }
  }

  static Color inceleyenRengi(String ajan) => switch (ajan) {
    'codex' => const Color(0xFFDCEFFF),
    'agy' => const Color(0xFF7AA7FF),
    'opencode' => const Color(0xFFE5E7EB),
    'gemini' => const Color(0xFF9BB8FF),
    _ => const Color(0xFFFF8A5C),
  };

  /// İnceleme olayları: başlayınca ikinci robot iner, rapor gelince bulgular
  /// binalara bayrak olur, onaylanınca şehir yeşil yanar ve robot ayrılır.
  void _inceleme(Map<String, dynamic> e) {
    switch (e['durum']) {
      case 'basladi':
        final ajan = e['ajan'] as String? ?? 'codex';
        final dosyalar = <Bina>[
          for (final d
              in (e['dosyalar'] as List? ?? const []).whereType<String>())
            if (bina(d) case final b?) b,
        ];
        final eski = inceleme;
        final r = eski != null && eski.ayrilis < 0
            ? eski.robot
            : Robot(inceleyenRengi(ajan), V3(sehir.yaricap, 12, sehir.yaricap));
        inceleme = Inceleme(
          ajan,
          e['model'] as String?,
          r,
          dosyalar.isEmpty
              ? [
                  ...(turDegisen.isEmpty ? degisen : turDegisen).keys
                      .map(bina)
                      .whereType<Bina>(),
                ]
              : dosyalar,
          sayi: (e['sayi'] as num?)?.toInt(),
          ust: (e['ust'] as num?)?.toInt(),
          elle: e['elle'] == true,
        );
      case 'rapor':
        final i = inceleme;
        if (i == null) break;
        i.durum = 'rapor';
        i.karar = e['karar'] as String?;
        i.bulgular = [
          for (final b in (e['bulgular'] as List? ?? const []).whereType<Map>())
            (b['onem'] as String? ?? 'not', b['metin'] as String? ?? ''),
        ];
        for (final (onem, metin) in i.bulgular) {
          final b = _bulguBinasi(metin);
          if (b == null) continue;
          final eski = bayraklar[b];
          if (eski == null || eski.$1 != 'onemli') bayraklar[b] = (onem, metin);
          _sac(
            V3(b.x, b.h + 1, b.z),
            onem == 'onemli'
                ? const Color(0xFFFF5A6A)
                : const Color(0xFFFBBF24),
            24,
            .12,
          );
        }
        if (i.karar == 'onay') _incelemeOnayi();
      case 'bitti':
        final i = inceleme;
        if (i == null) break;
        i.durum = 'bitti';
        i.karar = e['karar'] as String? ?? i.karar;
        if (i.karar == 'onay') _incelemeOnayi();
        i.ayrilis = 420;
      case 'hata':
        final i = inceleme;
        if (i == null) break;
        i.durum = 'hata';
        i.ayrilis = 240;
    }
  }

  void _incelemeOnayi() {
    bayraklar.clear();
    const yesil = Color(0xFF4ADE80);
    sonucRenk = yesil;
    sonucO = .8;
    for (final b in sehir.binalar) {
      b
        ..vurgu = yesil
        ..vurguO = .5;
    }
    final r = inceleme?.robot.p ?? robot.p;
    _sac(r, yesil, 60, .2, yukari: .08);
    dalgalar.add(Dalga(const V3(0, 0, 0), yesil, buyume: .5));
  }

  static final _bulguYolu = RegExp(r'([\w./-]+\.[A-Za-z0-9]+)(?::\d+)?');

  /// "lib/a.dart:42 — …" biçimli bulgunun binası.
  Bina? _bulguBinasi(String metin) {
    for (final m in _bulguYolu.allMatches(metin)) {
      final y = m.group(1)!;
      final b =
          bina(y) ??
          sehir.binalar
              .where((b) => b.yol.endsWith('/$y') || b.yol == y)
              .firstOrNull;
      if (b != null) return b;
    }
    return null;
  }

  /// İnceleyen robotun hedefi: açtığı dosya, yoksa incelenen binalar sırayla.
  V3 _inceleyenHedefi(Inceleme i) {
    if (i.ayrilis >= 0 && i.ayrilis < 200) {
      return V3(-sehir.yaricap * 1.4, 14, sehir.yaricap * 1.4); // ayrılıyor
    }
    if (i.durum != 'inceliyor') {
      // rapor: bayraklı binanın ya da yazan robotun yanında bekler
      final b = bayraklar.keys.firstOrNull;
      if (b != null) return V3(b.x + 2.6, b.h + 3.4, b.z + 1.2);
      return robot.p + const V3(2.2, .6, 0);
    }
    final b =
        i.acik ??
        (i.dosyalar.isEmpty
            ? null
            : i.dosyalar[(i.zaman ~/ 110) % i.dosyalar.length]);
    if (b == null) return V3(0, 9, 0);
    return V3(b.x - .3, b.h + 2.3, b.z - .3);
  }

  /// İnceleyenin o an taradığı bina.
  Bina? get incelenenBina {
    final i = inceleme;
    if (i == null || i.durum != 'inceliyor') return null;
    return i.acik ??
        (i.dosyalar.isEmpty
            ? null
            : i.dosyalar[(i.zaman ~/ 110) % i.dosyalar.length]);
  }

  /// Eylem bitti: yazılan satırlar sayılır, sonucu geldiyse gösterilir.
  void _bitir(Eylem e, {bool atlandi = false}) {
    final b = bina(e.yol);
    if (b != null &&
        (e.tur == 'yaz' || e.tur == 'yeni') &&
        bayraklar.remove(b) != null) {
      _sac(V3(b.x, b.h + 1, b.z), const Color(0xFF4ADE80), 30, .14); // onarıldı
    }
    if (b != null && (e.tur == 'yaz' || e.tur == 'yeni')) {
      final g = goreli(e.yol!);
      final eski = degisen[g] ?? (0, 0);
      degisen[g] = (eski.$1 + e.arti, eski.$2 + e.eksi);
      final t = turDegisen[g] ?? (0, 0);
      turDegisen[g] = (t.$1 + e.arti, t.$2 + e.eksi);
      if (atlandi) b.hedefH = (b.hedefH + .2).clamp(.6, 10.0);
    }
    if (!atlandi && e.basarili != null) _sonuc(e);
  }

  /// Aracın sonucu: hata kırmızı patlama ve sarsıntı; test geçtiyse şehir yeşil.
  void _sonuc(Eylem e) {
    if (e.gosterildi) return;
    e.gosterildi = true;
    final b = bina(e.yol);
    final yer = b != null
        ? V3(b.x, b.h, b.z)
        : e.tur == 'komut' || e.tur == 'test'
        ? V3(sehir.kule.x, 6.1, sehir.kule.z)
        : robot.p;
    if (e.basarili == false) {
      const kirmizi = Color(0xFFFF5A6A);
      _sac(yer, kirmizi, 60, .2, yukari: .06);
      dalgalar.add(Dalga(V3(yer.x, 0, yer.z), kirmizi, buyume: .32));
      robot.sarsinti = 1;
      if (b != null) {
        b
          ..vurgu = kirmizi
          ..vurguO = 1;
      }
      if (e.tur == 'test' || e.tur == 'komut') {
        sonucRenk = kirmizi;
        sonucO = 1;
      }
    } else if (e.tur == 'test') {
      const yesil = Color(0xFF4ADE80);
      sonucRenk = yesil;
      sonucO = 1;
      dalgalar.add(Dalga(V3(sehir.kule.x, 0, sehir.kule.z), yesil, buyume: .6));
      for (final bb in sehir.binalar) {
        bb
          ..vurgu = yesil
          ..vurguO = .55 + _r.nextDouble() * .3;
      }
      _sac(yer, yesil, 70, .22, yukari: .1);
    }
  }

  /// Kamera odağı: robotun işi; iş binadaysa yaklaşır, boşta şehrin tamamı.
  void _odakla(double dt) {
    final e = simdiki;
    final bina_ = onay?.bina ?? bina(e?.yol);
    final double hedefYakin;
    final V3 hedefOdak;
    if (onay != null || (e != null && bina_ != null)) {
      hedefYakin = 1;
      hedefOdak = bina_ != null ? V3(bina_.x, 0, bina_.z) : sehir.kule;
    } else if (e == null && incelenenBina != null) {
      hedefYakin = .8;
      final b = incelenenBina!;
      hedefOdak = V3(b.x, 0, b.z);
    } else if (e == null &&
        inceleme != null &&
        inceleme!.ayrilis < 0 &&
        bayraklar.isNotEmpty) {
      hedefYakin = .6;
      final b = bayraklar.keys.first;
      hedefOdak = V3(b.x, 0, b.z) * .8;
    } else if (e != null && (e.tur == 'komut' || e.tur == 'test')) {
      hedefYakin = .45;
      hedefOdak = sehir.kule * .5;
    } else if (e != null && e.tur == 'ara') {
      hedefYakin = .35;
      hedefOdak = V3(robot.p.x, 0, robot.p.z) * .7;
    } else {
      hedefYakin = 0;
      hedefOdak = const V3(0, 0, 0);
    }
    final k = 1 - math.pow(.975, dt).toDouble();
    yakinlik += (hedefYakin - yakinlik) * k;
    odak = odak.lerp(hedefOdak, k);
  }

  /// Komut sürerken kuleden binalara paket gönder; varınca bina yanıp söner.
  void _paketler(double dt) {
    final e = simdiki;
    final kule = sehir.kule;
    if (_vardi &&
        e != null &&
        (e.tur == 'komut' || e.tur == 'test') &&
        sehir.binalar.isNotEmpty &&
        _r.nextDouble() < .16 * dt) {
      final b = sehir.binalar[_r.nextInt(sehir.binalar.length)];
      // sokaklar: önce x, sonra z boyunca (ızgara gibi)
      final y = .08;
      paketler.add(
        Paket(
          [V3(kule.x, y, kule.z), V3(b.x, y, kule.z), V3(b.x, y, b.z)],
          e.tur == 'test' ? const Color(0xFF4ADE80) : const Color(0xFF62D0FF),
          hiz: .012 + _r.nextDouble() * .01,
        ),
      );
    }
    for (final p in paketler) {
      p.t += p.hiz * dt;
      if (p.t >= 1) {
        final son = p.yol.last;
        for (final b in sehir.binalar) {
          if ((b.x - son.x).abs() < .01 && (b.z - son.z).abs() < .01) {
            b.parlak = math.max(b.parlak, .7);
          }
        }
      }
    }
    paketler.removeWhere((p) => p.t >= 1);
    if (paketler.length > 60) paketler.removeRange(0, paketler.length - 60);
  }

  /// Aramada şu an uğranan bina.
  Bina? get aramaDuragi {
    final e = simdiki;
    if (e == null || e.tur != 'ara' || e.duraklar.isEmpty) return null;
    return e.duraklar[(sure ~/ _durak).clamp(0, e.duraklar.length - 1)];
  }

  /// Aramada bir durakta geçen süre (kare).
  static const _durak = 64.0;

  /// Robotun hedefi: işin binasının üstü, komut kulesi, uydu ya da şehrin üstü.
  V3 _hedef() {
    final o = onay;
    if (o != null) {
      final b = o.bina;
      if (b != null) return V3(b.x, b.h + 2.2, b.z + .2);
      return V3(sehir.kule.x, 8.2, sehir.kule.z + 1.4);
    }
    final e = simdiki;
    if (e == null) {
      final ust = sehir.binalar.fold<double>(4, (m, b) => math.max(m, b.h));
      return V3(
        math.sin(zaman * .01) * 2,
        ust + 2.5 + math.sin(zaman * .03) * .4,
        2,
      );
    }
    final b = bina(e.yol) ?? aramaDuragi;
    if (b != null) return V3(b.x, b.h + 1.9, b.z + .2);
    if (e.tur == 'ara' && e.bolge.isNotEmpty) {
      // sonuç beklenirken bölgenin üstünde, tarayan bir yay çizerek
      var x = 0.0, z = 0.0, ust = 0.0;
      for (final q in e.bolge) {
        x += q.x;
        z += q.z;
        ust = math.max(ust, q.h);
      }
      x /= e.bolge.length;
      z /= e.bolge.length;
      return V3(
        x + math.sin(zaman * .05) * 1.6,
        ust + 3,
        z + math.cos(zaman * .05) * 1.2,
      );
    }
    return switch (e.tur) {
      'komut' || 'test' => V3(sehir.kule.x, 7.8, sehir.kule.z + 1.4),
      'web' => uydu * .6,
      _ => V3(0, 8, 2),
    };
  }

  V3 get uydu => V3(
    math.cos(zaman * .004) * sehir.yaricap * .55,
    10,
    math.sin(zaman * .004) * sehir.yaricap * .55,
  );

  /// Bir kare: [dt] 60 fps'te 1.
  void ilerle(double dt) {
    zaman += dt;
    // sıradaki iş
    if (onay == null) {
      if (simdiki == null && kuyruk.isNotEmpty) {
        simdiki = kuyruk.removeAt(0);
        sure = 0;
        final e = simdiki!;
        gecmis.insert(0, e.metin);
        if (gecmis.length > 12) gecmis.removeLast();
        if (e.tur == 'yeni' && bina(e.yol) == null && e.yol != null) {
          sehir.binaEkle(goreli(e.yol!));
        }
        if (e.tur == 'yan') _altBaslat(e.aid ?? '', e.metin);
      }
      final e = simdiki;
      if (e != null) {
        if (_vardi || e.tur == 'ara') sure += dt;
        // sonuç geldiyse robot yerindeyken göster ve biraz bekle
        if (_vardi && e.basarili != null && !e.gosterildi && sure > 40) {
          _sonuc(e);
          sure = math.min(sure, 60);
        }
        // varınca en az ~2 sn (aramada her durak ~0,7 sn); arkada iş birikmişse kısalır
        final yigin = kuyruk.length;
        final enAz = e.tur == 'ara'
            ? (e.basarili == null && e.duraklar.isEmpty
                  ? (yigin == 0
                        ? 400.0
                        : 90.0) // sonucu bekle; iş birikirse kısa
                  : _durak * math.max(1, e.duraklar.length) + 20)
            : yigin == 0
            ? 130.0
            : yigin < 4
            ? 80.0
            : 45.0;
        if (sure > enAz || sure > 400) {
          _bitir(e);
          simdiki = null;
        }
      }
    }
    // robot
    final h = _hedef();
    robot.hedef = h;
    robot.uc(dt, guc: kuyruk.length > 3 || simdiki?.tur == 'ara' ? 1.7 : 1);
    _vardi = (robot.p - h).uzunluk < .9;
    final inc = inceleme;
    if (inc != null) {
      inc.zaman += dt;
      inc.robot.hedef = _inceleyenHedefi(inc);
      inc.robot.uc(dt, guc: 1.2);
      final tb = incelenenBina;
      if (tb != null) {
        tb.parlak = math.max(tb.parlak, .6);
        if (_r.nextDouble() < .3 * dt) {
          _sac(V3(tb.x, tb.h, tb.z), inc.robot.renk, 1, .05, yukari: .03);
        }
      }
      if (inc.ayrilis >= 0) {
        inc.ayrilis -= dt;
        if (inc.ayrilis < 0) inceleme = null;
      }
    }
    _odakla(dt);
    _paketler(dt);
    if (sonucO > 0) sonucO = math.max(0, sonucO - .008 * dt);
    for (final b in sehir.binalar) {
      if (b.vurguO > 0) b.vurguO = math.max(0, b.vurguO - .012 * dt);
      if (b.okunan > 0 && !(simdiki?.tur == 'oku' && bina(simdiki?.yol) == b)) {
        b.okunan = math.max(0, b.okunan - .02 * dt);
      }
    }
    final e = simdiki;
    if (_vardi && e != null && onay == null) _efekt(e, dt);
    if (dusunuyor && simdiki == null && _r.nextDouble() < .4 * dt) {
      final a = zaman * .1;
      _sac(
        robot.p + V3(math.cos(a) * 1.2, 0, math.sin(a) * 1.2),
        robot.renk,
        1,
        .02,
        yukari: .01,
      );
    }
    _altlariIlerlet(dt);
    // binalar: yükseklik ve parlaklık
    for (final b in sehir.binalar) {
      b.h += (b.hedefH - b.h) * (1 - math.pow(1 - .04, dt).toDouble());
      b.parlak *= math.pow(.975, dt).toDouble();
    }
    // parçacıklar ve dalgalar
    for (final p in parcaciklar) {
      p.p = p.p + p.v * dt;
      p.v = V3(p.v.x, p.v.y + p.yercekimi * dt, p.v.z);
      p.o -= .016 * dt;
    }
    parcaciklar.removeWhere((p) => p.o <= 0);
    for (final d in dalgalar) {
      d.r += d.buyume * dt;
      d.o -= .011 * dt;
    }
    dalgalar.removeWhere((d) => d.o <= 0);
    if (bittiParlama > 0) bittiParlama -= .004 * dt;
  }

  bool _vardi = false;
  bool get robotVardi => _vardi;
  double get taramaOrani => (sure * .012) % 1;

  void _efekt(Eylem e, double dt) {
    final b = bina(e.yol);
    switch (e.tur) {
      case 'oku':
        if (b != null) {
          b.parlak = math.max(b.parlak, .5);
          b.okunan = math.min(1, b.okunan + .012 * dt);
          // satırlar binadan robota akar
          for (var i = 0; i < 2; i++) {
            if (_r.nextDouble() > .8 * dt) continue;
            final cikis = V3(
              b.x + (_r.nextDouble() - .5) * 1.1,
              b.h * (1 - b.okunan) + .1,
              b.z + (_r.nextDouble() - .5) * 1.1,
            );
            final yon = robot.p - cikis;
            parcaciklar.add(
              Parcacik(cikis, yon * .03, b.renk, yercekimi: 0)..o = .9,
            );
          }
        }
      case 'ara':
        final d = aramaDuragi;
        if (d == null && e.bolge.isNotEmpty) {
          // bölge taraması: binalar sırayla hafifçe yanar
          final q = e.bolge[(zaman ~/ 6) % e.bolge.length];
          q
            ..vurgu = const Color(0xFFA78BFA)
            ..vurguO = math.max(q.vurguO, .55);
        }
        if (d != null) {
          d.parlak = 1;
          d
            ..vurgu = const Color(0xFFA78BFA)
            ..vurguO = 1;
          if ((sure % _durak) < dt) {
            dalgalar.add(
              Dalga(V3(d.x, 0, d.z), const Color(0xFFA78BFA), buyume: .22),
            );
            _sac(V3(d.x, d.h, d.z), const Color(0xFFC4B5FD), 18, .1);
          }
        }
      case 'yaz' || 'yeni':
        if (b != null) {
          b.parlak = 1;
          final ek = e.arti == 0 && e.eksi == 0
              ? .25
              : (e.arti - e.eksi * .6) / 160;
          if (sure < 6) b.hedefH = (b.hedefH + ek).clamp(.6, 10.0);
          if (_r.nextDouble() < .6 * dt) {
            _sac(
              V3(
                b.x + (_r.nextDouble() - .5) * 1.2,
                b.h,
                b.z + (_r.nextDouble() - .5) * 1.2,
              ),
              const Color(0xFFFFD38A),
              3,
              .12,
            );
          }
        }
      case 'komut' || 'test':
        if ((sure % 45) < dt) {
          dalgalar.add(
            Dalga(
              V3(sehir.kule.x, 0, sehir.kule.z),
              e.tur == 'test'
                  ? const Color(0xFF4ADE80)
                  : const Color(0xFF62D0FF),
              buyume: e.tur == 'test' ? .45 : .25,
            ),
          );
        }
        if (e.tur == 'test') {
          for (final bb in sehir.binalar) {
            if (_r.nextDouble() < .008 * dt) bb.parlak = .7;
          }
        }
    }
  }
}
