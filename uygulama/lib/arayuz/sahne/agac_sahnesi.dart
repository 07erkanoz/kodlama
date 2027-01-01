import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../model/is_durumu.dart';
import 'kod_sahnesi.dart';
import 'sahne.dart';

part 'agac_doku.dart';
part 'agac_yasam.dart';

/// Yaşayan ağaç: her proje bir ağaç, her ajan kendi dalını büyüten kuş. İş
/// ilerledikçe dal uzar, yapraklanır; bitince ajanın renginde çiçek açar.
/// Yöneten ajan gövdedir: verdiği iş gövdeden dala ışık olarak yürür.
class AgacOyunu extends KodSahnesi {
  AgacOyunu._(this._kabukDoku);
  static Future<AgacOyunu> yukle() async => AgacOyunu._(await _Kabuk.yukle());

  final _Kabuk _kabukDoku;
  final _toprak = _toprakYap();
  final _agaclar = <_Agac>[];
  final _dallar = <CanliIs, _Dal>{};
  final _dusen = <_Dusen>[];
  final _atlas = _Atlas();
  ui.Image? _arka;
  Size _arkaBoy = Size.zero;
  double _arkaZemin = 0, _zemin = 0, _ruzgar = 0;
  int _duzen = 0;

  final _kelebekler = <_Kelebek>[];
  final _parlak = <_Parlak>[];
  int _kelebekSira = 0;
  double _kusBoy = 20, _saat = 18, _arkaSaat = -1;
  _Hava _hava = _Hava(18);

  /// Denemede günün saati elle verilir.
  static double? sabitSaat;

  @override
  void dispose() {
    _arka?.dispose();
    _atlas.dispose();
    _kabukDoku.dispose();
    _toprak.dispose();
    super.dispose();
  }

  // --- dizilim

  String _anahtar(CanliIs c) =>
      sef != null && c.is_.ana == sef!.is_.kimlik ? '#sef' : c.is_.projeKimligi;

  void _diz(Size b) {
    for (final c in isler) {
      final d = _dallar[c];
      if (d == null || d.tur != c.tur) {
        _dallar[c] = _Dal(c, c.tur)..v = d?.v ?? 0;
      }
    }
    _dallar.removeWhere((c, _) => !isler.contains(c));
    final grup = <String, List<_Dal>>{if (sef != null) '#sef': []};
    for (final c in isler) {
      final k = _anahtar(c);
      // Dörtten çok proje varsa sonrakiler son ağaca konar.
      final a = grup.containsKey(k) || grup.length < 4 ? k : grup.keys.last;
      (grup[a] ??= []).add(_dallar[c]!);
    }
    if (grup.isEmpty) grup['#bos'] = [];
    _agaclar.removeWhere((a) => !grup.containsKey(a.ad));
    for (final MapEntry(key: ad, value: l) in grup.entries) {
      var a = _agaclar.where((a) => a.ad == ad).firstOrNull;
      if (a == null) _agaclar.add(a = _Agac(ad, _agaclar.length));
      a.dallar = l;
      final m = l.length;
      // Komşu dallar art arda gelen işler olmasın.
      final sira = [for (var i = 0; i < m; i++) i]
        ..sort((x, y) => _yer(l[x]).compareTo(_yer(l[y])));
      final acik = m <= 2 ? .5 : (m == 3 ? .8 : 1.0);
      for (final (i, x) in sira.indexed) {
        final d = l[x];
        d
          ..vH = m == 1 ? 0 : (i / (m - 1) * 2 - 1) * acik
          ..bag = m <= 2 ? 7 : 4 + ((x * 3) % 4)
          ..boyH = m == 1 ? .52 : .50 - .05 * (i / (m - 1) * 2 - 1).abs()
          ..kalH = m == 1 ? 1.02 : .62;
        if (d.boy == 0) {
          d
            ..v = d.vH
            ..boy = d.boyH
            ..kal = d.kalH;
        }
      }
      // Yapraklar toplamda sınırlı: kalabalıkta seyrek ama daha iri.
      a.kal = sef != null && ad == '#sef' ? .074 : (m == 1 ? .070 : .068);
      a.govBoy = m <= 1 ? .31 : .30;
    }
    final toplam = isler.length;
    for (final d in _dallar.values) {
      d.seyrek = toplam <= 3
          ? 1
          : toplam <= 6
          ? 2
          : 3;
    }
    final n = _agaclar.length, en = b.width / n;
    for (final (k, a) in _agaclar.indexed) {
      final (x0, x1, y0) = a.olc();
      const pay = .055;
      final ust = ustPay + 8;
      final h = math.min(
        math.min((en - 16) / (x1 - x0 + 2 * pay), (_zemin - ust) / (-y0 + pay)),
        1.5 * math.min(b.height * .72, b.width * (n == 1 ? 1.02 : .66)),
      );
      a
        ..alH = h
        ..xH = en * (k + .5) - (x0 + x1) / 2 * h
        ..orta = en * (k + .5)
        ..en = en;
      if (a.al == 0) {
        a
          ..al = zaman < 1 ? h : h * .25
          ..x = a.xH;
      }
    }
  }

  static int _yer(_Dal d) => const [0, 4, 2, 1, 3, 6, 5][d.c.no % 7];

  // --- zaman

  @override
  void adim(double dt, Size b) {
    final sat = etiketler ? _etiketDuzeni(b).$2 : 0;
    final kisa = b.height < 560;
    _zemin = math.min(
      b.height * .82,
      b.height - altPay - sat * (kisa ? 30 : 46) - (kisa ? 12 : 26),
    );
    final an = DateTime.now();
    _saat = sabitSaat ?? an.hour + (an.minute ~/ 6) / 10;
    final d = Object.hash(
      b,
      _zemin,
      ustPay,
      Object.hashAll([
        for (final c in isler) Object.hash(c, c.tur, _anahtar(c)),
      ]),
      sef,
    );
    if (d != _duzen) {
      _duzen = d;
      _diz(b);
    }
    _ruzgar =
        math.sin(zaman * .7) * .5 +
        math.sin(zaman * 1.9) * .25 +
        math.sin(zaman * .23) * .5;
    final v = 1 - math.exp(-dt * 1.6);
    for (final a in _agaclar) {
      a
        ..x += (a.xH - a.x) * v
        // Genç ağaç yakından görünür; büyüdükçe tam ölçüsüne iner.
        ..al += (a.alH * (1 + 1.1 * (1 - a.gel)) - a.al) * v;
      a.kur(_zemin + 4, _ruzgar);
      for (final d in a.dallar) {
        d
          ..v += (d.vH - d.v) * v
          ..boy += (d.boyH - d.boy) * v
          ..kal += (d.kalH - d.kal) * v;
        d.kur(a, zaman, _ruzgar);
        _olayBak(d, a);
        _kusYurut(d, a, dt);
      }
    }
    _kusBoy = _agaclar.isEmpty ? 20 : _agaclar.first.al * .052;
    _yasamYurut(dt, b);
    _dusur(dt, b);
  }

