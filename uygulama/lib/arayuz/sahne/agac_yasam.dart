part of 'agac_sahnesi.dart';

/// Ağacın çevresindeki yaşam. Her canlı gerçek bir şeyi anlatır:
/// çiçek = yazılan dosya, yağmur = çalışan komut, fırtına = hata,
/// gökkuşağı = biten iş, uzağa uçan kuş = webde arama, baykuş = yöneten ajan.
extension _Yasam on AgacOyunu {
  // --- olaylar

  void _olayBak(_Dal d, _Agac a) {
    final x = d.c.is_;
    final ilk = d.adimNo < 0;
    if (!ilk && d.adimNo == x.adim && d.ne == x.ne) return;
    d
      ..adimNo = x.adim
      ..ne = x.ne
      ..sozAni = zaman + (ilk ? .8 : 0);
    if (ilk) {
      // Önceki adımların izi: açılınca bahçe boş durmasın.
      for (var i = 0; i < math.min(6, x.adim ~/ 5); i++) {
        a.ek('#${d.c.no}/$i', d.c, zaman + .4 + i * .35);
      }
    }
    if (!x.suruyor) return;
    final k = d.kus;
    if (x.eylem == 'yaz') {
      final c = a.ek(x.dosya ?? '#${d.c.no}/yaz', d.c, zaman + 2.5)
        ..nabiz = zaman;
      if (k.gorev == 0) {
        k
          ..gorev = 1
          ..cicek = c;
      }
    } else if (x.eylem == 'web' && k.gorev == 0) {
      k
        ..gorev = 3
        ..gorevSonu = zaman + 5.5;
    }
  }

  void _yasamYurut(double dt, Size b) {
    for (final a in _agaclar) {
      var komut = false, hata = false, bitti = false, enP = 0.0;
      for (final d in a.dallar) {
        final x = d.c.is_;
        komut |= x.eylem == 'komut' && x.hal == IsHali.calisiyor;
        hata |= x.hal == IsHali.hata;
        if (d.c.bitis > 0 && d.c.bitis < .3) bitti = true;
        enP = math.max(enP, d.c.p);
      }
      if (a.ad == '#sef') hata |= sef?.is_.hal == IsHali.hata;
      // Komut boyunca sağanak; uzun sürerse arada güneş açar.
      if (komut && zaman > a.gunes) {
        a
          ..yagmurSonu = zaman + 8
          ..gunes = zaman + 20;
      }
      final yag = hata || zaman < a.yagmurSonu ? 1.0 : 0.0;
      a
        ..yagmur += (yag - a.yagmur) * (1 - math.exp(-dt * .9))
        ..firtina += ((hata ? 1 : 0) - a.firtina) * (1 - math.exp(-dt * .9));
      if (bitti) a.kusak = zaman;
      if (a.firtina > .6 && zaman > a.simsek + 5 + 4 * rnd(a.simsek)) {
        a.simsek = zaman;
      }
      final g = a.ad == '#sef' ? math.max(.8, yum(enP * 1.7)) : yum(enP * 1.7);
      a.gel += (g - a.gel) * (1 - math.exp(-dt * 1.5));
      for (final c in a.cicekler.values) {
        c
          ..x = (a.x + c.dx * a.al).clamp(
            a.orta - a.en / 2 + 10,
            math.max(a.orta - a.en / 2 + 10, a.orta + a.en / 2 - 10),
          )
          ..y = _zemin + 3 + c.dy * 20
          ..boy = (a.al * (.05 + .035 * c.dy)).clamp(13.0, 34.0)
          ..o +=
              ((zaman > c.dogum && !c.soluyor ? 1 : 0) - c.o) *
              (1 - math.exp(-dt * 2.2));
      }
      a.cicekler.removeWhere((_, c) => c.soluyor && c.o < .03);
    }
    for (final p in _parlak) {
      p.t += dt;
    }
    _parlak.removeWhere((p) => p.t > 1.1);
    _kelebekYurut(dt, b);
  }

