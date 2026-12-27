import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../model/is_durumu.dart';
import 'kod_sahnesi.dart';
import 'sahne.dart';

/// Minyatür fabrika: her ajan, banttan tuğla alıp ürünü kuran bir robot kolu.
/// İş ilerledikçe ürün tuğla tuğla yükselir; bitince drone gelip kaldırır.
/// Yöneten ajan ortadaki kuledir, işi yollardan kutuyla gönderir.
class FabrikaOyunu extends KodSahnesi {
  late Canvas c;
  double s = 40, ox = 0, oy = 0, _kutu = 0, _vinc = 0;
  Size _b = Size.zero;
  final _yer = <CanliIs, Offset>{};
  final _hedef = <CanliIs, Offset>{};
  final _parca = <_Parca>[];
  final _kondu = <CanliIs, int>{};
  int _duzen = 0;

  // --- yardımcılar: izometrik nokta, kutu, silindir, boru, top

  Offset p(double x, double y, double z) =>
      Offset(ox + (x - y) * .866 * s, oy + (x + y) * .5 * s - z * .95 * s);

  static Path _cok(List<Offset> n) => Path()..addPolygon(n, true);

  static ui.Shader _gr(Offset a, Offset b, Color r1, Color r2) =>
      ui.Gradient.linear(a, b, [r1, r2]);

  void kutu3(
    double x,
    double y,
    double z,
    double w,
    double d,
    double h,
    Color r, {
    bool dugme = false,
  }) {
    final a = p(x, y, z + h), b = p(x + w, y, z + h);
    final e = p(x + w, y + d, z + h), f = p(x, y + d, z + h);
    final b0 = p(x + w, y, z), e0 = p(x + w, y + d, z), f0 = p(x, y + d, z);
    // Küçük tuğlada düz renk yeter; büyük yüzeylerde ışık geçişi.
    final duz = w * s < 30;
    Paint boya(Offset m, Offset n, double k1, double k2) => duz
        ? (Paint()..color = ton(r, (k1 + k2) / 2))
        : (Paint()..shader = _gr(m, n, ton(r, k1), ton(r, k2)));
    c
      ..drawPath(_cok([f, e, e0, f0]), boya(f, f0, .80, .56))
      ..drawPath(_cok([e, b, b0, e0]), boya(b, b0, .60, .40))
      ..drawPath(_cok([a, b, e, f]), boya(a, e, 1.16, 1))
      ..drawPath(
        Path()
          ..moveTo(f.dx, f.dy)
          ..lineTo(e.dx, e.dy)
          ..lineTo(b.dx, b.dy),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(.6, s * .018)
          ..color = ton(r, 1.45, .55),
      );
    if (dugme) {
      final m = p(x + w / 2, y + d / 2, z + h), q = w * s * .30;
      c
        ..drawOval(
          Rect.fromCenter(center: m, width: q * 2, height: q * 1.16),
          Paint()..color = ton(r, .7),
        )
        ..drawOval(
          Rect.fromCenter(
            center: m - Offset(0, s * .05),
            width: q * 2,
            height: q * 1.16,
          ),
          Paint()..color = ton(r, 1.22),
        );
    }
  }

