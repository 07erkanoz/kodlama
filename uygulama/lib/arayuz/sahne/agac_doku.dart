part of 'agac_sahnesi.dart';

typedef _Nokta = (double, double, double);

/// Ağacın kabuğu: nokta nokta hesaplanan, ışığı sağdan alan bir doku. Gövde,
/// kökler ve kalın dallar bununla kaplanıp ağaç başına tek seferde çizilir.
class _Kabuk {
  _Kabuk(this._doku) {
    _boya = Paint()
      ..shader = ui.ImageShader(
        _doku,
        TileMode.clamp,
        TileMode.repeated,
        Matrix4.identity().storage,
        filterQuality: FilterQuality.medium,
      );
  }

  final ui.Image _doku;
  late final Paint _boya;
  static const _en = 128, _boy = 256;

  void dispose() => _doku.dispose();

  static double _gurultu(double x, double y, int py, int tohum) {
    final xi = x.floor(), yi = y.floor();
    final u = yum(x - xi), v = yum(y - yi);
    double k(int a, int b) => rnd(a * 17.3 + (b % py) * 5.71 + tohum * 91.7);
    return ara(
      ara(k(xi, yi), k(xi + 1, yi), u),
      ara(k(xi, yi + 1), k(xi + 1, yi + 1), u),
      v,
    );
  }

