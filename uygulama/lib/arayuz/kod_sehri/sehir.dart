import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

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
  String get ad => yol.split('/').last;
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

/// Robotun yapacağı bir iş (bir araç çağrısı).
class Eylem {
  Eylem(this.tur, this.metin, {this.yol, this.arti = 0, this.eksi = 0});
  final String tur; // oku, ara, yaz, yeni, komut, test, web, yan, dusun
  final String metin;
  final String? yol;
  final int arti, eksi;
}

class Robot {
  Robot(this.renk, this.p);
  final Color renk;
  V3 p;
  V3 hedef = const V3(0, 7, 2);
}

class SehirOyunu {
  SehirOyunu({required this.sehir, required this.cwd, required this.ajan})
    : robot = Robot(switch (ajan) {
        'codex' => const Color(0xFFDCEFFF),
        'agy' => const Color(0xFF7AA7FF),
        _ => const Color(0xFFFF8A5C),
      }, const V3(0, 9, 6));

  final Sehir sehir;
  final String cwd;
  final String ajan;
  final Robot robot;
  Robot? yanRobot;
  Bina? yanHedef;
  double yanOmur = 0;

  final kuyruk = <Eylem>[];
  Eylem? simdiki;
  double sure = 0;
  bool calisiyor = false;
  bool dusunuyor = false;
  double zaman = 0;

  /// Bekleyen onay: (rid, araç, özet, hedef bina).
  ({String rid, String arac, String ozet, Bina? bina})? onay;

  /// Değişen dosyalar: göreli yol → (+, −).
  final degisen = <String, (int, int)>{};

  /// Son adımlar (alttaki şerit), en yenisi başta.
  final gecmis = <String>[];

  final parcaciklar = <Parcacik>[];
  final dalgalar = <Dalga>[];
  double bittiParlama = 0;
  String? bittiMetni;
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
    // Canlı kalsın: ajan çok hızlıysa eski işler atlanır.
    while (kuyruk.length > 4) {
      kuyruk.removeAt(0);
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
    switch (e['ev']) {
      case 'durum':
        calisiyor = e['durum'] == 'calisiyor';
        if (!calisiyor) dusunuyor = false;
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
      case 'onay':
        final g = _girdi(e['girdi']);
        onay = (
          rid: e['rid'] as String? ?? '',
          arac: e['arac'] as String? ?? '',
          ozet: e['ozet'] as String? ?? '',
          bina: bina(g['file_path'] as String? ?? g['path'] as String?),
        );
      case 'onay_kapandi':
        if (onay?.rid == e['rid']) {
          onay = null;
          _sac(robot.p, const Color(0xFF4ADE80), 50, .22);
        }
      case 'bitti':
        onay = null;
        calisiyor = false;
        dusunuyor = false;
        _bitti(e['hata'] as String?);
    }
  }