  void _dusur(double dt, Size b) {
    if (_dallar.isNotEmpty && rnd((zaman * 60).floor()) < dt * 2.4) {
      final l = _dallar.values.toList();
      final d = l[(rnd((zaman * 7).floor()) * l.length).floor()];
      final i = (rnd((zaman * 13).floor()) * d.n).floor();
      if (d.der[i] > 0 && d.u[i] > .5) {
        _dusen.add(
          _Dusen(
            d.x1[i],
            d.y1[i],
            d.c.bitti
                ? _Atlas.cicek(d.c)
                : (d.c.is_.hal == IsHali.hata
                      ? _Atlas.guz + (rnd(zaman) * 2).floor()
                      : 4 + (rnd(zaman) * 2).floor()),
            d.f[i],
            _zemin + rnd(zaman * 3) * b.height * .08,
          ),
        );
      }
    }
    for (final k in _dusen) {
      k.t += dt;
      if (k.y < k.zemin) {
        k
          ..y += (24 + 10 * math.sin(k.t * 3 + k.f)) * dt * b.height / 700
          ..x += (18 * math.sin(k.t * 2 + k.f) + 10 * _ruzgar) * dt;
      } else {
        k.yerde += dt;
      }
    }
    _dusen.removeWhere((k) => k.yerde > 3);
  }

  void _kusYurut(_Dal d, _Agac a, double dt) {
    final k = d.kus, b = a.al * .052, hal = d.c.is_.hal;
    final duran = !d.c.is_.suruyor && !d.c.bitti;
    if (duran) {
      // İzin beklerken ana dalda durur.
      k
        ..gorev = 0
        ..dal = 4
        ..son = 1e9;
    } else if (zaman > k.son || k.son > 1e8 || d.u[k.dal] <= .05) {
      final l = [
        for (var i = 0; i < d.n; i++)
          if (d.u[i] > .75 && d.der[i] > 0 && d.der[i] < 3) i,
      ];
      k
        ..dal = l.isEmpty
            ? d.uc
            : l[(rnd(zaman * 3 + d.c.no) * l.length).floor()]
        ..son =
            zaman +
            (hal == IsHali.dusunuyor ? 6 : 2.2) +
            2 * rnd(zaman + d.c.no);
    }
    if (d.c.bitti) k.gorev = 0;
    var hx = d.x1[k.dal], hy = d.y1[k.dal] - b * .36;
    final cicek = k.cicek;
    if (k.gorev == 1 && cicek != null) {
      hx = cicek.x - k.yon * b * .5;
      hy = cicek.y - b * .36;
    } else if (k.gorev == 2) {
      hx = d.x1[d.uc];
      hy = d.y1[d.uc] - b * .36;
    } else if (k.gorev == 3) {
      final w = zaman * 1.25 + d.c.no;
      hx = a.orta + math.cos(w) * math.min(a.al * .5, a.en * .44);
      hy =
          math.max(ustPay + b * 1.5, _zemin - a.al * .98) +
          math.sin(w * 2) * a.al * .05;
      if (zaman > k.gorevSonu) k.gorev = 0;
    }
    if (k.x.isNaN) {
      k
        ..x = hx - 60
        ..y = hy - 60;
    }
    final dx = hx - k.x, dy = hy - k.y, l = math.sqrt(dx * dx + dy * dy);
    final ucuyor = l > b * .4 || k.gorev == 3;
    if (!ucuyor && k.gorev == 1) {
      // Çiçeği eker, bir yaprak alıp dala döner.
      if (k.konus == 0) {
        k.konus = zaman;
        cicek!.dogum = math.min(cicek.dogum, zaman);
        _parla(cicek.x, cicek.y - 6);
      } else if (zaman > k.konus + .9) {
        k
          ..konus = 0
          ..gorev = 2;
      }
    } else if (!ucuyor && k.gorev == 2) {
      _parla(k.x, k.y);
      k
        ..gorev = 0
        ..dal = d.uc
        ..son = zaman + 2;
    }
    final v = math.min(l, (ucuyor ? 60 + l * 2.6 : l * 9) * dt);
    if (l > .1) {
      k
        ..x += dx / l * v
        ..y += dy / l * v - (ucuyor ? math.sin(zaman * 9) * .5 : 0);
      if (dx.abs() > 3) k.yon = dx.sign;
    }
    k.uc += ((ucuyor ? 1 : 0) - k.uc) * (1 - math.exp(-dt * 10));
  }

  @override
  Rect? alan(CanliIs c) {
    if (identical(c, sef)) {
      final a = _agaclar.where((a) => a.ad == '#sef').firstOrNull;
      if (a == null || a.al == 0) return null;
      final g = a.al * .06;
      return Rect.fromLTRB(a.x - g, _zemin - a.al * .28, a.x + g, _zemin + 4);
    }
    return _dallar[c]?.kutu;
  }

  // --- çizim

  @override
  void sahneCiz(Canvas c, Size b) {
    _manzara(b);
    c.drawImageRect(
      _arka!,
      Offset.zero & Size(_arka!.width + 0.0, _arka!.height + 0.0),
      Offset.zero & b,
      Paint()..filterQuality = FilterQuality.low,
    );
    _gokCiz(c, b);
    for (final a in _agaclar) {
      c.save();
      c.translate(a.x - a.al * .05, _zemin + 5);
      c.scale(a.al * .52, a.al * .07);
      KodSahnesi.isik(c, Offset.zero, 1, const Color(0x8C040A0C));
      c.restore();
    }
    final gun = ColorFilter.mode(_hava.gun, BlendMode.modulate);
    for (final a in _agaclar) {
      final g = a.al * (.34 + .36 * a.gel);
      c.drawImageRect(
        _toprak,
        const Rect.fromLTWH(0, 0, 640, 200),
        Rect.fromCenter(
          center: Offset(a.x, _zemin + 7),
          width: g,
          height: g * .29,
        ),
        Paint()
          ..filterQuality = FilterQuality.medium
          ..colorFilter = gun,
      );
    }
    // Arkadaki yapraklar, dallar, öndeki yapraklar.
    _yapraklar(c, false);
    for (final a in _agaclar) {
      a.ciz(_kabukDoku, _hava.gun);
      for (final d in a.dallar.reversed) {
        d.ciz(c, a, _kabukDoku, _hava.gun);
      }
      if (a.ad == '#sef') _tunek(a);
      _kabukDoku.bas(c, _hava.gun);
      _filiz(c, a);
    }
    _otCiz(c, b);
    _cicekCiz(c);
    _yapraklar(c, true);
    for (final a in _agaclar) {
      _verilenIs(c, a);
      if (a.ad == '#sef') _baykusCiz(c, a);
      for (final d in a.dallar) {
        _kusCiz(c, d, a.al * .052);
      }
    }
    _kelebekCiz(c, kis(b.shortestSide * .021, 9, 15));
    _yagmurCiz(c, b);
    _ufaklar(c, b);
  }

