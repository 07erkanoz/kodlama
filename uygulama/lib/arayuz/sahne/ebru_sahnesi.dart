import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../model/is_durumu.dart';
import 'kod_sahnesi.dart';
import 'sahne.dart';

/// Ebru: her ajan suya boya damlatıp iğneyle çiçek açan bir fırça. Gerçek ebru
/// matematiği: düşen damla öncekileri iter, iğne boyayı sürükler. Boya
/// lekelerinin kenar noktaları taşınır; gölgelendirici gerekmez.
class EbruOyunu extends KodSahnesi {
  _Su? _su, _yeni;
  ui.Image? _eski;
  double _solma = 0;
  int _duzen = 0;
  Size _b = Size.zero;
  double _m = 1;
  Offset _orta = Offset.zero;
  final _arac = <CanliIs, _Arac>{};
  final _etkin = <_Islem>[];
  final _doku = _Doku();

  @override
  void dispose() {
    _eski?.dispose();
    _doku.dispose();
    super.dispose();
  }

  Offset _ekr(double x, double y) =>
      Offset(_orta.dx + x * _m, _orta.dy - y * _m);

  // --- dizilim

  Map<CanliIs, (double, double, double)> _yerler() {
    final gx = _b.width / _m / 2,
        gy = math.max(1, _b.height - ustPay - altPay) / _m / 2;
    final yatay = gx > gy;
    final y = <CanliIs, (double, double, double)>{};
    final l0 = kalanlar, n = l0.length;
    if (sef != null) {
      y[sef!] = yatay ? (0, .16, .86) : (0, .10 * gy, .92);
      final d = yatay
          ? const [
              (-.68, .47),
              (.68, .47),
              (.70, -.42),
              (-.70, -.42),
              (0.0, -.52),
            ]
          : const [
              (-.50, .62),
              (.50, .62),
              (.52, -.40),
              (-.52, -.36),
              (0.0, -.66),
            ];
      for (final (i, x) in l0.indexed) {
        if (n <= 5) {
          y[x] = (d[i].$1 * gx, d[i].$2 * gy, .72);
        } else {
          final a = (i + .5) / n * 2 * math.pi + math.pi / 2;
          y[x] = (
            math.cos(a) * gx * .74,
            math.sin(a) * gy * .68,
            math.max(.34, .72 * math.sqrt(5 / n) * .92),
          );
        }
      }
      return y;
    }
    final grup = <String, List<CanliIs>>{};
    for (final x in l0) {
      (grup[x.is_.projeKimligi] ??= []).add(x);
    }
    final g = grup.length;
    for (final (i, l) in grup.values.indexed) {
      final en = 2 * (yatay ? gx : gy) / g, boy = 2 * (yatay ? gy : gx);
      // Alanı kareye en yakın gözlere böl.
      final sutun = math.max(1, (math.sqrt(l.length * en / boy)).round());
      final sat = (l.length / sutun).ceil();
      for (final (k, x) in l.indexed) {
        final u = -(yatay ? gx : gy) + en * (i + (k % sutun + .5) / sutun);
        final v = boy * (.5 - (k ~/ sutun + .5) / sat);
        final olc = math.min(1.62, 1.95 * math.min(en / sutun, boy / sat));
        y[x] = yatay ? (u, v + .02, olc) : (v, -u + .02, olc);
      }
    }
    return y;
  }

  static const _paletler = [
    [0xFF182C4A, 0xFF254668, 0xFFD8CDB2, 0xFF121E34, 0xFF466C84],
    [0xFF461A28, 0xFF682A34, 0xFFDECCB0, 0xFF2C121E, 0xFF8E4C4A],
    [0xFF173B34, 0xFF235A4C, 0xFFD9D2B0, 0xFF0F2723, 0xFF4C8272],
    [0xFF33224E, 0xFF4B3670, 0xFFDCCFC4, 0xFF20152F, 0xFF77609C],
  ];

