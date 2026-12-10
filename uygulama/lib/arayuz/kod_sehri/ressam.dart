import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../dil/dil.dart';
import 'sehir.dart';

/// Kamera: hedefin çevresinde dönen, yukarıdan bakan basit bir perspektif.
class Kamera {
  double aci = .6, egim = .62, uzaklik = 40;
  V3 hedef = const V3(0, 1.5, 0);
  Size boyut = Size.zero;

  late double _ca, _sa, _ce, _se, _f;

  void hazirla(Size s) {
    boyut = s;
    _ca = math.cos(aci);
    _sa = math.sin(aci);
    _ce = math.cos(egim);
    _se = math.sin(egim);
    // 42° dikey görüş açısı
    _f = s.height / 2 / math.tan(21 * math.pi / 180);
  }

  /// Dünya noktası → (ekran noktası, derinlik). Derinlik büyüdükçe uzak.
  (Offset, double) izdus(V3 p) {
    final x = p.x - hedef.x, y = p.y - hedef.y, z = p.z - hedef.z;
    final x1 = x * _ca - z * _sa;
    final z1 = x * _sa + z * _ca;
    final y2 = y * _ce - z1 * _se;
    final z2 = y * _se + z1 * _ce;
    final d = math.max(.5, uzaklik - z2);
    return (
      Offset(boyut.width / 2 + x1 * _f / d, boyut.height / 2 - y2 * _f / d),
      d,
    );
  }

  double olcek(double d) => _f / d;

  /// Yatay bir yüzey normalinin kameraya bakıp bakmadığı (yan yüzler için).
  bool bakiyor(double nx, double nz) => (nx * _sa + nz * _ca) > 0;

  /// Robotun işini izler: odaklanan işte yaklaşır, boşta şehrin tamamı.
  /// Dikey ekranda daha yukarıdan bakar. [odakla] kapalıysa (Üs) hep geniş.
  void izle(
    SehirOyunu oyun,
    double dt, {
    double carpan = 1,
    bool odakla = true,
  }) {
    final k = 1 - math.pow(.97, dt).toDouble();
    final dik = boyut.height > boyut.width * 1.2;
    egim += ((dik ? .98 : .62) - egim) * k;
    if (boyut == Size.zero) return;
    final yarim = 21 * math.pi / 180;
    final yatay = math.atan(math.tan(yarim) * boyut.width / boyut.height);
    final tam =
        (oyun.sehir.yaricap + 2.5) / math.tan(math.min(yarim, yatay)) * carpan;
    final y = odakla ? oyun.yakinlik : 0.0;
    final yakin = math.max(16.0, tam * .5);
    uzaklik += (tam + (yakin - tam) * y - uzaklik) * k;
    final o = odakla ? oyun.odak : const V3(0, 0, 0);
    final h = V3(o.x, 1.5 + y * 1.2, o.z);
    hedef = hedef.lerp(h, k);
    if (!odakla) return;
    // Robot (ve tepesindeki etiket) kadrajın güvenli alanında kalsın: alt
    // kısımda iş kartı var. Dışarı taşıyorsa geri çekil ve ona doğru kay.
    final (rp, _) = izdus(oyun.robot.p);
    final guvenli = Rect.fromLTRB(
      boyut.width * .1,
      boyut.height * .14,
      boyut.width * .9,
      boyut.height * (dik ? .6 : .72),
    );
    if (!guvenli.contains(rp)) {
      uzaklik += uzaklik * .35 * k;
      final r = oyun.robot.p;
      hedef = hedef.lerp(V3(r.x, hedef.y, r.z), k * .5);
    }
  }

  /// Kameranın dünyada durduğu yatay yön (sıralama için).
  double derinlik(double x, double z) =>
      -((x - hedef.x) * _sa + (z - hedef.z) * _ca);
}

class SehirRessami extends CustomPainter {
  SehirRessami(this.oyun, this.kam, this.saat) : super(repaint: saat);
  final SehirOyunu oyun;
  final Kamera kam;
  final Listenable saat;

  static final _yildizlar = List.generate(220, (i) {
    final r = math.Random(i * 7919);
    return (r.nextDouble(), r.nextDouble(), r.nextDouble());
  });