  static Future<_Kabuk> yukle() async {
    final h = Float64List(_en * _boy), lek = Float64List(_en * _boy);
    for (var y = 0; y < _boy; y++) {
      for (var x = 0; x < _en; x++) {
        final u = x / _en, v = y / _boy;
        // Silindirin yanlarında kabuk sıklaşır.
        final a = math.asin(kis(u * 2 - 1, -1, 1)) / math.pi + .5;
        final kay = _gurultu(a * 4, v * 6, 6, 1) * .9;
        final n = _gurultu(a * 9 + kay, v * 5, 5, 2);
        final yar = math.pow(1 - (2 * n - 1).abs(), 5).toDouble();
        final n2 = _gurultu(a * 17 + kay * 2, v * 14, 14, 3);
        final yar2 = math.pow(1 - (2 * n2 - 1).abs(), 6).toDouble();
        final ince = _gurultu(a * 46, v * 40, 40, 4);
        h[y * _en + x] = 1 - .85 * yar - .32 * yar2 + .22 * ince;
        lek[y * _en + x] = _gurultu(a * 5, v * 7, 7, 5);
      }
    }
    final p = Uint8List(_en * _boy * 4);
    for (var y = 0; y < _boy; y++) {
      for (var x = 0; x < _en; x++) {
        final i = y * _en + x, d = h[i];
        final e =
            h[y * _en + math.min(_en - 1, x + 1)] -
            h[y * _en + math.max(0, x - 1)];
        final f = h[((y + 1) % _boy) * _en + x] - h[((y - 1) % _boy) * _en + x];
        final cx = (x + .5) / _en * 2 - 1, cz = math.sqrt(1 - cx * cx);
        final isik = kis(cx * .72 + cz * .52 - e * .85 + f * .35, 0, 1.5);
        final g = .24 + .92 * isik;
        final oyuk = kis(.28 + .80 * d);
        final kizil = math.pow(kis(cx), 3) * .30 * oyuk;
        final mavi = math.pow(kis(-cx), 3) * .12;
        final l = lek[i];
        void yaz(int k, double renk) =>
            p[i * 4 + k] = (kis(renk) * 255).round();
        yaz(0, (.50 + .10 * l) * g * oyuk + kizil);
        yaz(1, (.375 + .10 * l) * g * oyuk + kizil * .66 + mavi * .5);
        yaz(2, (.300 + .07 * l) * g * oyuk + kizil * .36 + mavi);
        p[i * 4 + 3] = 255;
      }
    }
    final b = await ui.ImmutableBuffer.fromUint8List(p);
    final t = ui.ImageDescriptor.raw(
      b,
      width: _en,
      height: _boy,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final c = await t.instantiateCodec();
    final k = await c.getNextFrame();
    c.dispose();
    t.dispose();
    b.dispose();
    return _Kabuk(k.image);
  }

  // Ağ: her dal bir şerit.
  Float32List _yer = Float32List(4096), _uv = Float32List(4096);
  Int32List _renk = Int32List(2048);
  int _n = 0;
  Path _kenar = Path();

  void _nokta(double x, double y, double u, double v, int r) {
    if (_n * 2 + 2 > _yer.length) {
      _yer = Float32List(_yer.length * 2)..setAll(0, _yer);
      _uv = Float32List(_uv.length * 2)..setAll(0, _uv);
      _renk = Int32List(_renk.length * 2)..setAll(0, _renk);
    }
    _yer[_n * 2] = x;
    _yer[_n * 2 + 1] = y;
    _uv[_n * 2] = u;
    _uv[_n * 2 + 1] = v;
    _renk[_n++] = r;
  }

  static double _egri(double a, double b, double c, double d, double t) =>
      .5 *
      (2 * b +
          (c - a) * t +
          (2 * a - 5 * b + 4 * c - d) * t * t +
          (3 * b - a - 3 * c + d) * t * t * t);

  /// [p] boyunca giden dal; renk dipten uca [r0] → [r1].
  void ekle(List<_Nokta> p, double olcu, Color r0, Color r1) {
    if (p.length < 2) return;
    final q = <_Nokta>[];
    final ek = p[0].$3 > 3 ? 4 : 2;
    for (var i = 0; i < p.length - 1; i++) {
      final a = p[math.max(0, i - 1)], b = p[i], c = p[i + 1];
      final d = p[math.min(p.length - 1, i + 2)];
      for (var k = 0; k < ek; k++) {
        final t = k / ek;
        q.add((
          _egri(a.$1, b.$1, c.$1, d.$1, t),
          _egri(a.$2, b.$2, c.$2, d.$2, t),
          ara(b.$3, c.$3, t),
        ));
      }
    }
    q.add(p.last);
    final m = q.length;
    final yonX = q.last.$1 - q[0].$1, yonY = q.last.$2 - q[0].$2;
    // Güneş sağ üstte: o yan parlak olsun.
    final ters = -yonY * .6 - yonX * .8 < 0;
    final sol = <Offset>[], sag = <Offset>[];
    var v = rnd(p[0].$3 * 9 + m) * _boy;
    for (var i = 0; i < m; i++) {
      final a = q[math.max(0, i - 1)], b = q[math.min(m - 1, i + 1)];
      final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
      final l = math.max(1e-6, math.sqrt(dx * dx + dy * dy));
      final nx = -dy / l, ny = dx / l;
      final (x, y, r) = q[i];
      if (i > 0) {
        final ex = x - q[i - 1].$1, ey = y - q[i - 1].$2;
        v += math.sqrt(ex * ex + ey * ey) / olcu * _boy;
      }
      sol.add(Offset(x + nx * r, y + ny * r));
      sag.add(Offset(x - nx * r, y - ny * r));
      final renk = Color.lerp(r0, r1, i / (m - 1))!.toARGB32();
      final ic = math.max(r * .5, r - .5);
      final (u0, u1) = ters ? (2.0, _en - 2.0) : (_en - 2.0, 2.0);
      _nokta(x + nx * ic, y + ny * ic, u0, v, renk);
      _nokta(x - nx * ic, y - ny * ic, u1, v, renk);
    }
    _serit.add((_n - 2 * m, m));
    _kenar.addPolygon([...sol, ...sag.reversed], true);
    _kenar.addOval(
      Rect.fromCircle(center: Offset(q.last.$1, q.last.$2), radius: q.last.$3),
    );
  }

  final _serit = <(int, int)>[];

  void bas(Canvas c, Color isik) {
    if (_n == 0) return;
    final s = <int>[];
    for (final (b, m) in _serit) {
      for (var i = 0; i < m - 1; i++) {
        final k = b + i * 2;
        s.addAll([k, k + 1, k + 2, k + 1, k + 3, k + 2]);
      }
    }
    // Altta kenarı yumuşak gölge biçim, üstünde kabuk.
    c.drawPath(_kenar, Paint()..color = const Color(0xFF2A1D1C));
    final v = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_yer, 0, _n * 2),
      textureCoordinates: Float32List.sublistView(_uv, 0, _n * 2),
      colors: Int32List.sublistView(_renk, 0, _n),
      indices: Uint16List.fromList(s),
    );
    c.drawVertices(v, BlendMode.modulate, _boya);
    v.dispose();
    _n = 0;
    _serit.clear();
    _kenar = Path();
  }
}