  /// Suyun zemini: serpme damlalar, sonra tarak. Her projenin rengi ayrı.
  _Su _suKur() {
    final s = _Su()..yer = _yerler();
    final gx = _b.width / _m / 2;
    final ust = _orta.dy / _m, alt = (_b.height - _orta.dy) / _m;
    final yatay = _b.width > _b.height;
    final pr = sef != null
        ? 1
        : math.max(1, {for (final x in kalanlar) x.is_.projeKimligi}.length);
    final op = <_Islem>[];
    for (var i = 0; i < 64; i++) {
      final x = (rnd(i + 1) * 2 - 1) * (gx + .1);
      final y = ara(-alt - .1, ust + .1, rnd(i + 71));
      final u = yatay ? (x / gx + 1) / 2 : 1 - (y + alt) / (ust + alt);
      final k = (kis(u, 0, .999) * pr).floor() % 4;
      final r = .035 + .085 * rnd(i + 31) * rnd(i + 31);
      op.add(
        _Islem.damla(
          x,
          y,
          i % 5 == 2 ? r * .34 : r,
          Color(_paletler[k][i % 5]),
        ),
      );
    }
    for (var i = 0; i < 26; i++) {
      final u = (i + .5) / 26, q = i.isEven ? -1.0 : 1.0;
      op.add(
        yatay
            ? _Islem.igne(
                (u * 2 - 1) * gx,
                q > 0 ? -alt - .2 : ust + .2,
                0,
                q * (ust + alt + .4),
                .030,
                .085,
              )
            : _Islem.igne(
                -q * (gx + .2),
                ara(-alt, ust, u),
                q * (gx * 2 + .4),
                0,
                .030,
                .085,
              ),
      );
    }
    s.zemin(op);
    if (sef case final x?) {
      s.cicek[x] = _Cicek(_cicekOp(s.yer[x]!, x.renk, 4), x.tur);
    }
    for (final x in kalanlar) {
      s.cicek[x] = _Cicek(_cicekOp(s.yer[x]!, x.renk, x.no + x.tur * 2), x.tur);
    }
    return s;
  }

  static const _kr = Color(0xFFFAEED4);

  /// Bir işin çiçeği: iç içe damlalar, iğneyle açılan yapraklar, çevresinde
  /// yavru yapraklar.
  static List<_Islem> _cicekOp((double, double, double) yer, Color a, int no) {
    final (x, y, b) = yer;
    final o = <_Islem>[], koyu = ton(a, .38), acik = ton(a, 1.5);
    final d0 = rnd(no) * .5, n = const [6, 8, 7, 5, 9][no % 5], r = .150 * b;
    void dam(double x, double y, double q, Color c) =>
        o.add(_Islem.damla(x, y, q * b, c));
    for (final (q, c) in [
      (.082, koyu),
      (.070, a),
      (.052, _kr),
      (.050, a),
      (.040, acik),
    ]) {
      dam(x, y, q, c);
    }
    for (var i = 0; i < n; i++) {
      final w = d0 + i / n * 2 * math.pi, c = math.cos(w), s = math.sin(w);
      o.add(
        _Islem.igne(
          x + c * r * 1.12,
          y + s * r * 1.12,
          -c * r * .5,
          -s * r * .5,
          .017 * b,
          .042 * b,
        ),
      );
    }
    for (var i = 0; i < n; i++) {
      final w = d0 + (i + .5) / n * 2 * math.pi;
      final c = math.cos(w), s = math.sin(w);
      o.add(
        _Islem.igne(
          x + c * r * .52,
          y + s * r * .52,
          c * r * .56,
          s * r * .56,
          .021 * b,
          .038 * b,
        ),
      );
    }
    for (final (q, c) in [
      (.034, koyu),
      (.028, a),
      (.022, _kr),
      (.015, const Color(0xFFFFC446)),
      (.007, koyu),
    ]) {
      dam(x, y, q, c);
    }
    for (var i = 0; i < n; i++) {
      final w = d0 + (i + .5) / n * 2 * math.pi;
      dam(x + math.cos(w) * r * .47, y + math.sin(w) * r * .47, .0085, _kr);
    }
    for (var i = 0; i < n; i++) {
      final w = d0 + (i + .5) / n * 2 * math.pi;
      final c = math.cos(w), s = math.sin(w);
      final px = x + c * r * 1.55, py = y + s * r * 1.55;
      dam(px, py, .025, const Color(0xFF267A52));
      dam(px, py, .013, i.isOdd ? acik : _kr);
      o.add(
        _Islem.igne(
          px + c * .045 * b,
          py + s * .045 * b,
          -c * .062 * b,
          -s * .062 * b,
          .012 * b,
          .024 * b,
        ),
      );
    }
    return o;
  }