  @override
  void paint(Canvas c, Size s) {
    kam.hazirla(s);
    _arkaPlan(c, s);
    _ada(c);
    _mahalleler(c);
    _dalgalar(c);
    // binalar ve kule: uzaktan yakına
    final sirali = [
      ...oyun.sehir.binalar.where((b) => b.gorunur),
    ]..sort((a, b) => kam.derinlik(a.x, a.z).compareTo(kam.derinlik(b.x, b.z)));
    final kuleD = kam.derinlik(oyun.sehir.kule.x, oyun.sehir.kule.z);
    var kuleCizildi = false;
    for (final b in sirali.reversed) {
      if (!kuleCizildi && kam.derinlik(b.x, b.z) < kuleD) {
        _kule(c);
        kuleCizildi = true;
      }
      _bina(c, b);
    }
    if (!kuleCizildi) _kule(c);
    _paketler(c);
    _uydu(c);
    _efektler(c);
    _bayraklar(c);
    _iz(c, oyun.robot);
    for (final a in oyun.altlar.values) {
      _iz(c, a.robot);
      _robot(c, a.robot, a.ayrilis >= 0 ? 1.4 * (a.ayrilis / 150) + .2 : 1.4);
    }
    final inc = oyun.inceleme;
    if (inc != null) {
      _incelemeTaramasi(c, inc);
      _iz(c, inc.robot);
      _robot(c, inc.robot, 1.9);
      _buyutec(c, inc.robot);
    }
    _robot(c, oyun.robot, 2.2);
    _parcaciklar(c);
    _sonucIsigi(c, s);
    _etiketler(c);
    _altEtiketleri(c);
    _robotEtiketi(c);
  }

  /// Her alt ajanın üstünde ne yaptığı: "ALT 2 · OKUYOR".
  void _altEtiketleri(Canvas c) {
    for (final a in oyun.altlar.values) {
      final ne = switch (a.tur) {
        'oku' => tx('OKUYOR'),
        'ara' => tx('TARIYOR'),
        'yaz' => tx('DÜZENLİYOR'),
        'komut' => tx('KOMUT'),
        'test' => a.basarili == false ? tx('TEST KALDI') : tx('TEST'),
        'web' => tx('WEB'),
        'arac' => tx('ARAÇ'),
        'bitti' => a.basarili == false ? tx('HATA') : tx('BİTTİ'),
        _ => tx('BAŞLIYOR'),
      };
      final (p, d) = kam.izdus(a.robot.p);
      _etiket(
        c,
        p.translate(0, -kam.olcek(d) * 1.05),
        tx('ALT {n} · {ne}', {'n': a.no, 'ne': ne}),
        a.tur == 'bitti' && a.basarili == false
            ? const Color(0xFFFF5A6A)
            : a.robot.renk,
      );
    }
  }

  /// Robotun üstünde şu anki işin adı: ne yaptığını anlamak için karta
  /// dönmek gerekmesin.
  void _robotEtiketi(Canvas c) {
    final e = oyun.simdiki;
    final o = oyun.onay;
    final yd = oyun.yeniden;
    final (String, Color)? et = o != null
        ? (
            '${tx('ONAY BEKLİYOR')}${oyun.onaylar.length > 1 ? ' ×${oyun.onaylar.length}' : ''}',
            const Color(0xFFFFB547),
          )
        : yd != null
        ? (
            '${tx('YENİDEN DENİYOR')} · ${yd.$1}${yd.$2 != null ? '/${yd.$2}' : ''}',
            const Color(0xFFFFB547),
          )
        : e == null
        ? (oyun.dusunuyor ? (tx('DÜŞÜNÜYOR'), const Color(0xFFC4B5FD)) : null)
        : e.basarili == false && e.gosterildi
        ? (tx('HATA'), const Color(0xFFFF5A6A))
        : switch (e.tur) {
            'oku' => (tx('OKUYOR'), const Color(0xFF62D0FF)),
            'ara' =>
              e.duraklar.isEmpty && e.basarili == null
                  ? (tx('TARANIYOR'), const Color(0xFFA78BFA))
                  : e.duraklar.isEmpty
                  ? (tx('EŞLEŞME YOK'), const Color(0xFFA78BFA))
                  : (
                      '${tx('BULDU')} · ${e.duraklar.length}',
                      const Color(0xFFA78BFA),
                    ),
            'yaz' => (tx('DÜZENLİYOR'), const Color(0xFFFFD38A)),
            'yeni' => (tx('YENİ DOSYA'), const Color(0xFFFFD38A)),
            'test' => (
              e.basarili == null
                  ? tx('TEST')
                  : e.basarili!
                  ? tx('TEST GEÇTİ')
                  : tx('TEST KALDI'),
              const Color(0xFF4ADE80),
            ),
            'komut' => (tx('KOMUT'), const Color(0xFF62D0FF)),
            'web' => (tx('WEB'), const Color(0xFF93C5FD)),
            'yan' => (tx('YAN AJAN'), const Color(0xFFDCEFFF)),
            'dusun' => (tx('PLAN'), const Color(0xFFC4B5FD)),
            'izle' => (tx('ÇALIŞIYOR'), const Color(0xFF62D0FF)),
            _ => (tx('ARAÇ'), const Color(0xFF94A3B8)),
          };
    if (et == null) return;
    final (p, d) = kam.izdus(oyun.robot.p);
    _etiket(c, p.translate(0, -kam.olcek(d) * 1.6), et.$1, et.$2);
  }

