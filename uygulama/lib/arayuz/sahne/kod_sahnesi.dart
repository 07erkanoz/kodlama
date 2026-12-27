import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../dil/dil.dart';
import '../../model/is_durumu.dart';
import 'sahne.dart';

double rnd(num n) {
  final x = math.sin(n * 127.1 + 311.7) * 43758.5453;
  return x - x.floorToDouble();
}

double kis(double x, [double a = 0, double b = 1]) => x < a
    ? a
    : x > b
    ? b
    : x;
double yum(double x) {
  final k = kis(x);
  return k * k * (3 - 2 * k);
}

double ara(double a, double b, double u) => a + (b - a) * u;

/// [k] < 1 koyultur, > 1 beyaza yaklaştırır.
Color ton(Color c, double k, [double a = 1]) => k <= 1
    ? Color.from(alpha: a, red: c.r * k, green: c.g * k, blue: c.b * k)
    : Color.from(
        alpha: a,
        red: kis(c.r + (1 - c.r) * (k - 1)),
        green: kis(c.g + (1 - c.g) * (k - 1)),
        blue: kis(c.b + (1 - c.b) * (k - 1)),
      );

/// Sahnedeki canlı bir iş: ilerlemesi sıçramadan büyür, giden iş yavaşça
/// kaybolur.
class CanliIs {
  CanliIs(this.is_, this.no);
  AjanIsi is_;

  /// Sahneye giriş sırası; yeri ve biçimi buna göre seçilir.
  final int no;

  /// Aynı sohbet biten işin ardından yeniden başladıkça artar.
  int tur = 0;
  double p = 0, yas = 0;

  /// Biteli kaç saniye oldu (bitmediyse 0).
  double bitis = 0;
  bool gidiyor = false;

  Color get renk => is_.hal == IsHali.hata ? hataRengi : sahneRengi(is_.ajan);
  bool get bitti => is_.hal == IsHali.bitti;
  bool get bekliyor => is_.hal == IsHali.bekliyor;

  double _taban = 0, _beklendi = 0;

  /// Listesi olan işte biten maddeler, olmayanda atılan adımlar kadar. İki
  /// adım arasında da sahne durmaz: sıradaki adımın yarısına dek ağırca yürür.
  double hedef(double dt) {
    if (gidiyor) return 0;
    if (bitti) return 1;
    final l = is_.plan;
    final liste = l != null && l.$2 > 0;
    final t = liste
        ? .06 + .88 * l.$1 / l.$2
        : .06 + .88 * (1 - math.exp(-is_.adim / 22));
    if (t != _taban) {
      _taban = t;
      _beklendi = 0;
    }
    if (is_.suruyor) _beklendi += dt;
    final pay = liste ? .44 / l.$2 : .03;
    return math.min(.95, t + pay * (1 - math.exp(-_beklendi / 45)));
  }

  void ilerle(double dt) {
    yas += dt;
    bitis = bitti && p > .999 ? bitis + dt : 0;
    final h = hedef(dt);
    // Ekran açılınca o ana kadarki iş çabucak kurulur, sonrası sakin büyür.
    if (h > p) {
      p = math.min(h, p + dt * (yas < 3 ? .30 : (bitti ? .16 : .06)));
    } else if (gidiyor) {
      p = math.max(0, p - dt * .9);
    }
  }
}

/// Tamamı kodla çizilen sahnelerin ortak yanı: canlı işler, yakınlaşma,
/// yönetenin gönderdiği iş, ad kutuları.
abstract class KodSahnesi extends SahneOyunu {
  final isler = <CanliIs>[];

  /// Sahneden çıkmakta olanlar dışındakiler: dizilim bunlara göre kurulur.
  List<CanliIs> get kalanlar => [
    for (final x in isler)
      if (!x.gidiyor) x,
  ];
  CanliIs? sef;
  int _sira = 0;

  /// Yönetenin son iş verdiği (ya da rapor aldığı) ajan ve ne zaman.
  CanliIs? sozlu;
  double sozAni = -99;
  bool sozGeri = false;
  IsSozu? _soz;

  @override
  int get bosAra => 60000;