  // --- zaman

  static double _sira(double p, int n) => math.min(n + 0.0, p * (n + .6));

  @override
  void adim(double dt, Size b) {
    final boy = b != _b;
    _b = b;
    _m = math.max(1, math.min(b.width, b.height - ustPay - altPay));
    _orta = Offset(b.width / 2, ustPay + (b.height - ustPay - altPay) / 2);
    final d = Object.hash(
      b,
      ustPay,
      altPay,
      sef,
      Object.hashAll([
        for (final x in isler)
          if (!x.gidiyor) Object.hash(x, x.is_.projeKimligi),
      ]),
    );
    if (d != _duzen) {
      _duzen = d;
      if (_su == null || boy) {
        _su = _suKur();
        _yeni = null;
      } else {
        _yeni = _suKur();
      }
      _arac.removeWhere((x, _) => !isler.contains(x));
    }
    // Yeni düzen arkada, kareleri aksatmadan kurulur; bitince yumuşakça geçer.
    final sayac = Stopwatch()..start();
    if (_yeni case final y?) {
      if (_isle(y, sayac, 5000)) {
        final kayit = ui.PictureRecorder();
        _suCiz(Canvas(kayit), _su!);
        final r = kayit.endRecording();
        _eski?.dispose();
        _eski = r.toImageSync(b.width.ceil(), b.height.ceil());
        r.dispose();
        _solma = 1;
        _su = y;
        _yeni = null;
      }
    }
    final su = _su!;
    _isle(su, sayac, 9000);
    if (_solma > 0) {
      _solma -= dt / 1.4;
      if (_solma <= 0) {
        _eski?.dispose();
        _eski = null;
      }
    }
    _etkin.clear();
    for (final MapEntry(key: x, value: k) in su.cicek.entries) {
      if (k.tur != x.tur) {
        // Aynı sohbet yeni işe başladı: eski çiçek suda erir.
        su.erit(k);
        su.cicek[x] = _Cicek(
          _cicekOp(su.yer[x]!, x.renk, x.no + x.tur * 2),
          x.tur,
        );
        break;
      }
      final y = _sira(x.p, k.op.length), s = k.simdi;
      k.u = 0;
      if (s == null || y < k.n) continue;
      k.u = yum((y - k.n - .25) / .75);
      if (k.u > .001) _etkin.add(s.yarim(k.u));
    }
    su.solma(dt);
    _aracYurut(dt, su);
  }

  bool _isle(_Su s, Stopwatch t, int sinir) {
    for (final MapEntry(key: x, value: k) in s.cicek.entries) {
      final tam = _sira(x.p, k.op.length).floor();
      while (k.n < tam) {
        if (t.elapsedMicroseconds > sinir) return false;
        s.uygula(k.op[k.n++], k);
      }
    }
    return true;
  }