  void _parla(double x, double y) {
    if (_parlak.length < 8) _parlak.add(_Parlak(x, y));
  }

  // --- kelebekler

  void _kelebekYurut(double dt, Size b) {
    final cic = <(_Cicek, _Agac)>[
      for (final a in _agaclar)
        for (final c in a.cicekler.values)
          if (c.o > .7) (c, a),
    ];
    var bitti = 0;
    for (final d in _dallar.values) {
      if (d.c.bitti) bitti++;
    }
    final gece = _saat < 5.5 || _saat > 20.5;
    final n = math.min(9, 1 + cic.length ~/ 2 + bitti * 2) ~/ (gece ? 2 : 1);
    while (_kelebekler.length < n) {
      final i = _kelebekSira++;
      _kelebekler.add(
        _Kelebek(
          rnd(i) < .5 ? -20 : b.width + 20,
          _zemin * (.4 + .5 * rnd(i + 7)),
          cic.isEmpty
              ? const Color(0xFFFFD36B)
              : cic[(rnd(i * 5) * cic.length).floor()].$1.renk,
          rnd(i * 3) * 6,
        ),
      );
    }
    for (final (i, k) in _kelebekler.indexed) {
      final fazla = i >= n;
      if (zaman > k.son) {
        final s = zaman * 7 + k.f;
        k
          ..son = zaman + 4 + 5 * rnd(s)
          ..cicek = null
          ..dal = null;
        final a = _agaclar.isEmpty
            ? null
            : _agaclar[(rnd(s + 1) * _agaclar.length).floor()];
        final kuru = cic.where((c) => c.$2.yagmur < .3).toList();
        if (fazla) {
          k
            ..hx = b.width + 60
            ..hy = _zemin * .3;
        } else if (kuru.isNotEmpty && rnd(s + 2) < .75) {
          k.cicek = kuru[(rnd(s + 3) * kuru.length).floor()].$1;
        } else if (a != null && a.dallar.isNotEmpty) {
          // Yağmurda yaprakların altına saklanır.
          final d = a.dallar[(rnd(s + 4) * a.dallar.length).floor()];
          k
            ..dal = d
            ..parca = d.uc;
        } else {
          k
            ..hx = b.width * rnd(s + 5)
            ..hy = _zemin * (.55 + .35 * rnd(s + 6));
        }
      }
      if (k.cicek case final c?) {
        k
          ..hx = c.x + c.sal
          ..hy = c.y - c.boy * c.o - 3;
      } else if (k.dal case final d?) {
        k
          ..hx = d.x1[k.parca]
          ..hy = d.y1[k.parca] - 4;
      }
      final dx = k.hx - k.x, dy = k.hy - k.y;
      final l = math.sqrt(dx * dx + dy * dy);
      final u = l > 7;
      k.uc += ((u ? 1 : 0) - k.uc) * (1 - math.exp(-dt * 6));
      if (l > .5) {
        final v = math.min(l, (u ? 34 + l * .55 : l * 5) * dt);
        k
          ..x += dx / l * v
          ..y += dy / l * v;
      }
      if (u) {
        k
          ..x += math.sin(zaman * 3.1 + k.f) * 26 * dt
          ..y += math.sin(zaman * 5.3 + k.f * 2) * 44 * dt;
        k.yon += ((dx / math.max(l, 1)) * .6 - k.yon) * (1 - math.exp(-dt * 4));
      }
    }
    _kelebekler.removeWhere((k) => k.x > b.width + 40 && k.hx > b.width + 40);
  }