  /// Hedef binanın adı ve (yazarken) canlı +/− sayacı.
  void _etiketler(Canvas c) {
    final e = oyun.simdiki;
    final o = oyun.onay;
    if (o == null &&
        e != null &&
        (e.tur == 'komut' || e.tur == 'test') &&
        e.metin.isNotEmpty) {
      final k = oyun.sehir.kule;
      final (p, _) = kam.izdus(V3(k.x, 7.2, k.z));
      _etiket(
        c,
        p,
        '\$ ${e.metin.length > 40 ? '${e.metin.substring(0, 39)}…' : e.metin}',
        e.tur == 'test' ? const Color(0xFF4ADE80) : const Color(0xFF62D0FF),
      );
    }
    final b = o?.bina ?? oyun.bina(e?.yol) ?? oyun.aramaDuragi;
    if (b == null) return;
    // ad binanın dibinde (robot tepede durur, üst üste binmesin)
    final (p, _) = kam.izdus(V3(b.x, -.2, b.z + 1.1));
    _etiket(
      c,
      p,
      b.yol.length > 38 ? '…${b.yol.substring(b.yol.length - 37)}' : b.yol,
      o != null ? const Color(0xFFFFB547) : const Color(0xFF62D0FF),
    );
    if (o == null && e != null && (e.tur == 'yaz' || e.tur == 'yeni')) {
      final t = (oyun.sure / 150).clamp(0.0, 1.0);
      final (q, _) = kam.izdus(V3(b.x, b.h + 3.4, b.z));
      _etiket(
        c,
        q,
        '+${(e.arti * t).round()}  −${(e.eksi * t).round()}',
        const Color(0xFF4ADE80),
      );
    }
  }