  void _aracYurut(double dt, _Su su) {
    for (final x in isler) {
      final yer = su.yer[x], k = su.cicek[x];
      if (yer == null || k == null) continue;
      final (px, py, b) = yer;
      final a = _arac[x] ??= _Arac(px + .2, py + .2);
      var hx = px + .15 * b, hy = py + .13 * b, hz = 1.0;
      final s = k.simdi;
      if (x.is_.hal == IsHali.calisiyor && s != null) {
        a.igne = s.igneMi;
        if (s.igneMi) {
          hx = s.x + s.ux * s.boy * k.u;
          hy = s.y + s.uy * s.boy * k.u;
          hz = k.u > .001 && k.u < .999 ? 0 : .5;
        } else {
          hx = s.x;
          hy = s.y;
          hz = .55 - .3 * math.sin(kis(k.u) * math.pi);
        }
      } else if (!x.bitti) {
        hx = px + .03 * b + .01 * math.sin(zaman * .9);
        hy = py + (.17 + .008 * math.sin(zaman * 2)) * b;
        hz = .9;
      }
      final v = 1 - math.exp(-dt * 13);
      a
        ..x = ara(a.x, hx, v)
        ..y = ara(a.y, hy, v)
        ..z = ara(a.z, hz, v)
        ..o = ara(a.o, x.bitti || x.gidiyor ? 0 : 1, 1 - math.exp(-dt * 5));
    }
  }

  @override
  Rect? alan(CanliIs x) {
    final y = _su?.yer[x];
    if (y == null) return null;
    return Rect.fromCircle(center: _ekr(y.$1, y.$2), radius: .25 * y.$3 * _m);
  }

  // --- çizim

  final _yol = <Offset>[];
  final _tx = Float64List(257), _ty = Float64List(257);

  void _suCiz(Canvas c, _Su s) {
    c.drawRect(
      Offset.zero & _b,
      Paint()
        ..shader = ui.Gradient.radial(_orta, _b.longestSide * .7, const [
          Color(0xFF141C2A),
          Color(0xFF0B101A),
        ]),
    );
    // Su hiç durmaz: bütün boya hafifçe salınır.
    for (var i = 0; i <= 256; i++) {
      final q = (i / 128 - 1) * 1.6;
      _tx[i] =
          .0035 *
          (math.sin(q * 7 + zaman * .55) + math.sin(q * 13 - zaman * .8));
      _ty[i] =
          .0035 *
          (math.cos(q * 6 - zaman * .5) + math.cos(q * 11 + zaman * .7));
    }
    final boya = Paint();
    final etkin = identical(s, _su) ? _etkin : const <_Islem>[];
    for (final d in s.damla) {
      _damlaCiz(c, d, etkin, 0, boya);
    }
    // Şu an düşen damlalar.
    for (final (i, e) in etkin.indexed) {
      if (!e.igneMi) _damlaCiz(c, _Damla(e, 40), etkin, i + 1, boya);
    }
  }

  void _damlaCiz(Canvas c, _Damla d, List<_Islem> etkin, int bas, Paint p) {
    if (d.o <= 0) return;
    final n = d.x.length;
    _yol.clear();
    var l = double.infinity, r = -l, u = l, a = -l;
    for (var i = 0; i < n; i++) {
      _px = d.x[i];
      _py = d.y[i];
      for (var k = bas; k < etkin.length; k++) {
        _it(etkin[k]);
      }
      final ex = _px + _tx[(kis(_py / 3.2 + .5) * 256).toInt()];
      final ey = _py + _ty[(kis(_px / 3.2 + .5) * 256).toInt()];
      final sx = _orta.dx + ex * _m, sy = _orta.dy - ey * _m;
      if (sx < l) l = sx;
      if (sx > r) r = sx;
      if (sy < u) u = sy;
      if (sy > a) a = sy;
      _yol.add(Offset(sx, sy));
    }
    if (r < 0 || l > _b.width || a < 0 || u > _b.height) return;
    final y = Path();
    var o = _yol[n - 1], m = (o + _yol[0]) / 2;
    y.moveTo(m.dx, m.dy);
    for (var i = 0; i < n; i++) {
      o = _yol[i];
      m = (o + _yol[(i + 1) % n]) / 2;
      y.quadraticBezierTo(o.dx, o.dy, m.dx, m.dy);
    }
    c.drawPath(y, p..color = d.o < 1 ? d.renk.withValues(alpha: d.o) : d.renk);
  }