  void silindir(double x, double y, double z, double r, double h, Color k) {
    final a = p(x, y, z), b = p(x, y, z + h);
    final g = r * s * 1.2, e = g * .58;
    final ra = Rect.fromCenter(center: a, width: g * 2, height: e * 2);
    final rb = Rect.fromCenter(center: b, width: g * 2, height: e * 2);
    c
      ..drawPath(
        Path()
          ..addArc(ra, 0, math.pi)
          ..lineTo(b.dx - g, b.dy)
          ..arcTo(rb, math.pi, -math.pi, false)
          ..close(),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(a.dx - g, 0),
            Offset(a.dx + g, 0),
            [ton(k, .72), ton(k, 1.1), ton(k, .42)],
            const [0, .3, 1],
          ),
      )
      ..drawOval(
        rb,
        Paint()
          ..shader = _gr(
            rb.centerLeft,
            rb.centerRight,
            ton(k, 1.25),
            ton(k, .95),
          ),
      );
  }

  void golge(double x, double y, double rx, [double a = .35, double z = 0]) {
    final n = p(x, y, z);
    c
      ..save()
      ..translate(n.dx + s * .1, n.dy + s * .05)
      ..scale(rx * s * 1.25, rx * s * .72)
      ..drawCircle(
        Offset.zero,
        1,
        Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            1,
            [
              Color.fromRGBO(2, 3, 8, a),
              Color.fromRGBO(2, 3, 8, a * .7),
              const Color(0x00020308),
            ],
            const [0, .55, 1],
          ),
      )
      ..restore();
  }

  /// Kalın kol parçası: yuvarlak, ışıklı boru.
  void kol(Offset a, Offset b, double g1, double g2, Color r) {
    final d = b - a, l = math.max(.001, d.distance);
    final n = Offset(-d.dy / l, d.dx / l);
    final ust = n.dy > 0;
    c.drawPath(
      _cok([a + n * g1, b + n * g2, b - n * g2, a - n * g1]),
      Paint()
        ..shader = ui.Gradient.linear(
          a + n * g1,
          a - n * g1,
          ust ? [ton(r, .42), r, ton(r, 1.3)] : [ton(r, 1.3), r, ton(r, .42)],
          ust ? const [0, .7, 1] : const [0, .3, 1],
        ),
    );
    if (g1 < s * .1) return;
    final cz = Paint()..color = const Color(0x29000000);
    for (final u in const [.22, .78]) {
      final m = Offset.lerp(a, b, u)!, g = ara(g1, g2, u);
      c.drawLine(m + n * g, m - n * g, cz);
    }
  }

  void top(Offset n, double r, Color k) => c.drawCircle(
    n,
    r,
    Paint()
      ..shader = ui.Gradient.radial(
        n - Offset(r * .35, r * .4),
        r * 1.5,
        [ton(k, 1.6), k, ton(k, .4)],
        const [0, .36, 1],
      ),
  );

  // --- ürünler: (x, y, z, renk) · A ajanın rengi, K krem, D koyu, C cam

  static final _urunler = _urunYap();
  static List<List<(double, double, int, String)>> _urunYap() {
    final ev = <(double, double, int, String)>[];
    final ro = [...ev], rk = [...ev], ku = [...ev], ar = [...ev];
    for (var z = 0; z < 3; z++) {
      for (var y = 0; y < 4; y++) {
        for (var x = 0; x < 4; x++) {
          if (x > 0 && x < 3 && y > 0 && y < 3) continue;
          final cam =
              z == 1 && (x == 1 || y == 1 || y == 2) && (x == 3 || y == 3);
          final kapi = y == 3 && x == 2 && z < 2;
          ev.add((
            x + 0.0,
            y + 0.0,
            z,
            kapi
                ? 'D'
                : cam
                ? 'C'
                : 'K',
          ));
        }
      }
    }
    for (var k = 0; k < 2; k++) {
      for (var y = k; y < 4 - k; y++) {
        for (var x = 0; x < 4; x++) {
          ev.add((x + 0.0, y + 0.0, 3 + k, 'A'));
        }
      }
    }
    for (var y = 0; y < 3; y++) {
      for (var x = 0; x < 3; x++) {
        if (x != 1) ro.add((x + .5, y + .5, 0, 'D'));
      }
    }
    for (var z = 1; z < 4; z++) {
      for (var y = 0; y < 3; y++) {
        for (var x = 0; x < 3; x++) {
          if (x == 2 || y == 2 || z == 3) {
            ro.add((x + .5, y + .5, z, z == 2 && y == 2 && x == 1 ? 'C' : 'A'));
          }
        }
      }
    }
    for (var y = 0; y < 2; y++) {
      for (var x = 0; x < 2; x++) {
        ro
          ..add((x + 1.0, y + 1.0, 4, 'K'))
          ..add((x + 1.0, y + 1.0, 5, y == 1 ? 'C' : 'K'));
      }
    }
    ro.add((1.5, 1.5, 6, 'A'));
    for (final (x, y) in const [
      (0.0, 1.5),
      (3.0, 1.5),
      (1.5, 0.0),
      (1.5, 3.0),
    ]) {
      rk
        ..add((x, y, 0, 'D'))
        ..add((x, y, 1, 'A'));
    }
    for (var z = 0; z < 6; z++) {
      for (var y = 0; y < 2; y++) {
        for (var x = 0; x < 2; x++) {
          rk.add((
            x + 1.0,
            y + 1.0,
            z,
            z == 3 && (x == 1 || y == 1)
                ? 'C'
                : z == 1 || z == 5
                ? 'A'
                : 'K',
          ));
        }
      }
    }
    rk
      ..add((1.5, 1.5, 6, 'A'))
      ..add((1.5, 1.5, 7, 'K'));
    for (var z = 0; z < 7; z++) {
      final n = z < 3 ? 3 : 2, o = z < 3 ? .5 : 1.0;
      for (var y = 0; y < n; y++) {
        for (var x = 0; x < n; x++) {
          final dis = x == n - 1 || y == n - 1;
          if (dis || z == 2 || z == 6) {
            ku.add((
              x + o,
              y + o,
              z,
              (x + y + z).isOdd && dis
                  ? 'C'
                  : z == 2 || z == 6
                  ? 'A'
                  : 'K',
            ));
          }
        }
      }
    }
    ku.add((1.5, 1.5, 7, 'A'));
    for (final (x, y) in const [
      (0.0, 0.0),
      (3.0, 0.0),
      (0.0, 3.0),
      (3.0, 3.0),
    ]) {
      ar.add((x, y, 0, 'D'));
    }
    for (var x = 0; x < 4; x++) {
      for (var y = 0; y < 4; y++) {
        ar.add((x + 0.0, y + 0.0, 1, 'A'));
      }
    }
    for (final z in const [2, 3]) {
      for (var y = 0; y < 3; y++) {
        for (var x = 0; x < 3; x++) {
          ar.add((
            x + .5,
            y + .5,
            z,
            z == 3
                ? 'A'
                : x == 2 || y == 2
                ? 'C'
                : 'K',
          ));
        }
      }
    }
    for (final l in [ev, ku, ro, rk, ar]) {
      l.sort((a, b) {
        final z = a.$3.compareTo(b.$3);
        return z != 0 ? z : (a.$1 + a.$2).compareTo(b.$1 + b.$2);
      });
    }
    return [ev, ku, ro, rk, ar];
  }

  static const _tugla = .40;
  static const _krem = Color(0xFFF1ECE2), _koyu = Color(0xFF3A4050);
  static Color _renk(String k, Color a) => switch (k) {
    'A' => a,
    'K' => const Color(0xFFEFE6D6),
    'C' => const Color(0xFF8FD3FF),
    _ => const Color(0xFF3A3F4C),
  };

  // --- dizilim (ekrandaki yön → izometrik)

  static Offset _iso(double a, double b) =>
      Offset(a / 1.732 + b, b - a / 1.732);

  final _alanlar = <Rect>[];

  void _diz(Size b) {
    _hedef.clear();
    _alanlar.clear();
    final l0 = kalanlar, n = l0.length;
    final dik = b.height - ustPay - altPay > b.width * 1.05;
    if (sef != null) {
      const yatay = [
        (-8.2, -2.0),
        (7.2, -2.6),
        (8.0, 3.6),
        (-7.6, 4.2),
        (.2, 5.6),
      ];
      const dikey = [
        (-3.9, -8.4),
        (3.2, -7.2),
        (-4.0, 4.8),
        (3.0, 6.4),
        (-.6, 12.4),
      ];
      if (n <= 5) {
        for (final (i, x) in l0.indexed) {
          final (u, v) = (dik ? dikey : yatay)[i];
          _hedef[x] = _iso(u, v);
        }
      } else {
        // Kalabalıkta kulenin çevresinde elips.
        for (final (i, x) in l0.indexed) {
          final a = (i + .5) / n * 2 * math.pi - math.pi / 2;
          final r = math.max(1.0, n / 8);
          _hedef[x] = _iso(
            math.cos(a) * (dik ? 6.2 : 13) * r,
            math.sin(a) * (dik ? 12 : 6.6) * r,
          );
        }
      }
      return;
    }
    if (n == 1) {
      _hedef[l0.first] = Offset.zero;
      return;
    }
    final grup = <String, List<CanliIs>>{};
    for (final x in l0) {
      (grup[x.is_.projeKimligi] ??= []).add(x);
    }
    // Her proje kendi alanında; alanlar yan yana (dikte alt alta).
    var kay = 0.0;
    for (final g in grup.values) {
      final sutun = g.length <= 2 ? 1 : (g.length / 3).ceil();
      var son = 0.0;
      final l = <Offset>[];
      for (final (i, x) in g.indexed) {
        final sat = i ~/ sutun, st = i % sutun;
        final o = dik
            ? Offset(sat * 7.4 + 0, kay + st * 9.0)
            : Offset(kay + st * 7.6, sat * 7.6);
        _hedef[x] = o;
        l.add(o);
        son = math.max(son, dik ? st * 9.0 : st * 7.6);
      }
      if (grup.length > 1) {
        _alanlar.add(
          Rect.fromLTRB(
            l.map((v) => v.dx).reduce(math.min) - 2.7,
            l.map((v) => v.dy).reduce(math.min) - 4.4,
            l.map((v) => v.dx).reduce(math.max) + 3,
            l.map((v) => v.dy).reduce(math.max) + 3,
          ),
        );
      }
      kay += son + (dik ? 9.4 : 7.4);
    }
  }

  @override
  void adim(double dt, Size b) {
    final d = Object.hash(
      b,
      ustPay,
      altPay,
      sef,
      Object.hashAll([
        for (final x in kalanlar) Object.hash(x, x.is_.projeKimligi),
      ]),
    );
    _yer.removeWhere((k, _) => !isler.contains(k));
    _kondu.removeWhere((k, _) => !isler.contains(k));
    if (d != _duzen) {
      _duzen = d;
      _diz(b);
    }
    final v = 1 - math.exp(-dt * 3);
    _hedef.forEach((x, h) {
      final y = _yer[x];
      _yer[x] = y == null ? h : y + (h - y) * v;
    });
    // Sahne ekrana tam otursun.
    var x0 = 9e9, x1 = -9e9, y0 = 9e9, y1 = -9e9;
    for (final n in [
      ..._hedef.values,
      if (sef != null || isler.isEmpty) Offset.zero,
    ]) {
      final a = (n.dx - n.dy) * .866, q = (n.dx + n.dy) * .5;
      x0 = math.min(x0, a - 3.7);
      x1 = math.max(x1, a + 4.7);
      y0 = math.min(y0, q - 5.2);
      y1 = math.max(y1, q + 2.8);
    }
    final ust = ustPay + 6, alt = altPay + 14;
    final h = math.min(
      math.min(b.width / (x1 - x0), (b.height - ust - alt) / (y1 - y0)),
      132.0,
    );
    final ilk = _kutu == 0 || _b != b;
    _b = b;
    _kutu = ilk ? h : ara(_kutu, h, v);
    s = _kutu * (1 + .012 * math.sin(zaman * .3));
    final nx = b.width / 2 - (x0 + x1) / 2 * h + 5 * math.sin(zaman * .23);
    final ny = ust + (b.height - ust - alt) / 2 - (y0 + y1) / 2 * h;
    ox = ilk ? nx : ara(ox, nx, v);
    oy = ilk ? ny : ara(oy, ny, v);
    if (sef != null) {
      final y = sozlu == null
          ? const Offset(3, 0)
          : _yer[sozlu] ?? const Offset(3, 0);
      final f =
          (math.atan2(y.dy, y.dx) - _vinc + 3 * math.pi) % (2 * math.pi) -
          math.pi;
      _vinc += f * (1 - math.exp(-dt * 2));
    }
    for (final k in _parca) {
      k
        ..o -= dt
        ..x += k.h * dt
        ..y += k.v * dt
        ..v += 13 * s * dt;
    }
    _parca.removeWhere((k) => k.o <= 0);
  }

  @override
  Rect? alan(CanliIs x) {
    if (identical(x, sef)) {
      return Rect.fromCenter(
        center: p(0, 0, 1.6),
        width: s * 4.4,
        height: s * 6,
      );
    }
    final y = _yer[x];
    if (y == null) return null;
    return Rect.fromCenter(
      center: p(y.dx, y.dy, 1.4),
      width: s * 6,
      height: s * 5.6,
    );
  }

  // --- çizim

  @override
  void sahneCiz(Canvas canvas, Size b) {
    c = canvas;
    final w = b.width, h = b.height;
    c.drawRect(
      Offset.zero & b,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(w * .5, h * .42),
          math.max(w, h) * .75,
          const [Color(0xFF3A4258), Color(0xFF222838), Color(0xFF0F121B)],
          const [0, .55, 1],
        ),
    );
    final iz = Paint()..color = const Color(0x09FFFFFF);
    for (var i = -30.0; i <= 30; i += 2) {
      c
        ..drawLine(p(i, -30, 0), p(i, 30, 0), iz)
        ..drawLine(p(-30, i, 0), p(30, i, 0), iz);
    }
    for (final (k, r) in _alanlar.indexed) {
      final renk = const [
        Color(0xFF508CFF),
        Color(0xFFFF8C3C),
        Color(0xFF4DD08A),
        Color(0xFFB07BFF),
      ][k % 4];
      final n = [
        p(r.left, r.top, 0),
        p(r.right, r.top, 0),
        p(r.right, r.bottom, 0),
        p(r.left, r.bottom, 0),
      ];
      c.drawPath(_cok(n), Paint()..color = renk.withValues(alpha: .11));
      final cz = Paint()
        ..strokeWidth = 1.5
        ..color = ton(renk, 1.3, .5);
      for (var i = 0; i < 4; i++) {
        final a = n[i], q = n[(i + 1) % 4], l = (q - a).distance;
        for (var u = 0.0; u < l; u += 13) {
          c.drawLine(
            Offset.lerp(a, q, u / l)!,
            Offset.lerp(a, q, math.min(1, (u + 7) / l))!,
            cz,
          );
        }
      }
    }
    if (sef != null) {
      for (final x in isler) {
        final yer = _yer[x];
        if (yer == null || x.is_.ana != sef!.is_.kimlik) continue;
        final u = identical(x, sozlu) ? (zaman - sozAni - 1.6) / 1.5 : -1.0;
        _yol(yer, x.renk, sozGeri ? 1 - u : u);
      }
    }
    final sira = [
      for (final x in isler)
        if (_yer[x] case final y?) (y.dx + y.dy, () => _istasyon(x, y)),
      if (sef != null) (0.0, _merkez),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final q in sira) {
      q.$2();
    }
    for (final k in _parca) {
      final a = kis(k.o / k.i);
      if (k.konfeti) {
        c
          ..save()
          ..translate(k.x, k.y)
          ..rotate(k.o * 9 + k.h)
          ..drawRect(
            Rect.fromLTWH(-4, -2, 8, 4 * math.cos(k.o * 14).abs()),
            Paint()..color = k.r.withValues(alpha: a),
          )
          ..restore();
      } else {
        c.drawCircle(
          Offset(k.x, k.y),
          s * .035 + 1,
          Paint()..color = ton(k.r, 1.4, a),
        );
      }
    }
  }

  void _istasyon(CanliIs x, Offset yer) {
    final (bx0, by0) = (yer.dx, yer.dy);
    final o = kis(x.yas / .6) * (x.gidiyor ? kis(x.p * 4) : 1);
    final u = _urunler[(x.no + x.tur) % _urunler.length], n = u.length;
    final v = x.p * n;
    final bitti = x.bitti && x.p > .999;
    final bekl = !x.is_.suruyor && !x.bitti;
    final k = bitti ? n : math.min(n - 1, v.floor());
    // Adımlar arasında kol boş durmaz: tuğlayı kaldırıp getirir, sonra koyar.
    final f = bitti ? 1.0 : v - v.floor();
    final gb = x.bitis, uc = math.max(0.0, gb - 2.2), t = zaman;
    final (xx, yy) = (bx0, by0);
    if (o < .99) {
      c
        ..save()
        ..translate(0, (1 - yum(o)) * s * 1.4);
    }
    golge(xx + .2, yy + .4, 3.3, .5 * o);
    kutu3(xx - 2, yy - 2, 0, 4, 4, .28, const Color(0xFF343B4D));
    kutu3(
      xx - 1.15,
      yy - 1.05,
      .28,
      2.5,
      2.5,
      .16,
      bitti ? const Color(0xFFE9F7EE) : const Color(0xFF5A6379),
    );
    // Drone gelince biten ürünü kaldırır, havada sergiler.
    final yz = 1.15 * yum(uc / 2.2) + (uc > 0 ? .07 * math.sin(uc * 1.5) : 0.0);
    final bx = xx - .72, by = yy - .62, tz = .44;
    golge(
      xx + .1,
      yy + .15,
      1.5 + math.min(yz, 8) * .05,
      .32 * math.max(0, 1 - yz * .12),
      .45,
    );
    final kx = xx - 1.62, ky = yy - .55;
    silindir(kx, ky, .28, .46, .5, const Color(0xFF2A2F3D));
    silindir(kx, ky, .78, .34, .34, x.renk);
    {
      for (var i = 0; i < k; i++) {
        final (q, w, z, r) = u[i];
        var ustu = false, onu = false, sagi = false;
        for (var j = i + 1; j < k; j++) {
          final e = u[j];
          final dx = e.$1 - q, dy = e.$2 - w;
          if (e.$3 == z + 1 && dx.abs() < .9 && dy.abs() < .9) ustu = true;
          if (e.$3 == z && dx == 0 && dy == 1) onu = true;
          if (e.$3 == z && dx == 1 && dy == 0) sagi = true;
        }
        // Tamamen örtülü tuğla çizilmez.
        if (ustu && onu && sagi) continue;
        kutu3(
          bx + q * _tugla,
          by + w * _tugla,
          tz + z * _tugla + yz,
          _tugla,
          _tugla,
          _tugla,
          _renk(r, x.renk),
          dugme: !ustu,
        );
      }
    }
    final al = (xx + 1.75, yy - 1.5, .62);
    final hz = u[math.min(k, n - 1)];
    final he = (
      bx + (hz.$1 + .5) * _tugla,
      by + (hz.$2 + .5) * _tugla,
      tz + (hz.$3 + 1) * _tugla,
    );
    double ux, uy, uz;
    var tut = false;
    if (bitti) {
      final q = yum(math.min(1, gb / .7));
      ux = ara(he.$1, xx - .3, q);
      uy = ara(he.$2, yy - .9, q);
      uz = ara(
        he.$3 + .1,
        3.9 + (gb < 2.6 ? .28 * math.sin(t * 7) : .05 * math.sin(t * 1.4)),
        q,
      );
    } else if (bekl) {
      ux = xx - .7;
      uy = yy + .3;
      uz = 4.35 + .07 * math.sin(t * 2.2);
      tut = true;
    } else if (f < .16) {
      final q = yum(f / .16);
      ux = k == 0 ? al.$1 : ara(he.$1, al.$1, q);
      uy = k == 0 ? al.$2 : ara(he.$2, al.$2, q);
      uz = k == 0
          ? al.$3 + 1.7 - q
          : ara(he.$3 + .5, al.$3 + .7, q) + .5 * math.sin(q * math.pi);
    } else if (f < .36) {
      final q = f < .26 ? yum((f - .16) / .10) : 1 - yum((f - .26) / .10);
      ux = al.$1;
      uy = al.$2;
      uz = al.$3 + .7 - .48 * q;
      tut = f > .26;
    } else if (f < .76) {
      final q = yum((f - .36) / .40);
      ux = ara(al.$1, he.$1, q);
      uy = ara(al.$2, he.$2, q);
      uz = ara(al.$3 + .7, he.$3 + .55, q) + .9 * math.sin(q * math.pi);
      tut = true;
    } else {
      final q = f < .88 ? yum((f - .76) / .12) : 1 - yum((f - .88) / .12);
      ux = he.$1;
      uy = he.$2;
      uz = he.$3 + .55 - .5 * q;
      tut = f < .88;
      if (f > .87 && f < .95 && _kondu[x] != k) {
        _kondu[x] = k;
        final n = p(he.$1, he.$2, he.$3 - _tugla);
        for (var i = 0; i < 9; i++) {
          _parca.add(
            _Parca(
              n,
              (rnd(i + k) - .5) * 5 * s,
              -(1 + 3 * rnd(i * 3 + k)) * s,
              .5,
              x.renk,
            ),
          );
        }
      }
    }
    if (!bitti && !bekl) {
      // Yeni adım beklerken de canlı: hafifçe salınır.
      uz += .035 * math.sin(t * 2.6 + x.no);
      ux += .02 * math.sin(t * 1.7 + x.no);
    }
    // Bant ve üstünde gelen tuğlalar.
    kutu3(xx + 1.35, yy - 3.5, 0, .82, 2.3, .42, const Color(0xFF2B3040));
    final bant = Paint()
      ..strokeWidth = s * .05
      ..color = const Color(0x21FFFFFF);
    for (var q = 0; q < 9; q++) {
      final e = ((q + t * (x.is_.suruyor ? 1.1 : 0)) % 9) / 9;
      c.drawLine(
        p(xx + 1.42, yy - 3.5 + e * 2.3, .425),
        p(xx + 2.1, yy - 3.5 + e * 2.3, .425),
        bant,
      );
    }
    final son = k + (f > .26 && !bitti ? 1 : 0);
    for (var q = 2; q >= 0; q--) {
      final i = son + q;
      if (i >= n || bitti) continue;
      final g = q - (f > .26 ? yum((f - .26) / .5) - 1 : 0);
      if (g > 2.5) continue;
      kutu3(
        al.$1 - _tugla / 2,
        al.$2 - _tugla / 2 - g * .74,
        .43,
        _tugla,
        _tugla,
        _tugla,
        _renk(u[i].$4, x.renk),
        dugme: true,
      );
    }
    _kolCiz(x, kx, ky, ux, uy, uz, tut, _renk(hz.$4, x.renk));
    // Durum lambası.
    final lp = p(xx - 1.75, yy + 1.7, .28), l = lp - Offset(0, s * .95);
    final hata = x.is_.hal == IsHali.hata;
    final lr = bekl ? (hata ? hataRengi : bekleyenRenk) : x.renk;
    final yan = bekl ? .55 + .45 * math.sin(t * 5) : .8;
    kol(lp, l, s * .05, s * .05, const Color(0xFF8B93A7));
    KodSahnesi.isik(c, l, s * (bekl ? 1.5 : .7), ton(lr, 1.3, yan * .8), lr);
    top(l, s * .13, lr);
    if (x.is_.hal == IsHali.dusunuyor) {
      for (var i = 0; i < 3; i++) {
        final q = .5 + .5 * math.sin(t * 4 - i * .9);
        c.drawCircle(
          p(xx, yy, 3.9) + Offset((i - 1) * s * .34, -s * .12 * q),
          s * .10,
          Paint()..color = Colors.white.withValues(alpha: .4 + .55 * q),
        );
      }
    }
    if (bitti && gb > .8) {
      final g = gb < 2.2 ? yum((gb - .8) / 1.4) : 1.0;
      final tp = tz + (u[n - 1].$3 + 1) * _tugla;
      final dz = ara(9, tp + .45, g) + yz;
      _drone(xx + .08, yy + .18, dz, x.renk, dz - tp - yz, g >= 1);
    }
    if (bitti && gb < .3 && _kondu[x] != -1) {
      _kondu[x] = -1;
      final n = p(xx, yy, 2.4);
      for (var i = 0; i < 46; i++) {
        _parca.add(
          _Parca(
            n,
            (rnd(i) - .5) * 9 * s,
            -(2 + 6 * rnd(i * 7)) * s,
            1.5,
            [x.renk, Colors.white, const Color(0xFFFFD45E)][i % 3],
            true,
          ),
        );
      }
    }
    if (o < .99) c.restore();
  }

  void _kolCiz(
    CanliIs x,
    double kx,
    double ky,
    double ux,
    double uy,
    double uzz,
    bool tut,
    Color yuk,
  ) {
    const z0 = 1.25, l1 = 2.35, l2 = 2.15;
    final dx = ux - kx, dy = uy - ky;
    final r = math.max(.01, math.sqrt(dx * dx + dy * dy));
    final uz = uzz + .42;
    final d = math.min(l1 + l2 - .02, math.sqrt(r * r + (uz - z0) * (uz - z0)));
    final a0 = math.atan2(uz - z0, r);
    final a1 =
        a0 + math.acos(kis((l1 * l1 + d * d - l2 * l2) / (2 * l1 * d), -1, 1));
    final ex = l1 * math.cos(a1), ez = z0 + l1 * math.sin(a1);
    final o = p(kx, ky, z0), e = p(kx + dx / r * ex, ky + dy / r * ex, ez);
    final w = p(ux, uy, uz), m = p(ux, uy, uzz);
    // Kolun yerdeki gölgesi.
    final g0 = p(kx + .5, ky + .9, .45), g2 = p(ux + .4, uy + .5, .45);
    final g1 = p(kx + dx / r * ex + .5, ky + dy / r * ex + .9, .45);
    final gy = Path()
      ..moveTo(g0.dx, g0.dy)
      ..lineTo(g1.dx, g1.dy)
      ..lineTo(g2.dx, g2.dy);
    for (final (k, a) in const [(.40, .06), (.28, .08), (.16, .09)]) {
      c.drawPath(
        gy,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = s * k
          ..color = Color.fromRGBO(5, 7, 13, a),
      );
    }
    kol(o, e, s * .23, s * .18, _krem);
    top(o, s * .30, x.renk);
    kol(e, w, s * .17, s * .12, _krem);
    top(e, s * .24, x.renk);
    top(w, s * .15, _koyu);
    kol(w, m, s * .07, s * .07, const Color(0xFF596175));
    final ac = _tugla * (tut ? .5 : .72);
    final a = p(ux - ac, uy + ac, uzz), b = p(ux + ac, uy - ac, uzz);
    if (tut) {
      kutu3(
        ux - _tugla / 2,
        uy - _tugla / 2,
        uzz - _tugla,
        _tugla,
        _tugla,
        _tugla,
        yuk,
        dugme: true,
      );
    }
    final el = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = s * .1
      ..color = _koyu;
    c
      ..drawLine(a, m, el)
      ..drawLine(m, b, el);
    el.strokeWidth = s * .075;
    for (final q in [a, b]) {
      c.drawLine(q, q + Offset(0, s * .24), el);
    }
  }

  void _drone(double x, double y, double z, Color r, double ip, bool bagli) {
    final m = p(x, y, z), a = p(x, y, z - ip);
    if (bagli) {
      final t = Paint()
        ..strokeWidth = 1.2
        ..color = const Color(0xB3E6EBF5);
      for (final k in const [-.5, .5]) {
        c.drawLine(m, a + Offset(k * s, 0), t);
      }
    }
    for (final (i, (dx, dy)) in const [
      (-.62, -.62),
      (.62, -.62),
      (-.62, .62),
      (.62, .62),
    ].indexed) {
      final q = p(x + dx, y + dy, z + .12), n = q - Offset(0, s * .06);
      kol(m, q, s * .06, s * .045, const Color(0xFF5B6478));
      top(q, s * .08, const Color(0xFF2A2F3D));
      c.drawOval(
        Rect.fromCenter(center: n, width: s * .92, height: s * .5),
        Paint()..color = const Color(0x33D2E1FF),
      );
      final w = zaman * 31 + i;
      final u = Offset(math.cos(w) * s * .44, math.sin(w) * s * .24);
      c.drawLine(
        n - u,
        n + u,
        Paint()
          ..strokeWidth = 1.4
          ..color = const Color(0x80FFFFFF),
      );
    }
    kutu3(x - .27, y - .27, z - .1, .54, .54, .26, const Color(0xFFEEF0F5));
    top(p(x + .27, y + .1, z + .02), s * .06, r);
  }

  /// Yöneten ajanın kulesi.
  void _merkez() {
    final f = sef!, t = zaman, r = f.renk;
    golge(0, 0, 3.1, .55);
    kutu3(-1.7, -1.7, 0, 3.4, 3.4, .3, const Color(0xFF3D455A));
    kutu3(-1.25, -1.25, .3, 2.5, 2.5, .3, r);
    silindir(0, 0, .6, .82, 1.5, const Color(0xFFE9E4D8));
    for (var i = 0; i < 9 && isler.isNotEmpty; i++) {
      final a = i / 9 * 2 * math.pi + t * .5, k = math.sin(a + .78);
      if (k < -.05) continue;
      final w = s * .22 * math.cos(a - .78).abs() + 2;
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: p(math.cos(a) * .98, math.sin(a) * .98, 1.35),
            width: w,
            height: s * .6,
          ),
          const Radius.circular(3),
        ),
        Paint()
          ..color = ton(
            isler[i % isler.length].renk,
            1.2,
            kis(.35 + .6 * k * (.6 + .4 * math.sin(t * 3 + i * 2))),
          ),
      );
    }
    silindir(0, 0, 2.1, 1, .22, const Color(0xFF343B4D));
    silindir(0, 0, 2.32, .5, .4, r);
    final ca = math.cos(_vinc), sa = math.sin(_vinc);
    final uc = p(ca * 2.5, sa * 2.5, 3.5), k = p(0, 0, 3.1);
    final u = sozlu != null ? t - sozAni : 9.0;
    final d = u < 1.6 ? yum(u / .9) : 1 - yum((u - 1.6) / .7);
    final y = p(ca * 2.5, sa * 2.5, 3.5 - 2.7 * d - .25);
    kol(p(-ca, -sa, 3.2), k, s * .2, s * .16, const Color(0xFF596175));
    kol(k, uc, s * .17, s * .09, _krem);
    top(k, s * .28, r);
    c.drawLine(
      uc,
      y,
      Paint()
        ..strokeWidth = 1.4
        ..color = const Color(0xCCEBEEF5),
    );
    top(y, s * .09, _koyu);
    final m = p(0, 0, 4), bek = !f.is_.suruyor && !f.bitti;
    final lr = f.bekliyor ? bekleyenRenk : r;
    kol(p(0, 0, 3.2), m, s * .04, s * .03, const Color(0xFF8B93A7));
    KodSahnesi.isik(
      c,
      m,
      s * (bek ? 1.9 : 1.3),
      ton(lr, 1.3, .55 + (bek ? .35 : .2) * math.sin(t * (bek ? 5 : 2.5))),
      lr,
    );
    top(m, s * .12, lr);
  }

  /// Kuleden istasyona akan yol; [akt] 0…1 iken üstünde iş kutusu gider.
  void _yol(Offset b, Color r, double akt) {
    final l = math.max(.01, b.distance);
    final n = Offset(-b.dy / l * .42, b.dx / l * .42);
    Offset q(double u, double k, [double z = .1]) =>
        p(b.dx * u + n.dx * k, b.dy * u + n.dy * k, z);
    c
      ..drawPath(
        _cok([q(0, 1.25, 0), q(1, 1.25, 0), q(1, -1.25, 0), q(0, -1.25, 0)]),
        Paint()..color = const Color(0xFF262C3B),
      )
      ..drawPath(
        _cok([q(0, 1), q(1, 1), q(1, -1), q(0, -1)]),
        Paint()..color = const Color(0xFF394157),
      );
    final m = (l * 1.8).round(), ok = Path();
    for (var i = 0; i < m; i++) {
      final u = ((i + zaman * .9) % m) / m;
      final a = q(u, .55), o = q(math.min(1, u + .22 / l), 0), e = q(u, -.55);
      ok
        ..moveTo(a.dx, a.dy)
        ..lineTo(o.dx, o.dy)
        ..lineTo(e.dx, e.dy);
    }
    c.drawPath(
      ok,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * .05
        ..color = ton(r, 1.2, .5),
    );
    if (akt < 0 || akt > 1) return;
    final x = b.dx * akt, y = b.dy * akt;
    golge(x, y, .7, .5, .1);
    kutu3(x - .34, y - .34, .12, .68, .68, .52, r);
    KodSahnesi.isik(c, p(x, y, .66), s, ton(r, 1.4, .5), r);
  }

  @override
  void etiketleriCiz(Canvas c, Size b) {
    final kisa = isler.length > 3 && b.width < 560;
    final en = math.min(210.0, s * olcek * 5.4 + 40);
    for (final x in isler) {
      final y = _yer[x];
      if (y == null) continue;
      kutu(
        c,
        b,
        x,
        ekran(p(y.dx + .4, y.dy + 2.7, 0), b),
        kisa: kisa,
        en: math.max(110, en),
      );
    }
    if (sef != null) {
      kutu(
        c,
        b,
        sef!,
        ekran(p(.9, 1.9, 0), b),
        kisa: kisa,
        en: math.max(110, en),
      );
    }
  }
}

/// Kıvılcım ya da kâğıt parçası.
class _Parca {
  _Parca(Offset n, this.h, this.v, this.o, this.r, [this.konfeti = false])
    : x = n.dx,
      y = n.dy,
      i = o;
  double x, y, v, o;
  final double h, i;
  final Color r;
  final bool konfeti;
}