  void _etiket(Canvas c, Offset p, String metin, Color renk) {
    final tp = TextPainter(
      text: TextSpan(
        text: metin,
        style: TextStyle(
          color: renk,
          fontSize: 11,
          fontFamily: 'monospace',
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final r = Rect.fromCenter(
      center: p.translate(0, -tp.height / 2 - 4),
      width: tp.width + 14,
      height: tp.height + 6,
    );
    c.drawRRect(
      RRect.fromRectAndRadius(r, const Radius.circular(3)),
      Paint()..color = const Color(0xD9060A16),
    );
    c.drawRRect(
      RRect.fromRectAndRadius(r, const Radius.circular(3)),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = renk.withValues(alpha: .45),
    );
    tp.paint(c, r.topLeft + const Offset(7, 3));
  }

  void _arkaPlan(Canvas c, Size s) {
    c.drawRect(
      Offset.zero & s,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(s.width / 2, s.height * .45),
          s.longestSide * .8,
          const [Color(0xFF0B1430), Color(0xFF05070F), Color(0xFF020309)],
          const [0, .55, 1],
        ),
    );
    final p = Paint();
    for (final (x, y, z) in _yildizlar) {
      final sx = ((x + kam.aci * .05 * z) % 1) * s.width;
      final parla =
          .25 + .55 * z * (.6 + .4 * math.sin(oyun.zaman * .02 + x * 40));
      p.color = Color.fromRGBO(200, 220, 255, parla);
      c.drawCircle(Offset(sx, y * s.height), z > .85 ? 1.2 : .7, p);
    }
  }

  List<Offset> _altigen(double r, double y) => [
    for (var i = 0; i < 6; i++)
      kam
          .izdus(
            V3(
              math.cos(math.pi / 6 + i * math.pi / 3) * r,
              y,
              math.sin(math.pi / 6 + i * math.pi / 3) * r,
            ),
          )
          .$1,
  ];

  void _ada(Canvas c) {
    final r = oyun.sehir.yaricap;
    final ust = _altigen(r, 0), alt = _altigen(r * .78, -3.2);
    final ic = Paint()..color = const Color(0xFF0C1329);
    // yan yüzler (kayalık)
    for (var i = 0; i < 6; i++) {
      final j = (i + 1) % 6;
      final aOrt = math.pi / 6 + (i + .5) * math.pi / 3;
      if (!kam.bakiyor(math.cos(aOrt), math.sin(aOrt))) continue;
      final yol = Path()..addPolygon([ust[i], ust[j], alt[j], alt[i]], true);
      c.drawPath(
        yol,
        Paint()
          ..color = Color.lerp(
            const Color(0xFF0A1022),
            const Color(0xFF16223F),
            (math.sin(aOrt) + 1) / 3,
          )!,
      );
    }
    // alttaki koni
    final uc = kam.izdus(const V3(0, -11, 0)).$1;
    for (var i = 0; i < 6; i++) {
      final j = (i + 1) % 6;
      final aOrt = math.pi / 6 + (i + .5) * math.pi / 3;
      if (!kam.bakiyor(math.cos(aOrt), math.sin(aOrt))) continue;
      c.drawPath(
        Path()..addPolygon([alt[i], alt[j], uc], true),
        Paint()..color = const Color(0xFF070B18),
      );
    }
    c.drawPath(Path()..addPolygon(ust, true), ic);
    // ızgara
    final izg = Paint()
      ..color = const Color(0xFF1D3360).withValues(alpha: .55)
      ..strokeWidth = .7;
    for (var k = -r; k <= r; k += 2) {
      final m = math.sqrt(math.max(0, r * r * .74 - k * k));
      c.drawLine(
        kam.izdus(V3(k, .01, -m)).$1,
        kam.izdus(V3(k, .01, m)).$1,
        izg,
      );
      c.drawLine(
        kam.izdus(V3(-m, .01, k)).$1,
        kam.izdus(V3(m, .01, k)).$1,
        izg,
      );
    }
    c.drawPath(
      Path()..addPolygon(ust, true),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = const Color(0xFF62D0FF).withValues(alpha: .55),
    );
  }

  void _mahalleler(Canvas c) {
    for (final (renk, x, z, y) in oyun.sehir.mahalleler.values) {
      final kose = [
        kam.izdus(V3(x - y, .02, z - y)).$1,
        kam.izdus(V3(x + y, .02, z - y)).$1,
        kam.izdus(V3(x + y, .02, z + y)).$1,
        kam.izdus(V3(x - y, .02, z + y)).$1,
      ];
      c.drawPath(
        Path()..addPolygon(kose, true),
        Paint()..color = renk.withValues(alpha: .07),
      );
    }
  }

  void _bina(Canvas c, Bina b) {
    const w = .65;
    final h = b.h;
    V3 k(double dx, double y, double dz) => V3(b.x + dx, y, b.z + dz);
    final parlak = b.parlak.clamp(0.0, 1.0);
    final kenar = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = b.renk.withValues(alpha: .5 + parlak * .5);
    // dört yan: kameraya bakanlar
    const yanlar = [
      (0.0, 1.0, -w, w, w, w),
      (1.0, 0.0, w, w, w, -w),
      (0.0, -1.0, w, -w, -w, -w),
      (-1.0, 0.0, -w, -w, -w, w),
    ];
    for (final (nx, nz, x1, z1, x2, z2) in yanlar) {
      if (!kam.bakiyor(nx, nz)) continue;
      final a = kam.izdus(k(x1, 0, z1)).$1, bb = kam.izdus(k(x2, 0, z2)).$1;
      final cc = kam.izdus(k(x2, h, z2)).$1, d = kam.izdus(k(x1, h, z1)).$1;
      final isik = (.35 + .25 * (nx * .6 + nz * .8)).clamp(.12, .6);
      final yuz = Path()..addPolygon([a, bb, cc, d], true);
      c.drawPath(
        yuz,
        Paint()
          ..color = Color.lerp(
            const Color(0xFF0B1124),
            b.renk,
            isik * .18 + parlak * .25,
          )!,
      );
      // pencereler: kat kat ışık şeritleri
      final katlar = (h / .45).floor();
      final pen = Paint()
        ..strokeWidth = math.max(
          1,
          kam.olcek(kam.izdus(k(0, h / 2, 0)).$2) * .06,
        )
        ..color = b.renk.withValues(alpha: .38 + parlak * .5);
      final okunanY = h * (1 - b.okunan);
      final okuPen = Paint()
        ..strokeWidth = pen.strokeWidth
        ..color = Colors.white.withValues(alpha: .85);
      for (var i = 0; i < katlar && i < b.katlar.length; i++) {
        final kY = .3 + i * .45;
        final t = kY / h;
        if (t >= 1) break;
        final okundu = b.okunan > 0 && kY >= okunanY;
        if (!b.katlar[i] && !okundu) continue;
        final s1 = Offset.lerp(a, d, t)!, s2 = Offset.lerp(bb, cc, t)!;
        c.drawLine(
          Offset.lerp(s1, s2, .12)!,
          Offset.lerp(s1, s2, .88)!,
          okundu ? okuPen : pen,
        );
      }
      if (b.vurgu != null && b.vurguO > 0) {
        c.drawPath(
          yuz,
          Paint()..color = b.vurgu!.withValues(alpha: b.vurguO * .45),
        );
      }
      c.drawPath(yuz, kenar);
    }
    // çatı
    final cati = [
      kam.izdus(k(-w, h, -w)).$1,
      kam.izdus(k(w, h, -w)).$1,
      kam.izdus(k(w, h, w)).$1,
      kam.izdus(k(-w, h, w)).$1,
    ];
    c.drawPath(
      Path()..addPolygon(cati, true),
      Paint()
        ..color = Color.lerp(
          const Color(0xFF111A35),
          b.renk,
          .3 + parlak * .5,
        )!,
    );
    c.drawPath(Path()..addPolygon(cati, true), kenar);
    if (parlak > .05) {
      final (m, d) = kam.izdus(k(0, h, 0));
      _parilti(c, m, kam.olcek(d) * 1.8, b.renk, parlak * .55);
    }
    if (b.vurgu != null && b.vurguO > .05) {
      final (m, d) = kam.izdus(k(0, h, 0));
      _parilti(c, m, kam.olcek(d) * 2.4, b.vurgu!, b.vurguO * .6);
    }
  }

  void _kule(Canvas c) {
    final k = oyun.sehir.kule;
    final alt = kam.izdus(V3(k.x, 0, k.z)), ust = kam.izdus(V3(k.x, 5.6, k.z));
    final o = kam.olcek(alt.$2);
    c.drawLine(
      alt.$1,
      ust.$1,
      Paint()
        ..strokeWidth = o * .9
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF16213F),
    );
    c.drawLine(
      alt.$1,
      ust.$1,
      Paint()
        ..strokeWidth = o * .12
        ..color = const Color(0xFF62D0FF).withValues(alpha: .5),
    );
    final tepe = kam.izdus(V3(k.x, 6.1, k.z));
    final e = oyun.simdiki;
    final aktif =
        e != null && (e.tur == 'komut' || e.tur == 'test') ||
        oyun.onay != null && oyun.onay!.bina == null;
    final renk = oyun.onay != null && oyun.onay!.bina == null
        ? const Color(0xFFFFB547)
        : oyun.sonucO > .05 && oyun.sonucRenk != null
        ? oyun.sonucRenk!
        : e?.tur == 'test'
        ? const Color(0xFF4ADE80)
        : const Color(0xFF62D0FF);
    if (oyun.sonucO > .05) {
      _parilti(
        c,
        tepe.$1,
        kam.olcek(tepe.$2) * (3 + 5 * (1 - oyun.sonucO)),
        renk,
        oyun.sonucO * .8,
      );
    }
    _parilti(
      c,
      tepe.$1,
      kam.olcek(tepe.$2) * (aktif ? 2.4 : 1.2),
      renk,
      aktif ? .9 : .5,
    );
    c.drawCircle(tepe.$1, kam.olcek(tepe.$2) * .35, Paint()..color = renk);
    if (aktif && oyun.onay == null) {
      final gok = kam.izdus(V3(k.x, 30, k.z)).$1;
      c.drawLine(
        tepe.$1,
        gok,
        Paint()
          ..strokeWidth = kam.olcek(tepe.$2) * .5
          ..color = renk.withValues(alpha: .18),
      );
      c.drawLine(
        tepe.$1,
        gok,
        Paint()
          ..strokeWidth = 1.6
          ..color = renk.withValues(alpha: .85),
      );
    }
  }

  void _uydu(Canvas c) {
    final (p, d) = kam.izdus(oyun.uydu);
    final o = kam.olcek(d);
    c.drawRect(
      Rect.fromCenter(center: p, width: o * 1.8, height: o * .35),
      Paint()..color = const Color(0xFF1E40AF),
    );
    c.drawRect(
      Rect.fromCenter(center: p, width: o * .5, height: o * .5),
      Paint()..color = const Color(0xFF7C8DB5),
    );
    final e = oyun.simdiki;
    if (e?.tur == 'web' && oyun.onay == null) {
      final r = kam.izdus(oyun.robot.p).$1;
      c.drawLine(
        r,
        p,
        Paint()
          ..strokeWidth = 4
          ..color = const Color(0xFF93C5FD).withValues(alpha: .2),
      );
      c.drawLine(
        r,
        p,
        Paint()
          ..strokeWidth = 1.4
          ..color = const Color(0xFF93C5FD),
      );
      // gidip gelen veri
      for (var i = 0; i < 4; i++) {
        final t = ((oyun.zaman * .02) + i / 4) % 1;
        final q = Offset.lerp(i.isEven ? r : p, i.isEven ? p : r, t)!;
        _parilti(c, q, 9, const Color(0xFFBFDBFE), .9);
        c.drawCircle(q, 2.2, Paint()..color = Colors.white);
      }
    }
  }

  /// Komut paketleri: sokaklarda kayan, kuyruklu ışıklar.
  void _paketler(Canvas c) {
    for (final p in oyun.paketler) {
      final (s, d) = kam.izdus(p.konum);
      final o = kam.olcek(d);
      final geri = Paket(p.yol, p.renk)..t = math.max(0, p.t - .06);
      final (g, _) = kam.izdus(geri.konum);
      c.drawLine(
        g,
        s,
        Paint()
          ..strokeWidth = math.max(1.2, o * .12)
          ..strokeCap = StrokeCap.round
          ..shader = ui.Gradient.linear(g, s, [
            p.renk.withValues(alpha: 0),
            p.renk.withValues(alpha: .9),
          ]),
      );
      _parilti(c, s, o * .5, p.renk, .8);
    }
  }

  /// Bulgu bayrakları: binanın tepesinde dalgalanan kırmızı (önemli) ya da
  /// sarı (not) bayrak.
  void _bayraklar(Canvas c) {
    for (final MapEntry(key: b, value: (onem, _)) in oyun.bayraklar.entries) {
      final renk = onem == 'onemli'
          ? const Color(0xFFFF5A6A)
          : const Color(0xFFFBBF24);
      final dip = kam.izdus(V3(b.x, b.h, b.z));
      final tepe = kam.izdus(V3(b.x, b.h + 2.6, b.z));
      final o = kam.olcek(tepe.$2);
      c.drawLine(
        dip.$1,
        tepe.$1,
        Paint()
          ..strokeWidth = math.max(1.2, o * .06)
          ..color = const Color(0xFFCBD5EA),
      );
      final dalga = math.sin(oyun.zaman * .12 + b.x) * o * .12;
      final en = o * 1.7, boy = o * .95;
      final bayrak = Path()
        ..moveTo(tepe.$1.dx, tepe.$1.dy)
        ..quadraticBezierTo(
          tepe.$1.dx + en * .5,
          tepe.$1.dy - dalga,
          tepe.$1.dx + en,
          tepe.$1.dy + boy * .5 + dalga * .5,
        )
        ..quadraticBezierTo(
          tepe.$1.dx + en * .5,
          tepe.$1.dy + boy + dalga,
          tepe.$1.dx,
          tepe.$1.dy + boy,
        )
        ..close();
      _parilti(c, tepe.$1, o * 1.6, renk, .35 + .2 * math.sin(oyun.zaman * .1));
      c.drawPath(bayrak, Paint()..color = renk);
      c.drawCircle(
        dip.$1,
        o * .18,
        Paint()..color = renk.withValues(alpha: .9),
      );
    }
  }

  /// İnceleyenin taradığı bina: çevresinde dönen kesikli bir halka ve
  /// robottan binaya ince bir bakış çizgisi.
  void _incelemeTaramasi(Canvas c, Inceleme i) {
    final b = oyun.incelenenBina;
    if (b == null) return;
    final renk = i.robot.renk;
    const yar = 1.25;
    final y = b.h * (.5 + .5 * math.sin(i.zaman * .05));
    final nok = <Offset>[
      for (var k = 0; k <= 48; k++)
        kam
            .izdus(
              V3(
                b.x + math.cos(k / 48 * math.pi * 2 + i.zaman * .03) * yar,
                y,
                b.z + math.sin(k / 48 * math.pi * 2 + i.zaman * .03) * yar,
              ),
            )
            .$1,
    ];
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = renk.withValues(alpha: .9);
    for (var k = 0; k < 48; k += 2) {
      c.drawLine(nok[k], nok[k + 1], p);
    }
    final r = kam.izdus(i.robot.p).$1, h = kam.izdus(V3(b.x, y, b.z)).$1;
    c.drawLine(
      r,
      h,
      Paint()
        ..strokeWidth = 1.2
        ..blendMode = BlendMode.plus
        ..color = renk.withValues(alpha: .55),
    );
  }

  /// İnceleyen robotun büyüteci.
  void _buyutec(Canvas c, Robot r) {
    final (p, d) = kam.izdus(r.p + const V3(.7, -.5, 0));
    final o = kam.olcek(d);
    final cam = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.5, o * .09)
      ..color = r.renk;
    c.drawCircle(p, o * .38, Paint()..color = r.renk.withValues(alpha: .18));
    c.drawCircle(p, o * .38, cam);
    c.drawLine(
      p + Offset(o * .27, o * .27),
      p + Offset(o * .62, o * .62),
      cam..strokeWidth = math.max(2, o * .13),
    );
  }