  @override
  void sahneCiz(Canvas c, Size b) {
    final su = _su;
    if (su == null) return;
    _suCiz(c, su);
    if (_eski case final e? when _solma > 0) {
      c.drawImage(
        e,
        Offset.zero,
        Paint()..color = Colors.white.withValues(alpha: yum(_solma)),
      );
    }
    _doku.ciz(c, b, zaman);
    c.drawRect(
      Offset.zero & b,
      Paint()
        ..shader = ui.Gradient.radial(
          _orta,
          b.longestSide * .72,
          const [Color(0x00000000), Color(0x1F000000), Color(0x8C000000)],
          const [0, .5, 1],
        ),
    );
    _verilenIs(c, su);
    for (final x in isler) {
      _aletKoy(c, x, su);
    }
    if (sef case final f? when f.bekliyor || f.is_.hal == IsHali.hata) {
      final y = su.yer[f];
      if (y != null) _uyari(c, _ekr(y.$1, y.$2), .30 * y.$3 * _m, f);
    }
  }

  void _uyari(Canvas c, Offset n, double r, CanliIs x) {
    final g = .5 + .5 * math.sin(zaman * 3.2);
    KodSahnesi.isik(
      c,
      n,
      r,
      (x.bekliyor ? const Color(0xFFFFBA3C) : hataRengi).withValues(
        alpha: .5 + .35 * g,
      ),
    );
  }

  /// Yöneten ajanın verdiği iş, ortadaki çiçekten damla damla gider.
  void _verilenIs(Canvas c, _Su su) {
    final s = sozlu, f = sef, u = (zaman - sozAni) / 1.5;
    if (s == null || f == null || u > 1.35) return;
    final yf = su.yer[f], ys = su.yer[s];
    if (yf == null || ys == null) return;
    var a = _ekr(yf.$1, yf.$2), b = _ekr(ys.$1, ys.$2);
    if (sozGeri) (a, b) = (b, a);
    final d = b - a;
    for (var q = 0; q < 9; q++) {
      final v = u - q * .035;
      if (v < 0 || v > 1) continue;
      final e = yum(v), k = .16 * math.sin(e * math.pi);
      c.drawCircle(
        a + d * e + Offset(-d.dy, d.dx) * k,
        6.5 * (1 - q / 12),
        Paint()..color = ton(s.renk, 1.35, 1 - q / 9),
      );
    }
  }

  void _aletKoy(Canvas c, CanliIs x, _Su su) {
    final a = _arac[x], k = su.cicek[x];
    if (a == null || k == null || a.o < .02) return;
    final n = _ekr(a.x, a.y), s = k.simdi;
    if (x.is_.hal == IsHali.calisiyor &&
        s != null &&
        !s.igneMi &&
        k.u > 0 &&
        k.u < 1) {
      c.drawCircle(
        n,
        s.boy * _m * (1 + k.u * .9),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white.withValues(alpha: .5 * (1 - k.u)),
      );
    }
    final dur = !x.is_.suruyor && !x.bitti;
    if (dur) _uyari(c, n, 58, x);
    final renk = x.bekliyor ? bekleyenRenk : x.renk;
    final o = kis(_m / 620 * (isler.length > 5 ? .8 : 1), .62, 1.5);
    _alet(c, n, a.z, a.igne, renk, a.o, o);
    if (x.is_.hal == IsHali.dusunuyor) {
      for (var i = 0; i < 3; i++) {
        final u = .5 + .5 * math.sin(zaman * 4 - i * .9);
        c.drawCircle(
          n + Offset((i - 1) * 11 - 4, -36 - 4 * u),
          3.2,
          Paint()..color = Colors.white.withValues(alpha: .4 + .55 * u),
        );
      }
    }
  }