  @override
  void ver(IsTablosu t) {
    super.ver(t);
    final s = t.sef;
    final yeni = {for (final x in t.isler) x.kimlik: x};
    for (final c in [...isler, ?sef]) {
      final x = yeni.remove(c.is_.kimlik);
      if (x == null) {
        c.gidiyor = true;
        continue;
      }
      if (c.bitti && x.suruyor) {
        c
          ..tur += 1
          ..p = 0
          ..yas = 3;
      }
      c
        ..gidiyor = false
        ..is_ = x;
    }
    for (final x in t.isler) {
      if (yeni.containsKey(x.kimlik)) isler.add(CanliIs(x, _sira++));
    }
    // Yönetenin yeri ayrı.
    if (sef != null && sef!.is_.kimlik != s?.kimlik) {
      if (!sef!.gidiyor) isler.add(sef!);
      sef = null;
    }
    if (s != null && sef == null) {
      final i = isler.indexWhere((c) => c.is_.kimlik == s.kimlik);
      sef = isler.removeAt(i);
    }
    final z = t.soz;
    if (z != null && !identical(z, _soz)) {
      _soz = z;
      final k = isler
          .where((c) => c.is_.kimlik == z.kime || c.is_.kimlik == z.kimden)
          .firstOrNull;
      if (k != null &&
          DateTime.now().difference(z.an) < const Duration(seconds: 8)) {
        sozlu = k;
        sozAni = zaman;
        sozGeri = k.is_.kimlik == z.kimden;
      }
    }
  }

  @override
  void ilerle(double dt, Size boyut) {
    zaman += dt;
    for (final c in isler) {
      c.ilerle(dt);
    }
    sef?.ilerle(dt);
    isler.removeWhere((c) => c.gidiyor && c.p <= 0);
    // Yönettiği belli olsun: söz geçmese de ara ara işe uğrar.
    if (sef != null && zaman - sozAni > 6) {
      final l = [
        for (final c in isler)
          if (c.is_.suruyor && c.is_.ana == sef!.is_.kimlik) c,
      ];
      if (l.isNotEmpty) {
        sozlu = l[(rnd(zaman.floor()) * l.length).floor()];
        sozAni = zaman;
        sozGeri = false;
      }
    }
    if (!isler.contains(sozlu)) sozlu = null;
    adim(dt, boyut);
    _kameraYurut(dt, boyut);
  }

  void adim(double dt, Size boyut);
  void sahneCiz(Canvas c, Size boyut);

  // --- yakınlaşma

  double _olcek = 1, _elle = 0;
  Offset _kay = Offset.zero;
  double get olcek => _olcek;
  Offset get kay => _kay;

  /// Dokunulan işin yeri: kamera oraya yaklaşır.
  Rect? alan(CanliIs c);

  void _kameraYurut(double dt, Size b) {
    if (_elle > 0) {
      _elle -= dt;
      if (_elle > 0) return;
    }
    var o = 1.0;
    var k = Offset.zero;
    final c = secili == null
        ? null
        : isler.where((x) => x.is_.kimlik == secili).firstOrNull;
    final r = c == null ? null : alan(c);
    if (r != null) {
      o = kis(
        math.min(b.width / (r.width * 1.5), b.height / (r.height * 1.6)),
        1.12,
        1.7,
      );
      k = _sinirla((b.center(Offset.zero) - r.center) * o, o, b);
    }
    final v = 1 - math.exp(-dt * 3);
    _olcek += (o - _olcek) * v;
    _kay += (k - _kay) * v;
  }

  static Offset _sinirla(Offset k, double o, Size b) {
    final x = b.width * (o - 1) / 2, y = b.height * (o - 1) / 2;
    return Offset(k.dx.clamp(-x, x), k.dy.clamp(-y, y));
  }

  @override
  void surukle(Offset d, double olcek, Offset nokta, Size boyut) {
    _elle = 60;
    final m = boyut.center(Offset.zero);
    final once = (nokta - m - _kay) / _olcek;
    _olcek = (_olcek * olcek).clamp(1.0, 3.0);
    _kay = _sinirla(nokta - m - once * _olcek + d, _olcek, boyut);
  }