  void _kelebekCiz(Canvas c, double b) {
    for (final k in _kelebekler) {
      final cirp = k.uc > .3
          ? math.sin(zaman * 19 + k.f)
          : math.sin(zaman * 1.9 + k.f) * .8;
      final p = Paint()..color = ton(k.renk, 1.22);
      final q = Paint()..color = ton(k.renk, .55);
      c.save();
      c.translate(k.x, k.y);
      c.rotate(k.yon);
      c.scale(b / 20);
      for (final s in const [-1.0, 1.0]) {
        c.save();
        c.scale(s * (.32 + .68 * cirp.abs()), 1);
        c.drawPath(_kanatYol, q);
        c.scale(.82);
        c.drawPath(_kanatYol, p);
        c.drawCircle(
          const Offset(8, -7),
          2.1,
          Paint()..color = const Color(0xD9FFFFFF),
        );
        c.restore();
      }
      c.drawOval(
        Rect.fromCenter(center: const Offset(0, -1), width: 2.6, height: 14),
        Paint()..color = const Color(0xFF241A20),
      );
      c.restore();
    }
  }

  static final _kanatYol = Path()
    ..moveTo(0, -2)
    ..quadraticBezierTo(4, -17, 14, -14)
    ..quadraticBezierTo(17, -4, 1, 0)
    ..quadraticBezierTo(14, 1, 10, 10)
    ..quadraticBezierTo(4, 14, 0, 2)
    ..close();

  // --- yer: çiçekler ve sallanan otlar

  void _cicekCiz(Canvas c) {
    final sap = Path();
    _atlas.basla();
    for (final a in _agaclar) {
      for (final k in a.cicekler.values) {
        if (k.o < .02) continue;
        final h = k.boy * k.o;
        k.sal = (math.sin(zaman * 1.8 + k.dx * 9) * .09 + _ruzgar * .10) * h;
        final ust = Offset(k.x + k.sal, k.y - h);
        sap
          ..moveTo(k.x, k.y)
          ..quadraticBezierTo(k.x, k.y - h * .5, ust.dx, ust.dy);
        _atlas.ekle(4, k.x, k.y - h * .3, h * .5, -.5 + k.sal * .02, .08);
        _atlas.ekle(5, k.x, k.y - h * .2, h * .45, 3.6 + k.sal * .02, .08);
        final n = kis((zaman - k.nabiz) / 1.6);
        final buyuk = k.boy * .78 * k.o * (1 + .35 * math.sin(n * math.pi));
        _atlas.ekle(k.resim, ust.dx, ust.dy, buyuk, k.dx * 6, .5);
      }
    }
    c.drawPath(
      sap,
      _cizgi
        ..color = const Color(0xFF5B8A43)
        ..strokeWidth = 1.7,
    );
    _atlas.bas(c);
  }

  void _otCiz(Canvas c, Size b) {
    final (ac, koyu) = (Path(), Path());
    final n = (b.width / 8).floor().clamp(30, 190);
    for (var i = 0; i < n; i++) {
      final x = (i + rnd(i)) / n * b.width, q = rnd(i * 2.3);
      final y = _zemin + 6 + q * 16, h = 9 + 11 * rnd(i + 5);
      final s =
          (_ruzgar * 3.4 + math.sin(zaman * 2.2 + x * .02) * 1.8) + rnd(i) * 4;
      (i.isEven ? ac : koyu)
        ..moveTo(x, y)
        ..quadraticBezierTo(x + s * .2, y - h * .6, x + s, y - h);
    }
    c.drawPath(
      koyu,
      _cizgi
        ..color = _hava.ot(.82)
        ..strokeWidth = 1.6,
    );
    c.drawPath(
      ac,
      _cizgi
        ..color = _hava.ot(1.12)
        ..strokeWidth = 1.4,
    );
  }

  // --- gök: bulut, yağmur, şimşek, gökkuşağı, uzaktaki sürü