  void _uyari(Canvas c, Offset n, double r, CanliIs x) {
    final g = .5 + .5 * math.sin(zaman * 3.4);
    KodSahnesi.isik(
      c,
      n,
      r,
      (x.bekliyor ? const Color(0xFFFFBE3C) : hataRengi).withValues(
        alpha: .45 + .4 * g,
      ),
    );
  }

  void _yapraklar(Canvas c, bool on) {
    _atlas.basla();
    for (final a in _agaclar) {
      final b = a.al * .066 * (a.dallar.length == 1 ? .82 : 1);
      for (final d in a.dallar) {
        final p = d.c.p, ac = kis(d.c.bitis / 2.2);
        final iri = b * const [1, 1, 1.22, 1.42][d.seyrek];
        // Uzayan her dalın ucunda taze bir sürgün.
        if (on) {
          for (final (bas, m) in d.zincir) {
            if (d.u[bas] < .3) continue;
            final uc = d.der[bas] == 3;
            if (uc && bas % d.seyrek != 0) continue;
            var q = bas;
            while (q + 1 < bas + m && d.u[q + 1] > .05) {
              q++;
            }
            final kuru = d.c.is_.hal == IsHali.hata;
            for (final s in uc ? const [.1] : const [-.55, .5]) {
              _atlas.ekle(
                kuru ? _Atlas.guz : 6 + (s > 0 ? 5 : 0),
                d.x1[q],
                d.y1[q],
                iri * .95 * yum(d.u[bas] * 1.4),
                d.yon[q] + s + .12 * math.sin(zaman * 2 + d.f[q] + s),
                .08,
              );
            }
          }
        }
        for (var i = on ? 0 : 1; i < d.yn; i += 2 * d.seyrek) {
          final o = (p - d.yd[i]) / .07;
          if (o <= 0) continue;
          final q = d.yq[i], u = d.yu[i];
          final x = d.x0[q] + (d.x1[q] - d.x0[q]) * u;
          final y = d.y0[q] + (d.y1[q] - d.y0[q]) * u;
          final ci = d.yci[i];
          final cicek = ci < .10 + .30 * yum((ac - ci * .5) * 2);
          final e = 1 - kis(o);
          final buyuk = iri * d.yb[i] * (1 - e * e * e) * (cicek ? .80 : 1);
          final aci =
              d.yon[q] +
              d.ya[i] +
              .22 * math.cos(d.yon[q]) +
              .22 *
                  math.sin(zaman * 2.1 + d.yf[i] + x * .01) *
                  (1 + _ruzgar.abs());
          _atlas.ekle(
            cicek
                ? _Atlas.cicek(d.c)
                : d.c.is_.hal == IsHali.hata && ci < .8
                ? _Atlas.guz + d.yren[i] % 2
                : d.yren[i] + 4 * _isikli(d, x, y, on, d.yf[i]),
            x,
            y,
            buyuk,
            aci,
            cicek ? .5 : .08,
          );
        }
      }
    }
    _atlas.bas(c, _hava.gun);
  }

  /// Tacın güneş gören yanı açık, içi ve altı koyu: 0, 1, 2.
  int _isikli(_Dal d, double x, double y, bool on, double f) {
    final r = d.kutu;
    if (r == null || r.width < 1) return 1;
    final u = (x - r.left) / r.width - .5, v = .5 - (y - r.top) / r.height;
    final l = u * .8 + v * 1.0 + (on ? .22 : -.42) + (f - 3.14) * .07;
    return l > .34
        ? 2
        : l > -.22
        ? 1
        : 0;
  }

  /// Yeni başlayan işin gövdesinin ucunda iki filiz yaprağı.
  void _filiz(Canvas c, _Agac a) {
    final o = 1 - kis(a.gel * 2.2);
    if (o <= 0) return;
    final b = a.al * .07 * o;
    _atlas.basla();
    for (final y in const [-.75, -2.4]) {
      _atlas.ekle(
        8,
        a.gx[8],
        a.gy[8],
        b,
        y + .08 * math.sin(zaman * 2 + y),
        .06,
      );
    }
    _atlas.bas(c);
  }

  void _verilenIs(Canvas c, _Agac a) {
    final s = sozlu, u = (zaman - sozAni) / 2.2;
    if (a.ad != '#sef' || s == null || u > 1.15) return;
    final d = _dallar[s];
    if (d == null || !a.dallar.contains(d)) return;
    // Gövde boyunca daldan dala: bağlandığı yere kadar gövde, sonra dal.
    final n = d.bag + 1;
    var m = 0;
    while (m < 5 && d.u[m] > .5) {
      m++;
    }
    for (var k = 0; k < 10; k++) {
      var v = u - k * .018;
      if (sozGeri) v = 1 - v;
      if (v < 0 || v >= 1) continue;
      final t = v * (n + m), i = t.floor(), f = t - i;
      final p = i < n
          ? Offset(ara(a.gx[i], a.gx[i + 1], f), ara(a.gy[i], a.gy[i + 1], f))
          : Offset(
              ara(d.x0[i - n], d.x1[i - n], f),
              ara(d.y0[i - n], d.y1[i - n], f),
            );
      KodSahnesi.isik(
        c,
        p,
        a.al * .035 * (1 - k / 12),
        ton(s.renk, 1.7, .9),
        s.renk,
      );
    }
  }

  void _ufaklar(Canvas c, Size b) {
    _atlas.basla();
    for (final p in _parlak) {
      for (var i = 0; i < 9; i++) {
        final a = i * .698 + p.x, r = 26 * math.sqrt(p.t);
        _atlas.ekle(
          _Atlas.bocek,
          p.x + math.cos(a) * r,
          p.y + math.sin(a) * r * .8 + 14 * p.t * p.t,
          11 * (1 - p.t / 1.1),
          0,
          .5,
        );
      }
    }
    for (final k in _dusen) {
      _atlas.ekle(
        k.resim,
        k.x,
        k.y,
        13 * (1 - kis(k.yerde / 3)),
        k.f + (k.yerde > 0 ? 0 : k.t * 1.6),
        .5,
      );
    }
    for (var i = 0; i < 16; i++) {
      final a =
          math.max(0.0, math.sin(zaman * 1.3 + i * 2.4)) *
          kis(_hava.yildiz * 1.8);
      _atlas.ekle(
        _Atlas.bocek,
        (rnd(i) + .03 * math.sin(zaman * .4 + i * 3)) * b.width,
        b.height * (.70 + .22 * rnd(i + 40)) + 9 * math.sin(zaman * .8 + i),
        15 * a,
        0,
        .5,
      );
    }
    _atlas.bas(c);
  }