  @override
  void birak() => _elle = 6;

  Offset ekran(Offset p, Size b) {
    final m = b.center(Offset.zero);
    return (p - m) * _olcek + m + _kay;
  }

  Rect _ekranR(Rect r, Size b) =>
      Rect.fromPoints(ekran(r.topLeft, b), ekran(r.bottomRight, b));

  // --- çizim

  final _kutular = <(CanliIs, Rect)>[];

  @override
  void ciz(Canvas canvas, Size boyut) {
    canvas.save();
    final m = boyut.center(Offset.zero);
    canvas.translate(m.dx + _kay.dx, m.dy + _kay.dy);
    canvas.scale(_olcek);
    canvas.translate(-m.dx, -m.dy);
    sahneCiz(canvas, boyut);
    canvas.restore();
    _kutular.clear();
    if (etiketler) etiketleriCiz(canvas, boyut);
  }

  void etiketleriCiz(Canvas c, Size boyut);

  /// Ad kutusu: renkli nokta, işin adı, projesi ve durumu. [kisa]: yalnız ad.
  void kutu(
    Canvas c,
    Size b,
    CanliIs x,
    Offset orta, {
    bool kisa = false,
    double en = 210,
  }) {
    if (x.gidiyor) return;
    final hal = x.is_.hal;
    final bek = hal == IsHali.bekliyor, hata = hal == IsHali.hata;
    final renk = bek ? bekleyenRenk : x.renk;
    final ust = yazi(
      x.is_.baslik,
      const TextStyle(
        color: Colors.white,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      en: en - 32,
    );
    final alt = kisa
        ? null
        : yazi(
            '${x.is_.proje} · ${identical(x, sef) && x.is_.suruyor ? tx('yönetiyor') : halAdi(hal)}',
            TextStyle(
              color: bek
                  ? const Color(0xFFFFCF7A)
                  : hata
                  ? const Color(0xFFFFA0A0)
                  : const Color(0xB3FFFFFF),
              fontSize: 11.5,
            ),
            en: en - 18,
          );
    final g = math.max(ust.width + 14, alt?.width ?? 0) + 20;
    final y = kisa ? 26.0 : 40.0;
    final r = Rect.fromCenter(
      center: Offset(
        orta.dx.clamp(g / 2 + 4, math.max(g / 2 + 4, b.width - g / 2 - 4)),
        orta.dy.clamp(y / 2 + 4, math.max(y / 2 + 4, b.height - y / 2 - 4)),
      ),
      width: g,
      height: y,
    );
    final k = RRect.fromRectAndRadius(r, Radius.circular(kisa ? 9 : 11));
    c.drawRRect(
      k,
      Paint()..color = bek ? const Color(0xC73C2804) : const Color(0x9E0C0D12),
    );
    if (bek || hata || x.is_.kimlik == secili) {
      c.drawRRect(
        k,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..color = bek || hata ? renk : Colors.white70,
      );
    }
    c.drawCircle(
      Offset(r.left + 13, r.top + (kisa ? 13 : 12.5)),
      4,
      Paint()..color = renk,
    );
    ust.paint(
      c,
      Offset(r.left + 23, r.top + (kisa ? 13 : 12.5) - ust.height / 2),
    );
    alt?.paint(c, Offset(r.left + 10, r.top + 29.5 - alt.height / 2));
    _kutular.add((x, r));
  }

  @override
  List<IsYeri> yerler(Size boyut) => [
    for (final c in [...isler, ?sef])
      if (!c.gidiyor)
        if (alan(c) case final r?)
          IsYeri(c.is_, _ekranR(r, boyut).bottomCenter, _ekranR(r, boyut)),
    for (final (c, r) in _kutular) IsYeri(c.is_, r.center, r.inflate(4)),
  ];

  // --- ışık

  /// Yumuşak ışık lekesi.
  static void isik(Canvas c, Offset n, double r, Color ic, [Color? dis]) {
    if (r <= 0) return;
    c.drawCircle(
      n,
      r,
      Paint()
        ..shader = ui.Gradient.radial(n, r, [
          ic,
          (dis ?? ic).withValues(alpha: 0),
        ]),
    );
  }
}