  void _gokCiz(Canvas c, Size b) {
    for (var i = 0; i < 3; i++) {
      final g = b.shortestSide * (.34 + .13 * i);
      final u = (rnd(i + 3) + zaman * (.0035 + .0016 * i)) % 1;
      _atlas.bulutCiz(
        c,
        Offset(-g + u * (b.width + 2 * g), _zemin * (.13 + .13 * i)),
        g,
        _hava.bulut,
      );
    }
    // Ara sıra uzaktan geçen göçmen sürüsü.
    final u = (zaman + 14) % 34 / 13;
    if (u < 1) {
      final y = Path();
      final ters = ((zaman + 14) ~/ 34).isOdd;
      for (var i = 0; i < 7; i++) {
        final s = ((i + 1) ~/ 2), t = i.isEven ? 1 : -1;
        final x0 = -40 + u * (b.width + 160) - s * 15;
        final x = ters ? b.width - x0 : x0;
        final yy = _zemin * .3 - u * _zemin * .1 + s * 7.0 * t;
        final k = 3.2 * math.sin(zaman * 7 + i);
        y
          ..moveTo(x - 6, yy - k)
          ..quadraticBezierTo(x - 2, yy - 2, x, yy)
          ..quadraticBezierTo(x + 2, yy - 2, x + 6, yy - k);
      }
      c.drawPath(
        y,
        _cizgi
          ..color = const Color(0x99131826)
          ..strokeWidth = 1.5,
      );
    }
    for (final a in _agaclar) {
      final k = zaman - a.kusak;
      if (k < 16) {
        final g = yum(k / 2.5) * (1 - yum((k - 11) / 5));
        final r = math.min(
          math.min(a.al * .92, a.en * .49),
          _zemin - ustPay - 12,
        );
        final m = Offset(a.orta, _zemin - 2);
        for (final (i, renk) in const [
          Color(0xFFFF6B6B),
          Color(0xFFFFA94D),
          Color(0xFFFFE066),
          Color(0xFF69DB7C),
          Color(0xFF4DABF7),
          Color(0xFFB197FC),
        ].indexed) {
          c.drawArc(
            Rect.fromCircle(center: m, radius: r - i * r * .032),
            math.pi,
            math.pi * yum(k / 2.5),
            false,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = r * .034
              ..color = renk.withValues(
                alpha: .38 * g * kis(2.2 - 2 * _hava.yildiz),
              ),
          );
        }
      }
    }
  }

  void _yagmurCiz(Canvas c, Size b) {
    for (final a in _agaclar) {
      if (a.yagmur < .03) continue;
      final g = math.min(a.al * .95, a.en * 1.02);
      var tepe = _zemin - a.al * .8;
      for (final d in a.dallar) {
        tepe = math.min(tepe, d.kutu?.top ?? tepe);
      }
      final by = math.max(ustPay + g * .11, tepe - g * .05);
      final sol = a.orta - g * .42, en = g * .84;
      final n = (150 * a.yagmur).floor();
      final p = Float32List(n * 4);
      final egik = 5 + _ruzgar * 7;
      for (var i = 0; i < n; i++) {
        final u = (rnd(i * 1.3) + zaman * (1.05 + .4 * rnd(i))) % 1;
        final x = sol + rnd(i * 7.7) * en - egik * 6 * (1 - u);
        final y = by + u * (_zemin + 14 * rnd(i + 2) - by);
        p[i * 4] = x;
        p[i * 4 + 1] = y;
        p[i * 4 + 2] = x + egik * .5;
        p[i * 4 + 3] = y + 12 + 7 * rnd(i);
      }
      c.drawRawPoints(
        ui.PointMode.lines,
        p,
        Paint()
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round
          ..color = Color.fromRGBO(214, 230, 255, .62 * a.yagmur),
      );
      final hal = Paint()..style = PaintingStyle.stroke;
      for (var i = 0; i < 12 * a.yagmur; i++) {
        final t = zaman * 1.7 + rnd(i), u = t % 1, s = i + t.floor() * 13;
        c.drawOval(
          Rect.fromCenter(
            center: Offset(sol + rnd(s) * en, _zemin + 4 + 16 * rnd(s + 3)),
            width: 3 + 13 * u,
            height: 1 + 4 * u,
          ),
          hal..color = Color.fromRGBO(210, 230, 255, .5 * (1 - u) * a.yagmur),
        );
      }
      final f = a.firtina, s = zaman - a.simsek;
      final cak = s < .5 ? (1 - s / .5) : 0.0;
      if (cak > 0) {
        final y = Path()..moveTo(a.orta + en * .2, by);
        for (var i = 1; i <= 6; i++) {
          y.lineTo(
            a.orta + en * (.2 + .13 * (rnd(a.simsek + i) - .4)),
            by + (_zemin * .93 - by) * i / 6,
          );
        }
        for (final (w, al) in const [(7.0, .22), (2.2, .95)]) {
          c.drawPath(
            y,
            _cizgi
              ..strokeWidth = w
              ..color = const Color(0xFFDDE8FF).withValues(alpha: al * cak),
          );
        }
      }
      for (var i = 0; i < 3; i++) {
        _atlas.bulutCiz(
          c,
          Offset(
            a.orta + (i - 1) * g * .27 + 7 * math.sin(zaman * .5 + i * 2),
            by - (i == 1 ? g * .035 : 0) - (1 - a.yagmur) * 40,
          ),
          g * (i == 1 ? .74 : .56),
          ton(
            Color.lerp(const Color(0xFFA9B4CC), const Color(0xFF59607A), f)!,
            1 - .5 * kis((_hava.yildiz - .3) / .7),
            kis(a.yagmur * 1.05),
          ),
        );
      }
    }
  }