  // --- kuş

  static final _kusYol = _kusYollari();
  static final _boyalar = <int, List<Paint>>{};

  static Map<String, Path> _kusYollari() => {
    'kuyruk': Path()
      ..moveTo(-14, 2)
      ..lineTo(-40, 3)
      ..lineTo(-37, 10)
      ..lineTo(-12, 9)
      ..close(),
    'arka': Path()
      ..moveTo(8, 0)
      ..quadraticBezierTo(-4, 30, -24, 34)
      ..quadraticBezierTo(-16, 12, -10, 0)
      ..close(),
    'govde': Path()
      ..moveTo(-18, 4)
      ..quadraticBezierTo(-8, -14, 9, -13)
      ..quadraticBezierTo(24, -13, 22, 1)
      ..quadraticBezierTo(12, 19, -6, 13)
      ..quadraticBezierTo(-14, 11, -18, 4)
      ..close(),
    'karin': Path()
      ..moveTo(20, 2)
      ..quadraticBezierTo(11, 17, -4, 12.5)
      ..quadraticBezierTo(8, 9, 20, 2)
      ..close(),
    'gaga': Path()
      ..moveTo(26, -13)
      ..lineTo(36, -9.5)
      ..lineTo(26, -7)
      ..close(),
    'kanat': Path()
      ..moveTo(9, 0)
      ..quadraticBezierTo(-2, 34, -26, 40)
      ..quadraticBezierTo(-16, 14, -11, 0)
      ..close(),
    'kapali': Path()
      ..moveTo(8, -2)
      ..quadraticBezierTo(-4, 13, -25, 10)
      ..quadraticBezierTo(-14, -3, 8, -2)
      ..close(),
  };

  static List<Paint> _boya(Color r) => _boyalar[r.toARGB32()] ??= [
    Paint()..color = ton(r, .62),
    Paint()..color = ton(r, .55),
    Paint()
      ..shader = ui.Gradient.linear(const Offset(0, -14), const Offset(0, 16), [
        ton(r, 1.28),
        ton(r, .66),
      ]),
    Paint()
      ..shader = ui.Gradient.linear(const Offset(0, -24), Offset.zero, [
        ton(r, 1.45),
        r,
      ]),
    Paint()..color = ton(r, .9),
    Paint()..color = ton(r, .72),
  ];

  void _kusCiz(Canvas c, _Dal d, double b) {
    final k = d.kus, no = d.c.no, hal = d.c.is_.hal;
    final n = Offset(k.x, k.y);
    if (d.c.gidiyor) return;
    if (hal == IsHali.bekliyor || hal == IsHali.hata) {
      _uyari(c, n, b * 2.6, d.c);
    }
    final p = _boya(d.c.renk);
    final duruyor = k.uc < .1;
    final yuk = k.gorev == 2;
    final gagala = hal == IsHali.calisiyor && math.sin(zaman * .9 + no) > .5
        ? .35 * math.sin(zaman * 9).abs()
        : 0;
    final cirp = k.uc * math.sin(zaman * 26 + no);
    c.save();
    c.translate(k.x, k.y);
    c.scale(k.yon * b / 40, b / 40);
    c.rotate(
      -.25 * k.uc + (duruyor ? .10 * math.sin(zaman * 2.4 + no) + gagala : 0),
    );
    c.drawPath(_kusYol['kuyruk']!, p[0]);
    if (!duruyor) {
      c.save();
      c.translate(-2, -4);
      c.scale(1, -cirp);
      c.drawPath(_kusYol['arka']!, p[1]);
      c.restore();
    }
    c.drawPath(_kusYol['govde']!, p[2]);
    c.drawPath(_kusYol['karin']!, Paint()..color = const Color(0xD9FFF0DC));
    c.drawCircle(const Offset(17, -11), 10.5, p[3]);
    if (yuk) {
      c.save();
      c.translate(33, -8);
      c.rotate(.7);
      c.scale(.62);
      c.translate(16, 0);
      _yaprakCiz(c, const Color(0xFF86B84E));
      c.restore();
    }
    c.drawPath(_kusYol['gaga']!, Paint()..color = const Color(0xFFFFC04D));
    c.drawCircle(
      const Offset(20.5, -13),
      2.5,
      Paint()..color = const Color(0xFF14141C),
    );
    c.drawCircle(const Offset(21.3, -13.9), .9, Paint()..color = Colors.white);
    c.translate(-1, -3);
    if (duruyor) {
      c.drawPath(_kusYol['kapali']!, p[5]);
    } else {
      c.scale(1, -cirp);
      c.drawPath(_kusYol['kanat']!, p[4]);
    }
    c.restore();
    if (hal == IsHali.bitti && duruyor && (zaman + no * 3) % 9 < 5) {
      for (var i = 0; i < 2; i++) {
        final u = (zaman * .42 + i * .5) % 1;
        final m =
            n +
            Offset(
              k.yon * b * (.9 + .7 * u) + math.sin(u * 9) * b * .12,
              -b * (.7 + 1.5 * u),
            );
        final r = b * .15,
            bo = Paint()
              ..color = Colors.white.withValues(
                alpha: math.sin(u * math.pi) * .9,
              )
              ..strokeWidth = b * .055;
        c.drawOval(Rect.fromCenter(center: m, width: r * 1.5, height: r), bo);
        c.drawLine(m + Offset(r * .7, 0), m + Offset(r * .7, -r * 3), bo);
        c.drawLine(
          m + Offset(r * .7, -r * 3),
          m + Offset(r * 1.7, -r * 2.2),
          bo,
        );
      }
    }
    if (hal == IsHali.dusunuyor && duruyor) {
      for (var i = 0; i < 3; i++) {
        final u = .5 + .5 * math.sin(zaman * 4 - i * .9);
        c.drawCircle(
          n + Offset((i - 1) * b * .32, -b * (1.05 + .12 * u)),
          b * .10,
          Paint()..color = Colors.white.withValues(alpha: .45 + .5 * u),
        );
      }
    }
  }

  // --- adlar

  /// Adlar ağacın altında, çimde: sütun ve satır sayısı.
  (int, int) _etiketDuzeni(Size b) {
    final kisa = b.height < 560;
    final n = _agaclar.isEmpty ? 1 : _agaclar.length;
    final g = kisa ? 124.0 : 152.0;
    final sutun = math.max(1, ((b.width / n - 8) / g).floor());
    var sat = 0;
    for (final a in _agaclar) {
      final m = a.dallar.length + (a.ad == '#sef' ? 1 : 0);
      sat = math.max(sat, (m / sutun).ceil());
    }
    return (sutun, sat);
  }