  static void _alet(
    Canvas c,
    Offset n,
    double z,
    bool igne,
    Color renk,
    double o,
    double k,
  ) {
    final l = 170.0, yk = z * 22 * k;
    c
      ..save()
      ..translate(n.dx + 16 * k + yk * .9, n.dy + 12 * k + yk * .5)
      ..drawLine(
        Offset.zero,
        Offset(l * .82 * k, -l * .5 * k),
        Paint()
          ..strokeWidth = 8 * k
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
          ..color = Color.fromRGBO(0, 0, 0, .42 * o),
      )
      ..restore()
      ..save()
      ..translate(n.dx, n.dy - yk)
      ..rotate(math.atan2(-.854, .52) + math.pi / 2)
      ..scale(k);
    Paint g(Color a, Color b, double d) => Paint()
      ..shader = ui.Gradient.linear(
        Offset(-d, 0),
        Offset(d, 0),
        [ton(a, 1.25, o), a.withValues(alpha: o), b.withValues(alpha: o)],
        const [0, .35, 1],
      );
    if (igne) {
      c.drawPath(
        Path()
          ..lineTo(1.8, -46)
          ..lineTo(-1.8, -46)
          ..close(),
        g(const Color(0xFFD9DDE4), const Color(0xFF6D7480), 2),
      );
    } else {
      c.drawPath(
        Path()
          ..moveTo(0, 2)
          ..quadraticBezierTo(10, -16, 6, -44)
          ..lineTo(-6, -44)
          ..quadraticBezierTo(-10, -16, 0, 2),
        g(const Color(0xFF5A4030), const Color(0xFF1D120C), 9),
      );
      final kil = Path();
      for (var i = -3; i < 4; i++) {
        kil
          ..moveTo(i * 1.5, -42)
          ..quadraticBezierTo(i * 2.6, -18, i * .3, -1);
      }
      c
        ..drawPath(
          kil,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = .8
            ..color = Color.fromRGBO(230, 200, 170, .25 * o),
        )
        ..drawOval(
          Rect.fromCenter(center: const Offset(0, -5), width: 8.4, height: 16),
          Paint()..color = renk.withValues(alpha: o),
        );
    }
    c
      ..drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-6, -56, 12, 13),
          const Radius.circular(3),
        ),
        g(renk, ton(renk, .5), 6),
      )
      ..drawPath(
        Path()
          ..moveTo(-5.4, -56)
          ..lineTo(5.4, -56)
          ..quadraticBezierTo(9, -110, 4, -l)
          ..lineTo(-4, -l)
          ..quadraticBezierTo(-9, -110, -5.4, -56),
        g(const Color(0xFFB98350), const Color(0xFF5D3A1E), 7),
      )
      ..restore();
  }

  @override
  void etiketleriCiz(Canvas c, Size b) {
    final su = _su;
    if (su == null) return;
    final kisa = isler.length > 3 && b.width < 560;
    for (final x in [...isler, ?sef]) {
      final y = su.yer[x];
      if (y == null) continue;
      kutu(
        c,
        b,
        x,
        ekran(_ekr(y.$1, y.$2 - .275 * y.$3), b) + Offset(0, kisa ? 10 : 16),
        kisa: kisa,
        en: math.max(120, math.min(210, .62 * y.$3 * _m * olcek)),
      );
    }
  }
}

// Bir noktanın bir işlemden sonraki yeri; her karede on binlerce kez çağrıldığı
// için nesne üretmez.
double _px = 0, _py = 0;

void _it(_Islem o) {
  final qx = _px - o.x, qy = _py - o.y;
  if (!o.igneMi) {
    final d = qx * qx + qy * qy;
    if (d < 1e-12) return;
    final k = math.sqrt(1 + o.boy * o.boy / d);
    _px = o.x + qx * k;
    _py = o.y + qy * k;
    return;
  }
  final s = qx * o.ux + qy * o.uy;
  final nx = qx - s * o.ux, ny = qy - s * o.uy;
  final d = (nx * nx + ny * ny) / (o.en * o.en);
  if (d > 9 || s < -o.guc * 2.7 || s > o.boy + o.guc * 2.1) return;
  final g = o.guc * math.exp(-d);
  // Gittiği yerdeki güce göre iki adımda yaklaşılır.
  final k = g * o.pencere(s + g * o.pencere(s));
  _px += o.ux * k;
  _py += o.uy * k;
}