  /// Robotun izi: geçtiği yoldan solarak kalan ince bir şerit.
  void _iz(Canvas c, Robot r) {
    final iz = r.iz;
    if (iz.length < 3) return;
    for (var i = 1; i < iz.length; i++) {
      final a = kam.izdus(iz[i - 1]), b = kam.izdus(iz[i]);
      final t = i / iz.length;
      c.drawLine(
        a.$1,
        b.$1,
        Paint()
          ..strokeWidth = math.max(1, kam.olcek(b.$2) * .16 * t)
          ..strokeCap = StrokeCap.round
          ..blendMode = BlendMode.plus
          ..color = r.renk.withValues(alpha: .45 * t),
      );
    }
  }

  /// Test/komut sonucu: ekranın kenarlarından içe doğru renkli bir hâle.
  void _sonucIsigi(Canvas c, Size s) {
    final r = oyun.sonucRenk;
    if (r == null || oyun.sonucO <= .02) return;
    c.drawRect(
      Offset.zero & s,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(s.width / 2, s.height / 2),
          s.longestSide * .75,
          [r.withValues(alpha: 0), r.withValues(alpha: .22 * oyun.sonucO)],
          const [.55, 1],
        ),
    );
  }

  void _dalgalar(Canvas c) {
    for (final d in oyun.dalgalar) {
      final pts = [
        for (var i = 0; i <= 40; i++)
          kam
              .izdus(
                V3(
                  d.merkez.x + math.cos(i / 40 * math.pi * 2) * d.r,
                  .05,
                  d.merkez.z + math.sin(i / 40 * math.pi * 2) * d.r,
                ),
              )
              .$1,
      ];
      c.drawPoints(
        ui.PointMode.polygon,
        pts,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = d.renk.withValues(alpha: d.o.clamp(0, 1) * .9),
      );
    }
  }

  void _efektler(Canvas c) {
    final e = oyun.simdiki;
    final o = oyun.onay;
    // onay kafesi: hedef binanın çevresinde amber, nabız gibi
    if (o != null && o.bina != null) {
      final b = o.bina!;
      const w = 1.1;
      final h = b.h + 1.2;
      final nabiz = .5 + .45 * math.sin(oyun.zaman * .12);
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = const Color(0xFFFFB547).withValues(alpha: nabiz);
      Offset n(double dx, double y, double dz) =>
          kam.izdus(V3(b.x + dx, y, b.z + dz)).$1;
      for (final y in [0.0, h * .33, h * .66, h]) {
        c.drawPath(
          Path()..addPolygon([
            n(-w, y, -w),
            n(w, y, -w),
            n(w, y, w),
            n(-w, y, w),
          ], true),
          p,
        );
      }
      for (final (dx, dz) in const [(-w, -w), (w, -w), (w, w), (-w, w)]) {
        c.drawLine(n(dx, 0, dz), n(dx, h, dz), p);
      }
    }
    if (o == null && oyun.dusunuyor && e == null) _dusunce(c);
    if (e == null || o != null) return;
    final yb = oyun.bina(e.yol);
    if (yb != null && (e.tur == 'yaz' || e.tur == 'yeni') && oyun.robotVardi) {
      _iskele(c, yb, e);
    }
    final b = oyun.bina(e.yol) ?? oyun.aramaDuragi;
    if (b != null && (e.tur == 'oku' || e.tur == 'ara')) {
      // tarama halkası binanın tepesinden aşağı iner
      final y = b.h * (1 - oyun.taramaOrani);
      const w = .85;
      Offset n(double dx, double dz) => kam.izdus(V3(b.x + dx, y, b.z + dz)).$1;
      final renk = e.tur == 'ara'
          ? const Color(0xFFA78BFA)
          : const Color(0xFF62D0FF);
      final halka = Path()
        ..addPolygon([n(-w, -w), n(w, -w), n(w, w), n(-w, w)], true);
      c.drawPath(
        halka,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = renk.withValues(alpha: .25),
      );
      c.drawPath(
        halka,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = renk,
      );
      // robottan tarama halkasına ışık konisi
      final r = kam.izdus(oyun.robot.p).$1;
      c.drawPath(
        Path()..addPolygon([r, n(-w, w), n(w, w)], true),
        Paint()
          ..blendMode = BlendMode.plus
          ..color = renk.withValues(alpha: .22),
      );
      c.drawPath(
        Path()..addPolygon([r, n(-w, -w), n(w, -w)], true),
        Paint()
          ..blendMode = BlendMode.plus
          ..color = renk.withValues(alpha: .12),
      );
      _parilti(c, Offset.lerp(n(-w, w), n(w, -w), .5)!, 40, renk, .35);
    }
  }

  /// Yazarken binanın çevresinde iskele ve robottan kaynak ışını; eklenen
  /// satırlar yeşil, silinenler kırmızı kıvılcım.
  void _iskele(Canvas c, Bina b, Eylem e) {
    const w = .95;
    final h = b.h + .5;
    Offset n(double dx, double y, double dz) =>
        kam.izdus(V3(b.x + dx, y, b.z + dz)).$1;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xFFFFD38A).withValues(alpha: .55);
    for (var y = 0.0; y <= h; y += .9) {
      c.drawPath(
        Path()..addPolygon([
          n(-w, y, -w),
          n(w, y, -w),
          n(w, y, w),
          n(-w, y, w),
        ], true),
        p,
      );
    }
    for (final (dx, dz) in const [(-w, -w), (w, -w), (w, w), (-w, w)]) {
      c.drawLine(n(dx, 0, dz), n(dx, h, dz), p);
    }
    // kaynak ışını: robottan binanın üst kısmında gezinen bir noktaya
    final z = oyun.zaman;
    final nokta = V3(
      b.x + math.sin(z * .09) * .6,
      b.h * (.55 + .4 * math.sin(z * .05).abs()),
      b.z + w * .7,
    );
    final rp = kam.izdus(oyun.robot.p).$1, np = kam.izdus(nokta);
    final renk = e.eksi > e.arti
        ? const Color(0xFFFF8A80)
        : const Color(0xFFFFE4A8);
    c.drawLine(
      rp,
      np.$1,
      Paint()
        ..strokeWidth = 4
        ..blendMode = BlendMode.plus
        ..color = renk.withValues(alpha: .25),
    );
    c.drawLine(
      rp,
      np.$1,
      Paint()
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: .9),
    );
    _parilti(c, np.$1, kam.olcek(np.$2) * .9, renk, .95);
  }

  /// Düşünürken robotun çevresinde dönen düğümler ve aralarındaki bağlar.
  void _dusunce(Canvas c) {
    final r = oyun.robot;
    final z = oyun.zaman;
    final noktalar = <(Offset, double)>[];
    for (var i = 0; i < 7; i++) {
      final a = z * (.018 + i * .003) + i * 2.4;
      final yar = 1.4 + (i % 3) * .5;
      final q =
          r.p +
          V3(math.cos(a) * yar, math.sin(a * 1.3 + i) * .7, math.sin(a) * yar);
      noktalar.add(kam.izdus(q));
    }
    final bag = Paint()
      ..strokeWidth = 1
      ..blendMode = BlendMode.plus;
    for (var i = 0; i < noktalar.length; i++) {
      final j = (i + 2) % noktalar.length;
      final parla = .5 + .5 * math.sin(z * .07 + i);
      bag.color = r.renk.withValues(alpha: .18 + .3 * parla);
      c.drawLine(noktalar[i].$1, noktalar[j].$1, bag);
    }
    for (final (q, d) in noktalar) {
      _parilti(c, q, kam.olcek(d) * .45, r.renk, .8);
      c.drawCircle(
        q,
        math.max(1.2, kam.olcek(d) * .06),
        Paint()..color = Colors.white,
      );
    }
  }

  void _robot(Canvas c, Robot r, double boy) {
    final sars = r.sarsinti > 0
        ? Offset(
            math.sin(oyun.zaman * 1.7) * 6 * r.sarsinti,
            math.cos(oyun.zaman * 2.3) * 3 * r.sarsinti,
          )
        : Offset.zero;
    final (p0, d) = kam.izdus(r.p);
    final p = p0 + sars;
    final o = kam.olcek(d) * boy;
    final onay = oyun.onay != null && identical(r, oyun.robot);
    final renk = onay
        ? const Color(0xFFFFB547)
        : r.sarsinti > .3
        ? const Color(0xFFFF5A6A)
        : r.renk;
    _parilti(c, p, o * 1.7, renk, .4 + .15 * math.sin(oyun.zaman * .08));
    // kol
    final kol = kam.izdus(r.p + const V3(0, -1, 0)).$1;
    c.drawLine(
      p,
      kol,
      Paint()
        ..strokeWidth = o * .08
        ..color = const Color(0xFF8090B0),
    );
    c.drawCircle(kol, o * .1, Paint()..color = renk);
    // gövde
    c.drawCircle(p, o * .42, Paint()..color = const Color(0xFF111827));
    c.drawCircle(
      p,
      o * .42,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = o * .06
        ..color = renk,
    );
    c.drawCircle(p + Offset(0, o * .03), o * .17, Paint()..color = renk);
    // dönen halkalar
    final a = oyun.zaman * .04;
    c.save();
    c.translate(p.dx, p.dy);
    c.rotate(r.yatma * .45); // dönüşte yatar
    c.drawOval(
      Rect.fromCenter(
        center: Offset.zero,
        width: o * 1.5,
        height: o * .5 * (1 + .25 * math.sin(a)),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = o * .07
        ..color = renk.withValues(alpha: .9),
    );
    c.rotate(.5);
    c.drawOval(
      Rect.fromCenter(center: Offset.zero, width: o * 1.95, height: o * .6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = o * .035
        ..color = renk.withValues(alpha: .45),
    );
    c.restore();
    if (onay) {
      final t = (oyun.zaman * .03) % 1;
      c.drawCircle(
        p,
        o * (.8 + t * 2.4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = renk.withValues(alpha: 1 - t),
      );
    }
  }

  void _parcaciklar(Canvas c) {
    final p = Paint()..blendMode = BlendMode.plus;
    for (final q in oyun.parcaciklar) {
      final (s, d) = kam.izdus(q.p);
      p.color = q.renk.withValues(alpha: q.o.clamp(0, 1));
      c.drawCircle(s, math.max(.8, kam.olcek(d) * .07), p);
    }
  }

  void _parilti(Canvas c, Offset m, double r, Color renk, double o) {
    if (r <= 0) return;
    c.drawCircle(
      m,
      r,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(m, r, [
          renk.withValues(alpha: o.clamp(0, 1)),
          renk.withValues(alpha: 0),
        ]),
    );
  }

  @override
  bool shouldRepaint(SehirRessami old) => true;
}