  @override
  void etiketleriCiz(Canvas c, Size b) {
    final kisa = b.height < 560;
    final (sutun, sat) = _etiketDuzeni(b);
    final yk = kisa ? 30.0 : 46.0;
    final y0 = math.min(
      _zemin + (kisa ? 26 : 40),
      b.height - altPay - 8 - sat * yk + yk / 2,
    );
    for (final a in _agaclar) {
      final l = [
        if (a.ad == '#sef') ?sef,
        ...([
          ...a.dallar,
        ]..sort((x, y) => x.vH.compareTo(y.vH))).map((d) => d.c),
      ];
      final s = math.min(sutun, l.length);
      if (s == 0) continue;
      final g = math.min(a.en / s, kisa ? 132.0 : 190.0);
      for (final (i, x) in l.indexed) {
        final r = i ~/ s, m = math.min(s, l.length - r * s);
        kutu(
          c,
          b,
          x,
          Offset(a.orta + (i % s - (m - 1) / 2) * g, y0 + r * yk),
          kisa: kisa,
          en: g - 4,
        );
      }
    }
    _balonlar(c, b);
  }

  // --- manzara (bir kez çizilir, resim olarak durur)

  void _manzara(Size b) {
    if (_arka != null &&
        _arkaBoy == b &&
        _arkaZemin == _zemin &&
        _arkaSaat == _saat) {
      return;
    }
    _arkaSaat = _saat;
    _hava = _Hava(_saat);
    _arka?.dispose();
    _arkaBoy = b;
    _arkaZemin = _zemin;
    final dpr = math.min(
      1.6,
      ui.PlatformDispatcher.instance.implicitView?.devicePixelRatio ?? 1,
    );
    final kayit = ui.PictureRecorder();
    final c = Canvas(kayit)..scale(dpr);
    _manzaraCiz(c, b.width, b.height, _zemin, _hava);
    final p = kayit.endRecording();
    _arka = p.toImageSync((b.width * dpr).ceil(), (b.height * dpr).ceil());
    p.dispose();
  }

  static void _manzaraCiz(Canvas c, double w, double h, double zem, _Hava hv) {
    final r = hv.renk;
    final tum = Offset.zero & Size(w, h);
    Paint dik(double a, double b, List<Color> r, [List<double>? d]) =>
        Paint()..shader = ui.Gradient.linear(Offset(0, a), Offset(0, b), r, d);
    c.drawRect(tum, dik(0, zem, r.sublist(0, 4), const [0, .45, .75, 1]));
    for (var i = 0; i < 130 * hv.yildiz; i++) {
      c.drawCircle(
        Offset(rnd(i + 9) * w, rnd(i + 3) * zem * .42),
        .5 + rnd(i) * .9,
        Paint()
          ..color = Colors.white.withValues(
            alpha: .85 * hv.yildiz * rnd(i) * (1 - .7 * rnd(i + 5)),
          ),
      );
    }
    final g = Offset(w * .70, zem * hv.gunesY), is_ = r[4];
    if (hv.gunesY < 1.1) {
      c.drawRect(
        tum,
        Paint()
          ..shader = ui.Gradient.radial(
            g,
            math.max(w, h) * .55,
            [
              is_.withValues(alpha: .95),
              is_.withValues(alpha: .62),
              Color.lerp(is_, r[2], .6)!.withValues(alpha: .28),
              r[2].withValues(alpha: 0),
            ],
            const [0, .06, .3, 1],
          ),
      );
      c.drawCircle(g, math.min(w, h) * .036, Paint()..color = ton(is_, 1.7));
    }
    if (hv.gunesY > 1) {
      final m = Offset(w * .80, zem * .24), b = math.min(w, h) * .045;
      final al = kis((hv.gunesY - 1) * 4);
      KodSahnesi.isik(c, m, b * 6, is_.withValues(alpha: .34 * al));
      c.drawPath(
        Path.combine(
          PathOperation.difference,
          Path()..addOval(Rect.fromCircle(center: m, radius: b)),
          Path()..addOval(
            Rect.fromCircle(
              center: m - Offset(b * .5, b * .22),
              radius: b * .86,
            ),
          ),
        ),
        Paint()..color = const Color(0xFFF4F1E4).withValues(alpha: al),
      );
    }
    for (var k = 0; k < 4; k++) {
      final b = zem * (.80 + k * .055), gen = h * (.09 - k * .014);
      final y = Path()..moveTo(0, h);
      for (var i = 0; i <= 80; i++) {
        final u = i / 80 * math.max(3, w / 260);
        y.lineTo(
          i / 80 * w,
          b -
              gen *
                  (.5 +
                      .5 * math.sin(u * 1.7 + k * 2.3) * math.cos(u * .8 + k)) -
              (k == 3 ? 0 : gen * .16 * math.sin(u * 6 + k * 5)),
        );
      }
      y.lineTo(w, h);
      c.drawPath(y, Paint()..color = r[5 + k]);
      c.drawRect(
        Rect.fromLTWH(0, b - gen, w, h * .12 + gen),
        dik(b - gen * .3, b + h * .06, [
          r[3].withValues(alpha: 0),
          r[3].withValues(alpha: .20 - k * .04),
        ]),
      );
    }
    final cim = Path()..moveTo(0, h);
    for (var i = 0; i <= 60; i++) {
      cim.lineTo(i / 60 * w, zem - h * .012 - h * .012 * math.sin(i * .11 + 1));
    }
    cim.lineTo(w, h);
    c.drawPath(cim, dik(zem - h * .03, h, r.sublist(9, 12), const [0, .25, 1]));
    for (var i = 0; i < w * 1.6; i++) {
      final q = rnd(i * 1.7), y = zem - h * .015 + q * q * (h - zem + 10);
      final b = (5 + 9 * q + 5 * rnd(i + 8)) * (h / 900 + .35);
      final x = rnd(i * 3.1 + 7) * w;
      c.drawPath(
        Path()
          ..moveTo(x, y)
          ..quadraticBezierTo(
            x + (rnd(i) - .5) * 4,
            y - b * .6,
            x + (rnd(i + 2) - .5) * 9,
            y - b,
          ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 + q
          ..color = ton(
            Color.lerp(ton(r[9], 1.25), ton(r[10], .8), kis(q * 1.5))!,
            .8 + .5 * rnd(i),
            .85,
          ),
      );
    }
  }
}

class _Dusen {
  _Dusen(this.x, this.y, this.resim, this.f, this.zemin);
  double x, y, t = 0, yerde = 0;
  final int resim;
  final double f, zemin;
}

class _Kus {
  double x = double.nan, y = 0, yon = 1, uc = 0, son = 0;
  double gorevSonu = 0, konus = 0;
  int dal = 0;