  // --- yöneten ajan: baykuş

  void _baykusCiz(Canvas c, _Agac a) {
    final s = sef, b = a.al * .098;
    if (s == null) return;
    final yer = _baykusYeri(a), renk = s.renk;
    if (s.bekliyor || s.is_.hal == IsHali.hata) {
      _uyari(c, yer - Offset(0, b * .5), b * 1.7, s);
    }
    final d = sozlu == null ? null : _dallar[sozlu];
    final u = zaman - sozAni;
    final bak = d != null && u < 3
        ? (d.x1[0] - yer.dx).sign * .9
        : math.sin(zaman * .45) * .7;
    c.save();
    c.translate(yer.dx, yer.dy);
    c.scale(b / 46);
    final nefes = 1 + .015 * math.sin(zaman * 2);
    c.drawOval(
      Rect.fromCenter(
        center: const Offset(0, -17),
        width: 31 * nefes,
        height: 37,
      ),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(-14, -34),
          const Offset(12, 2),
          [ton(renk, 1.15), ton(renk, .5)],
        ),
    );
    c.drawOval(
      Rect.fromCenter(center: const Offset(0, -13), width: 19, height: 25),
      Paint()..color = const Color(0xFFF6E7CF),
    );
    for (var i = 0; i < 6; i++) {
      final x = (i % 3 - 1) * 5.4, y = -18.0 + (i ~/ 3) * 7;
      c.drawPath(
        Path()
          ..moveTo(x - 2, y)
          ..lineTo(x, y + 2.4)
          ..lineTo(x + 2, y),
        _cizgi
          ..strokeWidth = 1.2
          ..color = ton(renk, .7),
      );
    }
    // İş verirken kanadını kaldırır.
    final el = u < 1.4 ? math.sin(u / 1.4 * math.pi) : 0.0;
    for (final y in const [-1.0, 1.0]) {
      c.save();
      c.translate(y * 13, -26);
      c.scale(y, 1);
      c.rotate(y == bak.sign ? -1.5 * el : 0);
      c.drawOval(
        const Rect.fromLTWH(-4, -2, 10, 27),
        Paint()..color = ton(renk, .62),
      );
      c.restore();
    }
    c.translate(bak * 1.8, -36);
    c.rotate(bak * .10);
    c.drawPath(
      Path()
        ..moveTo(-14, -4)
        ..lineTo(-14.5, -17)
        ..lineTo(-5, -11)
        ..lineTo(5, -11)
        ..lineTo(14.5, -17)
        ..lineTo(14, -4)
        ..close(),
      Paint()..color = ton(renk, .8),
    );
    c.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 31, height: 25),
      Paint()..color = ton(renk, 1.05),
    );
    final kirp = (zaman % 4.3) < .14 ? .12 : 1.0;
    for (final x in const [-6.4, 6.4]) {
      c.drawCircle(Offset(x, 0), 7, Paint()..color = const Color(0xFFFFF4DF));
      c.drawOval(
        Rect.fromCenter(
          center: Offset(x + bak * 1.9, 0),
          width: 7,
          height: 7 * kirp,
        ),
        Paint()..color = const Color(0xFF17141C),
      );
      c.drawCircle(
        Offset(x + bak * 1.9 + 1.2, -1.4 * kirp),
        1.2 * kirp,
        Paint()..color = Colors.white,
      );
    }
    c.drawPath(
      Path()
        ..moveTo(-2.4, 3)
        ..lineTo(2.4, 3)
        ..lineTo(0, 8)
        ..close(),
      Paint()..color = const Color(0xFFFFB84D),
    );
    c.restore();
  }

  /// Baykuşun tünediği kısa dal.
  void _tunek(_Agac a) {
    final b = a.al * .098, y = _baykusYeri(a), x = a.gx[4];
    _kabukDoku.ekle(
      [
        (x, a.gy[4] + b * .30, b * .13),
        (ara(x, y.dx, .55), y.dy + b * .15, b * .105),
        (y.dx + b * .25, y.dy + b * .07, b * .08),
        (y.dx + b * .62, y.dy - b * .06, b * .035),
      ],
      a.al * .30,
      ton(_hava.gun, .8),
      _hava.gun,
    );
  }

  Offset _baykusYeri(_Agac a) =>
      Offset(a.gx[4] + a.al * .072, a.gy[4] - a.al * .004);

  // --- konuşma balonu: kuş ne yaptığını söyler

  void _balonlar(Canvas c, Size b) {
    final l = [
      for (final d in _dallar.values)
        if (d.c.is_.suruyor &&
            d.ne.isNotEmpty &&
            !d.c.gidiyor &&
            zaman > d.sozAni &&
            zaman < d.sozAni + 4)
          d,
    ]..sort((x, y) => y.sozAni.compareTo(x.sozAni));
    final dolu = <Rect>[];
    for (final d in l.take(b.width < 560 ? 2 : 4)) {
      final u = zaman - d.sozAni;
      final s = yum(u / .22) * (1 - yum((u - 3.75) / .25));
      if (s < .05) continue;
      final m = yazi(
        d.ne,
        const TextStyle(
          color: Color(0xFF1B1D26),
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        en: math.min(210, b.width * .52),
      );
      final u0 = ekran(Offset(d.kus.x, d.kus.y - _kusBoy * .95), b);
      final g = m.width + 18, h = m.height + 9;
      var r = Rect.fromLTWH(
        (u0.dx - g * .35).clamp(6, math.max(6, b.width - g - 6)),
        (u0.dy - h - 8).clamp(ustPay + 2, b.height),
        g,
        h,
      );
      for (var i = 0; i < 4; i++) {
        final q = dolu.where((q) => q.overlaps(r)).firstOrNull;
        if (q == null) break;
        r = r.translate(0, q.top - r.bottom - 4);
      }
      dolu.add(r);
      c.save();
      c.translate(u0.dx, u0.dy);
      c.scale(s);
      c.translate(-u0.dx, -u0.dy);
      final p = Paint()..color = const Color(0xF2F8F4EA);
      final double kx = u0.dx.clamp(
        r.left + 10,
        math.max(r.left + 10, r.right - 10),
      );
      c.drawPath(
        Path()
          ..addRRect(RRect.fromRectAndRadius(r, const Radius.circular(10)))
          ..moveTo(kx - 5, r.bottom - 1)
          ..lineTo(kx, r.bottom + 7)
          ..lineTo(kx + 5, r.bottom - 1),
        p,
      );
      m.paint(c, r.topLeft + const Offset(9, 4.5));
      c.restore();
    }
  }
}