/// Suya yapılan bir iş: düşen damla ya da çekilen iğne.
class _Islem {
  _Islem.damla(this.x, this.y, this.boy, this.renk)
    : igneMi = false,
      ux = 0,
      uy = 0,
      en = 0,
      guc = 0;
  _Islem.igne(this.x, this.y, double dx, double dy, this.en, this.guc)
    : igneMi = true,
      renk = const Color(0x00000000),
      boy = math.sqrt(dx * dx + dy * dy),
      ux = dx / math.sqrt(dx * dx + dy * dy),
      uy = dy / math.sqrt(dx * dx + dy * dy);
  _Islem._(
    this.igneMi,
    this.x,
    this.y,
    this.boy,
    this.ux,
    this.uy,
    this.en,
    this.guc,
    this.renk,
  );

  final bool igneMi;
  final double x, y, boy, ux, uy, en, guc;
  final Color renk;

  _Islem yarim(double u) => igneMi
      ? _Islem._(
          true,
          x,
          y,
          math.max(.001, boy * u),
          ux,
          uy,
          en,
          guc * yum(u * 1.6),
          renk,
        )
      : _Islem._(false, x, y, boy * math.sqrt(u), 0, 0, 0, 0, renk);

  double pencere(double s) =>
      yum((s + guc * 1.7) / (guc * 2.3)) *
      (1 - yum((s - boy + guc * .2) / (guc * 2.3)));
}

/// Sudaki bir boya lekesi: kenar noktaları.
class _Damla {
  _Damla(_Islem o, int n)
    : renk = o.renk,
      x = Float64List(n),
      y = Float64List(n) {
    for (var i = 0; i < n; i++) {
      final a = i / n * 2 * math.pi;
      x[i] = o.x + math.cos(a) * o.boy;
      y[i] = o.y + math.sin(a) * o.boy;
    }
  }
  _Damla._(this.renk, this.x, this.y);

  final Color renk;
  final Float64List x, y;
  double o = 1;
  bool eriyor = false;

  /// Sonradan çok uzayacak leke: noktaları gerektiği yerde sıklaştırılır.
  factory _Damla.sik(_Islem o, List<_Islem> sonra) {
    (double, double) yer(double a) {
      _px = o.x + math.cos(a) * o.boy;
      _py = o.y + math.sin(a) * o.boy;
      for (final s in sonra) {
        _it(s);
      }
      return (_px, _py);
    }

    var l = [
      for (var i = 0; i < 28; i++)
        (i / 28 * 2 * math.pi, yer(i / 28 * 2 * math.pi)),
    ];
    for (var tur = 0; tur < 5 && l.length < 220; tur++) {
      final y = <(double, (double, double))>[];
      var ek = false;
      for (var i = 0; i < l.length; i++) {
        final a = l[i], b = i + 1 < l.length ? l[i + 1] : l[0];
        y.add(a);
        final dx = a.$2.$1 - b.$2.$1, dy = a.$2.$2 - b.$2.$2;
        if (dx * dx + dy * dy > .034 * .034) {
          final b1 = i + 1 < l.length ? b.$1 : 2 * math.pi;
          final m = (a.$1 + b1) / 2;
          y.add((m, yer(m)));
          ek = true;
        }
      }
      l = y;
      if (!ek) break;
    }
    return _Damla._(
      o.renk,
      Float64List.fromList([for (final p in l) p.$2.$1]),
      Float64List.fromList([for (final p in l) p.$2.$2]),
    );
  }
}

class _Cicek {
  _Cicek(this.op, this.tur);
  final List<_Islem> op;
  final int tur;
  final damla = <_Damla>[];

  /// Kaç işlem bitti; [u]: sıradakinin ne kadarı.
  int n = 0;
  double u = 0;
  _Islem? get simdi => n < op.length ? op[n] : null;
}