  /// 0 dalında · 1 çiçek ekmeye iniyor · 2 yaprakla dönüyor · 3 uzağa uçuyor.
  int gorev = 0;
  _Cicek? cicek;
}

/// Bir ağacın gövdesi; ölçüler ağacın boyuna (al) göre.
class _Agac {
  _Agac(this.ad, this.sira);
  final String ad;
  final int sira;
  List<_Dal> dallar = const [];
  double x = 0, xH = 0, al = 0, alH = 0, orta = 0, en = 0;
  double kal = .046, govBoy = .3, sal = 0;
  final gx = Float64List(9), gy = Float64List(9);

  /// Filizden ağaca: 0…1.
  double gel = 0;
  double yagmur = 0, firtina = 0, yagmurSonu = -9, gunes = 0;
  double kusak = -99, simsek = -99;
  final cicekler = <String, _Cicek>{};
  int _cicekNo = 0;

  _Cicek ek(String dosya, CanliIs c, double an) {
    if (cicekler[dosya] case final v? when !v.soluyor) return v;
    final canli = cicekler.values.where((e) => !e.soluyor).toList();
    if (canli.length >= 16) canli.first.soluyor = true;
    final n = _cicekNo++;
    // Altın oranla dağılır: üst üste gelmez, gövdenin önü açık kalır.
    final u = (n * .618 + .21) % 1 * 2 - 1;
    return cicekler[dosya] = _Cicek(
      c.renk,
      _Atlas.cicek(c),
      an,
      u.sign * (.09 + .38 * u.abs()),
      rnd(n * 3 + sira),
    );
  }

  double get _boyu => al * govBoy * (.30 + .70 * gel);

  double _aci(int i) => -math.pi / 2 + .13 * math.sin(i * .8 + sira * 2);
  double kalin(int i) =>
      kal *
      (.24 + .76 * gel) *
      (1 + .85 * math.pow(1 - i / 8, 3).toDouble()) /
      2;

  /// Tam büyümüş ağacın kapladığı yer.
  (double, double, double) olc() {
    var x = 0.0, y = 0.0, a = -.12, b = .12, u = -.3;
    final nx = Float64List(9), ny = Float64List(9);
    for (var i = 0; i < 8; i++) {
      x += math.cos(_aci(i)) * govBoy / 8;
      y += math.sin(_aci(i)) * govBoy / 8;
      nx[i + 1] = x;
      ny[i + 1] = y;
    }
    for (final d in dallar) {
      final (p, q, r) = d.olc(nx[d.bag + 1], ny[d.bag + 1]);
      a = math.min(a, p);
      b = math.max(b, q);
      u = math.min(u, r);
    }
    return (a, b, u);
  }

  void kur(double zemin, double ruzgar) {
    gx[0] = x;
    gy[0] = zemin;
    sal = 0;
    for (var i = 0; i < 8; i++) {
      sal += ruzgar * .0022;
      final a = _aci(i) + sal;
      gx[i + 1] = gx[i] + math.cos(a) * _boyu / 8;
      gy[i + 1] = gy[i] + math.sin(a) * _boyu / 8;
    }
  }

  void ciz(_Kabuk d, Color gun) {
    final k = kalin(0) * al, x = gx[0], y = gy[0];
    final ust = gun,
        dip = Color.lerp(ton(gun, .55), const Color(0xFF6E7F4E), .22)!;
    void kok(double s, double derin, double boy) => d.ekle(
      [
        (ara(x, gx[1], .55) + s * k * .10, ara(y, gy[1], .55), k * .42),
        (x + s * k * .75, y - k * .55, k * .44),
        (x + s * k * 1.55 * boy, y + k * derin * .55, k * .29),
        (x + s * k * 2.5 * boy, y + k * (derin * .9 + .10), k * .16),
        (x + s * k * 3.5 * boy, y + k * (derin + .30), k * .03),
      ],
      al * .30,
      ton(gun, .82),
      dip,
    );
    kok(-1, -.10, .92);
    kok(1, -.05, .86);
    d.ekle(
      [
        (x, y + k * .25, k * 1.12),
        for (var i = 0; i < 9; i++)
          (gx[i], gy[i], kalin(i) * al * (i == 8 ? .55 : 1)),
      ],
      al * .36,
      ton(gun, .74),
      ust,
    );
    kok(-.72, .42, .80);
    kok(.80, .48, 1.0);
    kok(.34, .60, .62);
  }
}

const _kabuk = Color(0xFF33252A);
final _cizgi = Paint()
  ..style = PaintingStyle.stroke
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

/// Bir ajanın dalı: ince dallara bölünen parçalar ve yapraklar. Açılar dalın
/// kendi yönüne göre durur; dal yer değiştirirken biçimi bozulmaz.
class _Dal {
  _Dal(this.c, this.tur) {
    final r = math.Random(101 + c.no * 57 + tur * 13);
    _bol(r, 0, 1, 1, 0, 0, .34, -1);
    n = _ata.length;
    ata = Int32List.fromList(_ata);
    der = Int32List.fromList(_der);
    a = Float64List.fromList(_a);
    b = Float64List.fromList(_b);
    k0 = Float64List.fromList(_k0);
    k1 = Float64List.fromList(_k1);
    dg = Float64List.fromList(_d);
    s = Float64List.fromList(_s);
    f = Float64List.fromList(_f);
    x0 = Float64List(n);
    y0 = Float64List(n);
    x1 = Float64List(n);
    y1 = Float64List(n);
    u = Float64List(n);
    sal = Float64List(n);
    yon = Float64List(n);
    final yp = <(int, double)>[];
    for (var q = 0; q < n; q++) {
      for (var j = 0; j < const [1, 2, 3, 4][der[q]]; j++) {
        yp.add((q, math.min(.95, dg[q] + r.nextDouble() * .12)));
      }
    }
    // Karışık sıra: seyreltince de her yerde yaprak kalır.
    yp.shuffle(r);
    yn = yp.length;
    yq = Int32List.fromList([for (final y in yp) y.$1]);
    yd = Float64List.fromList([for (final y in yp) y.$2]);
    Float64List doldur(double Function() g) =>
        Float64List.fromList([for (var i = 0; i < yn; i++) g()]);
    yu = doldur(r.nextDouble);
    ya = doldur(() => (r.nextBool() ? 1 : -1) * (.25 + .85 * r.nextDouble()));
    yb = doldur(() => .7 + .6 * r.nextDouble());
    yf = doldur(() => r.nextDouble() * 6.283);
    yci = doldur(r.nextDouble);
    yren = Int32List.fromList([for (var i = 0; i < yn; i++) r.nextInt(4)]);
  }

  final CanliIs c;
  final int tur;
  final kus = _Kus();