class _Parlak {
  _Parlak(this.x, this.y);
  final double x, y;
  double t = 0;
}

/// Yazılan bir dosyanın çiçeği.
class _Cicek {
  _Cicek(this.renk, this.resim, this.dogum, this.dx, this.dy);
  final Color renk;
  final int resim;
  final double dx, dy;
  double dogum, x = 0, y = 0, boy = 0, o = 0, sal = 0, nabiz = -9;
  bool soluyor = false;
}

class _Kelebek {
  _Kelebek(this.x, this.y, this.renk, this.f);
  final Color renk;
  final double f;
  double x, y, hx = 0, hy = 0, son = 0, uc = 1, yon = 0;
  _Cicek? cicek;
  _Dal? dal;
  int parca = 0;
}

/// Günün saatine göre göğün, dağların ve çimin renkleri.
class _Hava {
  _Hava(double saat) {
    var i = 0;
    while (i < _anlar.length - 2 && saat >= _anlar[i + 1].$1) {
      i++;
    }
    final (s0, a) = _anlar[i];
    final (s1, b) = _anlar[i + 1];
    final u = yum((saat - s0) / (s1 - s0));
    renk = [
      for (var k = 0; k < 13; k++)
        Color.lerp(
          Color(0xFF000000 | a.$1[k]),
          Color(0xFF000000 | b.$1[k]),
          u,
        )!,
    ];
    yildiz = ara(a.$2, b.$2, u);
    gunesY = ara(a.$3, b.$3, u);
  }