/// Ağacın dibindeki toprak: taşlı, otlu küçük bir tümsek. Bir kez çizilir.
ui.Image _toprakYap() {
  const w = 640.0, h = 200.0;
  final kayit = ui.PictureRecorder();
  final c = Canvas(kayit);
  final r = math.Random(5);
  final y = Path();
  for (var i = 0; i <= 72; i++) {
    final a = i / 72 * 2 * math.pi;
    final d =
        1 +
        .05 * math.sin(a * 5 + 1) +
        .035 * math.sin(a * 11) +
        .02 * math.sin(a * 23 + 2);
    // Üstü tümsek, altı çimene karışan yassı elips.
    final p = Offset(
      w / 2 + math.cos(a) * w * .40 * d,
      h * .52 + math.sin(a) * h * (math.sin(a) < 0 ? .34 : .25) * d,
    );
    i == 0 ? y.moveTo(p.dx, p.dy) : y.lineTo(p.dx, p.dy);
  }
  y.close();
  c.drawPath(
    y,
    Paint()
      ..color = const Color(0xA6120D0C)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
  );
  c.drawPath(
    y,
    Paint()
      ..shader = ui.Gradient.linear(
        const Offset(w * .72, h * .18),
        const Offset(w * .34, h * .84),
        const [Color(0xFF85614A), Color(0xFF5A4034), Color(0xFF2C1F1C)],
        const [0, .42, 1],
      ),
  );
  c.save();
  c.clipPath(y);
  for (var i = 0; i < 1500; i++) {
    final p = Offset(r.nextDouble() * w, h * (.14 + .68 * r.nextDouble()));
    final b = .8 + 3.2 * math.pow(r.nextDouble(), 3).toDouble();
    c.drawOval(
      Rect.fromCenter(
        center: p + Offset(-b * .3, b * .4),
        width: b * 2.4,
        height: b * 1.5,
      ),
      Paint()..color = const Color(0x59180F0D),
    );
    c.drawOval(
      Rect.fromCenter(center: p, width: b * 2, height: b * 1.2),
      Paint()
        ..color = Color.lerp(
          const Color(0xFF5B3D2E),
          const Color(0xFFA07C60),
          r.nextDouble() * p.dx / w,
        )!.withValues(alpha: .75),
    );
  }
  for (var i = 0; i < 26; i++) {
    final p = Offset(
      w * (.14 + .72 * r.nextDouble()),
      h * (.36 + .38 * r.nextDouble()),
    );
    final b = 3.5 + 7 * r.nextDouble() * r.nextDouble();
    final o = Rect.fromCenter(center: p, width: b * 2.3, height: b * 1.5);
    c.drawOval(
      o.shift(Offset(-b * .3, b * .45)),
      Paint()..color = const Color(0x80140D0C),
    );
    c.drawOval(
      o,
      Paint()
        ..shader = ui.Gradient.linear(
          o.topRight,
          o.bottomLeft,
          const [Color(0xFFCFC3B4), Color(0xFF82786F), Color(0xFF433C3B)],
          const [0, .45, 1],
        ),
    );
  }
  c.restore();
  // Kenarında toprağa karışan otlar ve yosun.
  for (var i = 0; i < 240; i++) {
    final a = r.nextDouble() * 2 * math.pi, on = math.sin(a) > 0;
    final d = .90 + .16 * r.nextDouble();
    final p = Offset(
      w / 2 + math.cos(a) * w * .40 * d,
      h * .52 + math.sin(a) * h * (on ? .25 : .32) * d,
    );
    final b = (on ? 13 : 7) + 11 * r.nextDouble();
    final s = (r.nextDouble() - .5) * 13;
    c.drawPath(
      Path()
        ..moveTo(p.dx - 1.6, p.dy)
        ..quadraticBezierTo(p.dx + s * .2, p.dy - b * .6, p.dx + s, p.dy - b)
        ..quadraticBezierTo(p.dx + s * .4 + 2, p.dy - b * .5, p.dx + 1.6, p.dy)
        ..close(),
      Paint()
        ..color = Color.lerp(
          const Color(0xFF35562F),
          const Color(0xFF87AC55),
          r.nextDouble(),
        )!,
    );
  }
  final p = kayit.endRecording();
  final i = p.toImageSync(w.toInt(), h.toInt());
  p.dispose();
  return i;
}