  /// Son görülen adım ve kuşun söylediği söz.
  int adimNo = -1;
  String ne = '';
  double sozAni = -9;
  final _ata = <int>[], _der = <int>[];
  final _a = <double>[], _b = <double>[], _k0 = <double>[], _k1 = <double>[];
  final _d = <double>[], _s = <double>[], _f = <double>[];
  final zincir = <(int, int)>[];

  /// Yönü (-1…1), boyu, kalınlığı ve gövdede çıktığı yer; H: varacağı.
  double v = 0, vH = 0, boy = 0, boyH = 0, kal = 0, kalH = 0;
  int bag = 7, seyrek = 1, uc = 0;
  late final int n, yn;
  late final Int32List ata, der, yq, yren;
  late final Float64List yon;
  late final Float64List a, b, k0, k1, dg, s, f, x0, y0, x1, y1, u, sal;
  late final Float64List yd, yu, ya, yb, yf, yci;
  Rect? kutu;

  void _bol(
    math.Random r,
    double aci,
    double boy,
    double kal,
    int der,
    double d0,
    double d1,
    int ata,
  ) {
    final n = der == 3 ? 3 : 5;
    final bas = _ata.length;
    var a = aci;
    for (var i = 0; i < n; i++) {
      a += (r.nextDouble() - .5) * .34;
      _ata.add(i == 0 ? ata : bas + i - 1);
      _der.add(der);
      _a.add(a);
      _b.add(boy / n);
      _k0.add(kal * (1 - i / n * .5));
      _k1.add(kal * (1 - (i + 1) / n * .5));
      _d.add(ara(d0, d1, i / n));
      _s.add((d1 - d0) / n);
      _f.add(r.nextDouble() * 6);
    }
    zincir.add((bas, n));
    if (der == 3) return;
    final m = der == 0 ? 5 : 4;
    for (var i = 0; i < m; i++) {
      final q = bas + math.min<int>(n - 1, 1 + (i / m * (n - .4)).floor());
      final d = _d[q] + _s[q];
      _bol(
        r,
        _a[q] + (i.isEven ? -1 : 1) * (.42 + r.nextDouble() * .5),
        boy * (.50 + .2 * r.nextDouble()),
        _k1[q] * .62,
        der + 1,
        d,
        math.min(1, d + (1 - _d[q]) * .50),
        q,
      );
    }
  }

  static double _kok(double v) => -math.pi / 2 + v * 1.12;

  /// Dallar ışığa uzanır: aşağı bakan yön yumuşakça yukarı kıvrılır.
  static double _yukari(double w) {
    final d = w + math.pi / 2;
    return -math.pi / 2 + d / math.sqrt(1 + d * d / 2.6);
  }

  (double, double, double) olc(double gx, double gy) {
    final x = Float64List(n), y = Float64List(n);
    var l = 0.0, r = 0.0, t = 0.0;
    final k = _kok(vH);
    for (var i = 0; i < n; i++) {
      final p = ata[i];
      final w = _yukari(k + a[i]);
      x[i] = (p < 0 ? gx : x[p]) + math.cos(w) * b[i] * boyH;
      y[i] = (p < 0 ? gy : y[p]) + math.sin(w) * b[i] * boyH;
      l = math.min(l, x[i]);
      r = math.max(r, x[i]);
      t = math.min(t, y[i]);
    }
    return (l, r, t);
  }

  void kur(_Agac g, double zaman, double ruzgar) {
    final k = _kok(v), al = g.al * boy, p = c.p;
    var l = double.infinity, t = l, r = -l, alt = -l, enUc = -1.0;
    for (var i = 0; i < n; i++) {
      final q = ata[i];
      x0[i] = q < 0 ? g.gx[bag + 1] : x1[q];
      y0[i] = q < 0 ? g.gy[bag + 1] : y1[q];
      final bu = u[i] = yum((p - dg[i]) / math.max(.03, s[i]));
      if (bu <= 0) {
        x1[i] = x0[i];
        y1[i] = y0[i];
        sal[i] = 0;
        continue;
      }
      sal[i] =
          (q < 0 ? g.sal : sal[q]) * .9 +
          (ruzgar * .006 + .010 * math.sin(zaman * 1.7 + f[i])) *
              (der[i] + 1) *
              .55;
      final w = yon[i] = _yukari(k + a[i]) + sal[i], e = b[i] * al * bu;
      final x = x1[i] = x0[i] + math.cos(w) * e;
      final y = y1[i] = y0[i] + math.sin(w) * e;
      if (x < l) l = x;
      if (x > r) r = x;
      if (y < t) t = y;
      if (y > alt) alt = y;
      if (bu > .6 && der[i] < 3 && dg[i] > enUc) {
        enUc = dg[i];
        uc = i;
      }
    }
    kutu = l > r
        ? Rect.fromCircle(center: Offset(x0[0], y0[0]), radius: 30)
        : Rect.fromLTRB(
            l,
            t,
            math.max(r, x0[0]),
            math.max(alt, y0[0]),
          ).inflate(g.al * .03);
  }

  void ciz(Canvas cv, _Agac g, _Kabuk kb, Color gun) {
    final al = g.al;
    final ince = Path(), orta = Path();
    final kk = al * (kal / .60) * .056 * .60;
    for (final (bas, m) in zincir) {
      if (u[bas] <= .01) continue;
      final e = der[bas];
      if (e >= 2) {
        final y = e == 3 ? ince : orta;
        y.moveTo(x0[bas], y0[bas]);
        for (var i = bas; i < bas + m && u[i] > .01; i++) {
          y.lineTo(x1[i], y1[i]);
        }
        continue;
      }
      double buyu(int i) => kis((c.p - dg[i]) * 2.6 + .12);
      final r0 = k0[bas] * buyu(bas) * kk / 2;
      final p = [
        // Gövdeden çıkan dal içinden başlar: birleşme yeri basamak yapmaz.
        if (e == 0) ...[
          (g.gx[bag - 3], g.gy[bag - 3], g.kalin(bag) * al * .10),
          (
            ara(g.gx[bag - 2], g.gx[bag - 1], .5),
            ara(g.gy[bag - 2], g.gy[bag - 1], .5),
            math.min(r0 * .8, g.kalin(bag - 1) * al * .62),
          ),
        ],
        (x0[bas], y0[bas], r0 * (e == 0 ? 1.1 : 1)),
      ];
      for (var i = bas; i < bas + m && u[i] > .01; i++) {
        p.add((
          x1[i],
          y1[i],
          k1[i] *
              buyu(i) *
              kk /
              2 *
              // Uzayan uç ve dalın sonu sivridir.
              (u[i] < .99 || i == bas + m - 1 ? .16 : 1),
        ));
        if (u[i] < .99) break;
      }
      // Kalın dallar inceleri örtsün diye önce inceler basılır.
      _kalin.add(p);
    }
    cv.drawPath(
      ince,
      _cizgi
        ..color = const Color(0xFF4A3634)
        ..strokeWidth = math.max(.8, kk * .13),
    );
    cv.drawPath(
      orta,
      _cizgi
        ..color = _kabuk
        ..strokeWidth = math.max(1, kk * .26),
    );
    cv.drawPath(
      orta,
      _cizgi
        ..color = const Color(0x73CE8A68)
        ..strokeWidth = math.max(.4, kk * .09),
    );
    for (final p in _kalin.reversed) {
      kb.ekle(p, al * .30, ton(gun, .84), gun);
    }
    _kalin.clear();
  }