  void _arac(Map<String, dynamic> e) {
    final ad = e['ad'] as String? ?? '';
    final ozet = e['ozet'] as String? ?? '';
    final g = _girdi(e['girdi']);
    final yol = g['file_path'] as String? ?? g['notebook_path'] as String?;
    switch (ad) {
      case 'Read' || 'NotebookRead':
        _ekle(Eylem('oku', 'Oku · ${_kisa(yol ?? ozet)}', yol: yol));
      case 'Grep' || 'Glob' || 'LS':
        _ekle(
          Eylem(
            'ara',
            '$ad · ${_kisa(g['pattern'] as String? ?? ozet)}',
            yol: g['path'] as String?,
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
        _ekle(
          Eylem(
            'yaz',
            'Düzenle · ${_kisa(yol)}',
            yol: yol,
            arti: arti,
            eksi: eksi,
          ),
        );
      case 'Write':
        final yeni = bina(yol) == null;
        _ekle(
          Eylem(
            yeni ? 'yeni' : 'yaz',
            'Yaz · ${_kisa(yol)}',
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
          _ekle(
            Eylem(
              bina(p) == null ? 'yeni' : 'yaz',
              'Düzenle · ${_kisa(p)}',
              yol: p,
              arti: arti,
              eksi: eksi,
            ),
          );
        }
      case 'Bash' || 'Komut':
        final komut = g['command'] as String? ?? ozet;
        final test = RegExp(r'\b(test|pytest|jest|vitest|analyze|lint)\b')
            .hasMatch(komut);
        _ekle(Eylem(test ? 'test' : 'komut', _kisa(komut, 46)));
      case 'WebSearch' || 'WebFetch' || 'Web araması':
        _ekle(Eylem('web', 'Web · ${_kisa(ozet, 40)}'));
      case 'Task' || 'Agent':
        _ekle(Eylem('yan', 'Yan ajan · ${_kisa(ozet, 40)}'));
      case 'TodoWrite':
        _ekle(Eylem('dusun', 'Plan güncellendi'));
      default:
        _ekle(Eylem('web', '${_kisa(ad, 18)} · ${_kisa(ozet, 30)}'));
    }
  }

  String _kisa(String? s, [int n = 34]) {
    if (s == null || s.isEmpty) return '';
    final t = s.contains('/') && !s.contains(' ') ? goreli(s) : s;
    final tek = t.replaceAll('\n', ' ');
    return tek.length > n ? '…${tek.substring(tek.length - n + 1)}' : tek;
  }

  void _bitti(String? hata) {
    bittiParlama = 1;
    final t = degisen.values.fold((0, 0), (s, v) => (s.$1 + v.$1, s.$2 + v.$2));
    bittiMetni = hata != null
        ? 'Durdu · ${_kisa(hata, 40)}'
        : degisen.isEmpty
        ? 'Tamamlandı'
        : 'Tamamlandı · ${degisen.length} dosya · +${t.$1} −${t.$2}';
    for (final y in degisen.keys) {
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
    final b = bina(e.yol);
    if (b != null) return V3(b.x, b.h + 1.9, b.z + .2);
    return switch (e.tur) {
      'komut' || 'test' => V3(sehir.kule.x, 7.8, sehir.kule.z + 1.4),
      'web' => uydu * .6,
      _ => V3(0, 8, 2),
    };
  }

  V3 get uydu => V3(
    math.cos(zaman * .004) * (sehir.yaricap - 1),
    12,
    math.sin(zaman * .004) * (sehir.yaricap - 1),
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
        if (e.tur == 'yan') {
          final adaylar = sehir.binalar;
          yanHedef = adaylar.isEmpty
              ? null
              : adaylar[_r.nextInt(adaylar.length)];
          yanRobot = Robot(const Color(0xFFDCEFFF), robot.p);
          yanOmur = 900;
        }
      }
      final e = simdiki;
      if (e != null) {
        sure += dt;
        // en az ~1,3 sn; arkada bekleyen varsa daha kısa
        final enAz = kuyruk.isEmpty ? 150.0 : 75.0;
        if (sure > enAz && (_vardi || sure > 260)) {
          final b = bina(e.yol);
          if (b != null && (e.tur == 'yaz' || e.tur == 'yeni')) {
            final g = goreli(e.yol!);
            final eski = degisen[g] ?? (0, 0);
            degisen[g] = (eski.$1 + e.arti, eski.$2 + e.eksi);
          }
          simdiki = null;
        }
      }
    }
    // robot
    final h = _hedef();
    robot.hedef = h;
    final k = 1 - math.pow(1 - .055, dt).toDouble();
    robot.p = robot.p.lerp(h, k);
    _vardi = (robot.p - h).uzunluk < .7;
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
    // yan robot
    final y = yanRobot;
    if (y != null) {
      yanOmur -= dt;
      final b = yanHedef;
      final hh = b == null ? const V3(3, 8, 3) : V3(b.x, b.h + 1.6, b.z + .2);
      y.p = y.p.lerp(
        yanOmur > 0 ? hh : robot.p,
        1 - math.pow(1 - .04, dt).toDouble(),
      );
      if (b != null && yanOmur > 0) {
        b.parlak = math.max(b.parlak, .6);
        if (_r.nextDouble() < .25 * dt) {
          _sac(V3(b.x, b.h, b.z), y.renk, 2, .1);
        }
      }
      if (yanOmur < -120) yanRobot = null;
    }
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
  double get taramaOrani => (sure * .012) % 1;

  void _efekt(Eylem e, double dt) {
    final b = bina(e.yol);
    switch (e.tur) {
      case 'oku' || 'ara':
        if (b != null) b.parlak = math.max(b.parlak, .5);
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