/// Tek yaprak: sapı, sivri ucu, iki yarısı ayrı ışıkta, damarlı.
void _yaprakCiz(Canvas c, Color r) {
  final alt = Path()
    ..moveTo(-15, 0)
    ..cubicTo(-9, 12.5, 7, 11, 21, 1.5)
    ..quadraticBezierTo(2, 1.5, -15, 0)
    ..close();
  final ust = Path()
    ..moveTo(-15, 0)
    ..cubicTo(-10, -13, 6, -13.5, 21, 1.5)
    ..quadraticBezierTo(2, 1.5, -15, 0)
    ..close();
  c.drawLine(
    const Offset(-23, 1),
    const Offset(-13, 0),
    _cizgi
      ..color = ton(r, .62)
      ..strokeWidth = 1.9,
  );
  c.drawPath(
    alt,
    Paint()
      ..shader = ui.Gradient.linear(const Offset(0, 0), const Offset(-2, 11), [
        ton(r, .86),
        ton(r, .58),
      ]),
  );
  c.drawPath(
    ust,
    Paint()
      ..shader = ui.Gradient.linear(const Offset(-4, -11), const Offset(4, 1), [
        ton(r, 1.30),
        ton(r, 1.02),
      ]),
  );
  for (var i = 0; i < 4; i++) {
    final x = -9.0 + i * 6.3, u = 8.6 - (i - 1).abs() * 1.6;
    c.drawPath(
      Path()
        ..moveTo(x, .4)
        ..quadraticBezierTo(x + 3, -u * .5, x + 6, -u)
        ..moveTo(x, .4)
        ..quadraticBezierTo(x + 3, u * .5, x + 5.6, u * .84),
      _cizgi
        ..color = ton(r, 1.55, .34)
        ..strokeWidth = .7,
    );
  }
  c.drawPath(
    Path()
      ..moveTo(-15, 0)
      ..quadraticBezierTo(2, 1.5, 20, 1.5),
    _cizgi
      ..color = ton(r, 1.6, .75)
      ..strokeWidth = 1.05,
  );
}

/// İnce bir sürgün üstünde üç yaprak.
void _surgunCiz(Canvas c, Color r, bool ters) {
  final y = ters ? -1.0 : 1.0;
  c.drawPath(
    Path()
      ..moveTo(-23, 0)
      ..quadraticBezierTo(-8, 2 * y, 5, 0),
    _cizgi
      ..color = const Color(0xFF5A4636)
      ..strokeWidth = 1.5,
  );
  for (final (x, a, b, k) in [
    (-9.0, -.95 * y, .56, .90),
    (-4.0, .85 * y, .60, .97),
    (8.0, -.05 * y, .66, 1.06),
  ]) {
    c.save();
    c.translate(x, 0);
    c.rotate(a);
    c.scale(b);
    c.translate(18, 0);
    _yaprakCiz(c, ton(r, k));
    c.restore();
  }
}