  static final _kalin = <List<(double, double, double)>>[];
}

/// Yaprak, çiçek ve ateş böceği resimleri tek dokuda: binlercesi tek çizimle
/// basılır.
class _Atlas {
  _Atlas() {
    final kayit = ui.PictureRecorder();
    final c = Canvas(kayit);
    // Üç ışık (gölge, orta, güneş) × dört biçim (iki tek yaprak, iki sürgün).
    const isiklar = [
      [
        Color(0xFF2C5136),
        Color(0xFF34603A),
        Color(0xFF2A4E3A),
        Color(0xFF3A6538),
      ],
      [
        Color(0xFF4F8A3F),
        Color(0xFF62993F),
        Color(0xFF467F41),
        Color(0xFF6BA043),
      ],
      [
        Color(0xFF88BA49),
        Color(0xFFA0C850),
        Color(0xFF7DB04A),
        Color(0xFFB2D05A),
      ],
    ];
    for (var i = 0; i < 12; i++) {
      final r = isiklar[i ~/ 4][i % 4];
      _yer(
        c,
        i,
        () => i % 4 < 2 ? _yaprakCiz(c, r) : _surgunCiz(c, r, i.isOdd),
      );
    }
    _yer(c, guz, () => _yaprakCiz(c, const Color(0xFFB9772E)));
    _yer(c, guz + 1, () => _yaprakCiz(c, const Color(0xFF9A5A2B)));
    for (final (i, a) in _ajanlar.indexed) {
      _yer(
        c,
        _ilkCicek + i,
        () => _cicekCiz(c, a == null ? hataRengi : sahneRengi(a)),
      );
    }
    _yer(
      c,
      bocek,
      () => KodSahnesi.isik(c, Offset.zero, 22, const Color(0xE6FFF096)),
    );
    final p = kayit.endRecording();
    _resim = p.toImageSync(_k * (bocek + 1), _k);
    p.dispose();
    // Yumuşak bulut; rengi basılırken verilir.
    final bk = ui.PictureRecorder();
    final bc = Canvas(bk);
    for (var i = 0; i < 70; i++) {
      final u = rnd(i * 3.7), t = 1 - (2 * u - 1).abs();
      final r = 11 + 25 * t * (.4 + .6 * rnd(i + 2));
      KodSahnesi.isik(
        bc,
        Offset(36 + u * 184, 112 - r * .55 - 34 * t * rnd(i + 9)),
        r,
        const Color(0x94FFFFFF),
      );
    }
    final bp = bk.endRecording();
    _bulut = bp.toImageSync(256, 128);
    bp.dispose();
  }

  static const _k = 80;
  static const _ajanlar = [
    'claude',
    'codex',
    'agy',
    'gemini',
    'opencode',
    'kendi',
    null,
  ];
  static const guz = 12, _ilkCicek = 14, bocek = 21;

  static int cicek(CanliIs c) {
    if (c.is_.hal == IsHali.hata) return _ilkCicek + 6;
    final i = _ajanlar.indexOf(c.is_.ajan);
    return _ilkCicek + (i < 0 ? 5 : i);
  }

  late final ui.Image _resim, _bulut;

  void bulutCiz(Canvas c, Offset orta, double en, Color r) => c.drawImageRect(
    _bulut,
    const Rect.fromLTWH(0, 0, 256, 128),
    Rect.fromCenter(center: orta, width: en, height: en / 2),
    Paint()
      ..filterQuality = FilterQuality.low
      ..colorFilter = ColorFilter.mode(r, BlendMode.modulate),
  );

  Float32List _t = Float32List(4096), _r = Float32List(4096);
  int _n = 0;

  void dispose() {
    _resim.dispose();
    _bulut.dispose();
  }

  static void _yer(Canvas c, int i, VoidCallback f) {
    c.save();
    c.translate(_k * (i + .5), _k / 2);
    c.scale(_k / 48);
    f();
    c.restore();
  }

  static void _cicekCiz(Canvas c, Color r) {
    for (var i = 0; i < 5; i++) {
      c.save();
      c.rotate(i * 1.2566);
      c.drawOval(
        Rect.fromCenter(center: const Offset(0, -11), width: 15.2, height: 21),
        Paint()
          ..shader = ui.Gradient.radial(
            const Offset(0, -9),
            13,
            [ton(r, .78), ton(r, 1.25), ton(r, 1.65)],
            const [0, .5, 1],
            TileMode.clamp,
            null,
            const Offset(0, -4),
            1,
          ),
      );
      c.restore();
    }
    c.drawCircle(Offset.zero, 4, Paint()..color = const Color(0xFFFFE08A));
    for (var i = 0; i < 6; i++) {
      c.drawCircle(
        Offset(5 * math.cos(i), 5 * math.sin(i)),
        1,
        Paint()..color = ton(r, .5),
      );
    }
  }

  void basla() => _n = 0;

  /// [tut]: resmin tutunduğu yer (0 sol uç, .5 orta).
  void ekle(int i, double x, double y, double boy, double aci, double tut) {
    if (boy <= .2) return;
    if (_n + 4 > _t.length) {
      _t = Float32List(_t.length * 2)..setAll(0, _t);
      _r = Float32List(_r.length * 2)..setAll(0, _r);
    }
    final o = boy / _k, c = math.cos(aci) * o, s = math.sin(aci) * o;
    final ax = _k * tut, ay = _k / 2;
    _t[_n] = c;
    _t[_n + 1] = s;
    _t[_n + 2] = x - c * ax + s * ay;
    _t[_n + 3] = y - s * ax - c * ay;
    _r[_n] = _k * i + .5;
    _r[_n + 1] = .5;
    _r[_n + 2] = _k * (i + 1) - .5;
    _r[_n + 3] = _k - .5;
    _n += 4;
  }

  void bas(Canvas c, [Color? isik]) {
    if (_n == 0) return;
    c.drawRawAtlas(
      _resim,
      Float32List.sublistView(_t, 0, _n),
      Float32List.sublistView(_r, 0, _n),
      null,
      null,
      null,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..colorFilter = isik == null
            ? null
            : ColorFilter.mode(isik, BlendMode.modulate),
    );
  }
}