  /// 0-3 gök, 4 ışık, 5-8 dağlar, 9-11 çim, 12 bulut.
  late final List<Color> renk;
  late final double yildiz, gunesY;

  Color get bulut => renk[12].withValues(alpha: .46);
  Color ot(double k) => ton(renk[9], k);

  /// Ağacın aldığı ışık: gece koyu mavi, akşam sıcak, gündüz ak.
  Color get gun => Color.lerp(
    Color.lerp(Colors.white, const Color(0xFFFFE6CF), yildiz * 1.6)!,
    const Color(0xFF8D9CCB),
    kis((yildiz - .6) / .4),
  )!;

  static const _gece = (
    [
      0x0A1024, 0x15203F, 0x27355F, 0x3F4C78, //
      0xAFC4FF, 0x2E3860, 0x242D50, 0x1B2342, 0x141A33, //
      0x2F5145, 0x1A332B, 0x0A1614, 0x4A5880,
    ],
    1.0,
    1.25,
  );
  static const _sabah = (
    [
      0x34508A, 0x7C93C4, 0xE9B4A8, 0xFFDDA6, //
      0xFFE9BE, 0xA592B2, 0x8380A6, 0x5F6A92, 0x445676, //
      0x628A4C, 0x3A633E, 0x152C22, 0xFFE3D6,
    ],
    .1,
    .80,
  );
  static const _gunduz = (
    [
      0x2B6CB4, 0x5B9DD8, 0xA2CDEB, 0xE3F0EE, //
      0xFFF4CF, 0x9CB8CF, 0x7A9FBA, 0x5B86A1, 0x457382, //
      0x7DA94D, 0x4B7E3C, 0x1F4526, 0xFFFFFF,
    ],
    0.0,
    .27,
  );
  static const _aksam = (
    [
      0x16203F, 0x41477A, 0xB5708A, 0xF7B27C, //
      0xFFE2AE, 0x8D6A93, 0x6A5686, 0x463F6C, 0x2B2F50, //
      0x4A6B42, 0x24402F, 0x0C1A18, 0xE9A9A4,
    ],
    .6,
    .82,
  );
  static const _anlar = [
    (0.0, _gece),
    (5.0, _gece),
    (7.3, _sabah),
    (9.5, _gunduz),
    (15.8, _gunduz),
    (18.0, _aksam),
    (19.2, _aksam),
    (21.0, _gece),
    (24.0, _gece),
  ];
}