class _Su {
  final damla = <_Damla>[];
  final cicek = <CanliIs, _Cicek>{};
  Map<CanliIs, (double, double, double)> yer = {};

  void zemin(List<_Islem> op) {
    for (final (i, o) in op.indexed) {
      if (!o.igneMi) damla.add(_Damla.sik(o, op.sublist(i + 1)));
    }
  }

  void uygula(_Islem o, _Cicek k) {
    for (final d in damla) {
      for (var i = 0; i < d.x.length; i++) {
        _px = d.x[i];
        _py = d.y[i];
        _it(o);
        d.x[i] = _px;
        d.y[i] = _py;
      }
    }
    if (o.igneMi) return;
    final d = _Damla(o, (o.boy * 1300).round().clamp(14, 96));
    damla.add(d);
    k.damla.add(d);
  }

  void erit(_Cicek k) {
    for (final d in k.damla) {
      d.eriyor = true;
    }
  }

  void solma(double dt) {
    var bitti = false;
    for (final d in damla) {
      if (d.eriyor && (d.o -= dt / 1.6) <= 0) bitti = true;
    }
    if (bitti) damla.removeWhere((d) => d.o <= 0);
  }
}

class _Arac {
  _Arac(this.x, this.y);
  double x, y, z = 1, o = 0;
  bool igne = false;
}

/// Boyanın taneli dokusu ve suyun üstünde gezen parıltı.
class _Doku {
  _Doku() {
    final r = math.Random(3);
    ui.Image yap(int n, void Function(Canvas) f) {
      final k = ui.PictureRecorder();
      f(Canvas(k));
      final p = k.endRecording();
      final i = p.toImageSync(n, n);
      p.dispose();
      return i;
    }

    _tane = yap(192, (c) {
      for (var i = 0; i < 9000; i++) {
        c.drawRect(
          Rect.fromLTWH(r.nextInt(192) + 0.0, r.nextInt(192) + 0.0, 1, 1),
          Paint()
            ..color = (r.nextBool() ? Colors.white : Colors.black).withValues(
              alpha: .10 * r.nextDouble(),
            ),
        );
      }
    });
    _isil = yap(384, (c) {
      for (var i = 0; i < 46; i++) {
        final n = Offset(r.nextDouble() * 384, r.nextDouble() * 384);
        final b = 16 + 40 * r.nextDouble();
        final a = .10 + .16 * r.nextDouble();
        // Kenardan taşan öbür yandan girsin: döşeme ek yeri vermez.
        for (final x in const [-384.0, 0.0, 384.0]) {
          for (final y in const [-384.0, 0.0, 384.0]) {
            c
              ..save()
              ..translate(n.dx + x, n.dy + y)
              ..rotate(-.5)
              ..scale(1, .32);
            KodSahnesi.isik(
              c,
              Offset.zero,
              b,
              const Color(0xFFFFF2DC).withValues(alpha: a),
            );
            c.restore();
          }
        }
      }
    });
  }

  late final ui.Image _tane, _isil;

  void dispose() {
    _tane.dispose();
    _isil.dispose();
  }

  void ciz(Canvas c, Size b, double t) {
    void ser(ui.Image i, double k, double x, double y, BlendMode m, double a) {
      final d = Matrix4.identity()
        ..setEntry(0, 0, k)
        ..setEntry(1, 1, k)
        ..setEntry(0, 3, x)
        ..setEntry(1, 3, y);
      c.drawRect(
        Offset.zero & b,
        Paint()
          ..blendMode = m
          ..color = Colors.white.withValues(alpha: a)
          ..shader = ui.ImageShader(
            i,
            TileMode.repeated,
            TileMode.repeated,
            d.storage,
          ),
      );
    }

    ser(_tane, 1, 0, 0, BlendMode.srcOver, 1);
    ser(_isil, 1.5, t * 9, -t * 5, BlendMode.plus, .28);
    ser(_isil, 1.1, -t * 7, t * 4, BlendMode.plus, .20);
  }
}
