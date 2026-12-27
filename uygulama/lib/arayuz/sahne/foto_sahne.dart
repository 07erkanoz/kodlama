import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../model/is_durumu.dart';
import 'sahne.dart';

const _en = 1536.0, _boy = 1024.0;

/// Şehirdeki sabit bir yer: arsa, kule, caddeler.
class _YerBilgi {
  const _YerBilgi(
    this.alan,
    this.etiket,
    this.ton,
    this.ajan, {
    this.kivilcim = const [],
    this.taban = 0,
    this.tepe = 0,
  });
  final Rect alan;
  final Offset etiket;

  /// Fotoğraftaki kendi ışığının tonu ve o rengin ajanı.
  final double ton;
  final String ajan;

  final List<Offset?> kivilcim;
  final double taban, tepe;
}

const _sehir = [
  _YerBilgi(
    Rect.fromLTRB(0, 0, 560, 610),
    Offset(270, 588),
    .42,
    'codex',
    kivilcim: [null, Offset(328, 216), Offset(318, 166), null],
    taban: 575,
    tepe: 40,
  ),
  _YerBilgi(
    Rect.fromLTRB(870, 100, 1450, 560),
    Offset(1215, 478),
    .63,
    'agy',
    kivilcim: [null, Offset(1218, 216), null, null],
    taban: 540,
    tepe: 110,
  ),
  _YerBilgi(
    Rect.fromLTRB(0, 572, 716, 1024),
    Offset(330, 968),
    .09,
    'claude',
    kivilcim: [null, Offset(357, 726), null, null],
    taban: 1010,
    tepe: 575,
  ),
  _YerBilgi(
    Rect.fromLTRB(888, 440, 1536, 1024),
    Offset(1270, 968),
    .09,
    'claude',
    kivilcim: [null, Offset(1244, 704), null, null],
    taban: 1024,
    tepe: 470,
  ),
  _YerBilgi(Rect.fromLTRB(600, 0, 930, 760), Offset(765, 655), .13, 'claude'),
  _YerBilgi(Rect.fromLTRB(0, 0, 1536, 1024), Offset(760, 800), 0, ''),
];

/// Şehrin caddeleri (araçlar) ve kuleden arsalara giden yollar.
const _caddeler = [
  [Offset(20, 712), Offset(240, 618), Offset(470, 535), Offset(650, 470)],
  [Offset(455, 310), Offset(560, 398), Offset(668, 468)],
  [Offset(428, 585), Offset(560, 655), Offset(700, 745), Offset(775, 800)],
  [
    Offset(560, 1015),
    Offset(690, 870),
    Offset(810, 765),
    Offset(960, 655),
    Offset(1070, 565),
    Offset(1200, 487),
    Offset(1360, 385),
    Offset(1530, 292),
  ],
  [Offset(852, 402), Offset(950, 470), Offset(1045, 535)],
];
const _isYollari = [
  [Offset(765, 720), Offset(660, 700), Offset(430, 585), Offset(330, 545)],
  [Offset(765, 720), Offset(900, 700), Offset(1070, 565), Offset(1150, 490)],
  [Offset(765, 720), Offset(740, 790), Offset(690, 805), Offset(560, 830)],
  [Offset(765, 720), Offset(860, 760), Offset(910, 800), Offset(1010, 790)],
];

class _Yer {
  _Yer(this.b);
  final _YerBilgi b;
  AjanIsi? is_;
  double boya = 0;
  Color renk = Colors.white;

  /// İnşaatın aşaması (0 temel … 3 bitti) ve arsanın doluluğu.
  double asama = 0, dolu = 0;

  /// Yeri başka işe geçti: eski bina önce iner, sonra yenisi yükselir.
  bool yikim = false;
}

class _Kivilcim {
  _Kivilcim(this.p, this.h, this.omur) : ilk = omur;
  Offset p, h;
  double omur;
  final double ilk;
}

class _Arac {
  _Arac(this.yol, this.t, this.hiz, this.serit);
  final int yol;
  double t;
  final double hiz, serit;
}

/// Onaylanan fotoğrafı canlandıran şehir.
class FotoOyunu extends SahneOyunu {
  FotoOyunu._(this._g, this._r) : _yerler = [for (final b in _sehir) _Yer(b)];

  static ui.FragmentProgram? _program;

  static Future<FotoOyunu> yukle() async {
    final p = _program ??= await ui.FragmentProgram.fromAsset(
      'shaders/foto_sahne.frag',
    );
    const kareler = [
      'sehir_bos',
      'sehir_temel',
      'sehir_kaba',
      'sehir_cephe',
      'sehir_bitti',
    ];
    Future<ui.Image> ac(String ad, [int? en]) async {
      final b = await rootBundle.loadBuffer('assets/sahne/$ad.webp');
      final k = await ui.instantiateImageCodecFromBuffer(b, targetWidth: en);
      final i = (await k.getNextFrame()).image;
      k.dispose();
      return i;
    }

    // Maskelerin kenarı yumuşak: yarı boy yeter, bellek dörtte bire iner.
    final g = await Future.wait([
      for (final k in kareler) ac(k),
      for (var i = 0; i < 2; i++) ac('sehir_m$i', 768),
    ]);
    return FotoOyunu._(g, p.fragmentShader());
  }

  final List<ui.Image> _g;
  final ui.FragmentShader _r;
  final List<_Yer> _yerler;
  final _rast = math.Random(7);
  final _kiv = <_Kivilcim>[];
  final _araclar = <_Arac>[];
  int _kareSayisi = 0;

  @override
  void dispose() {
    _r.dispose();
    for (final i in _g) {
      i.dispose();
    }
    super.dispose();
  }

  // --- işlerin yerleri

  /// Ortadaki kule yöneten ajanındır.
  static const _sefYeri = 4;

  /// Ajanın önce bakacağı arsalar: fotoğrafta kendi renginde ışık olanlar.
  List<int> _sira(AjanIsi x) {
    const hepsi = [3, 0, 1, 2];
    if (tablo.sef == null && tablo.isler.length == 1) return hepsi;
    final kendi = [
      for (final i in hepsi)
        if (_yerler[i].b.ajan == x.ajan ||
            (_yerler[i].b.ajan == 'opencode' && x.ajan == 'gemini'))
          i,
    ];
    return {...kendi, ...hepsi}.toList();
  }

  @override
  void ver(IsTablosu t) {
    super.ver(t);
    final sef = t.sef;
    final kalan = {for (final x in t.isler) x.kimlik: x};
    for (final (i, y) in _yerler.indexed) {
      final x = y.is_ == null ? null : kalan[y.is_!.kimlik];
      final yanlis = x != null && (x.kimlik == sef?.kimlik) != (i == _sefYeri);
      if (x == null || yanlis) {
        y.is_ = null;
      } else {
        y.is_ = x;
        kalan.remove(x.kimlik);
      }
    }
    if (sef != null && kalan.remove(sef.kimlik) != null) {
      _yerler[_sefYeri].is_ = sef;
    }
    // Bekleyen ve çalışanlar bitenlerden önce yer bulur.
    int once(AjanIsi x) => x.hal == IsHali.bekliyor ? -1 : x.hal.index;
    final bekleyenler = kalan.values.toList()
      ..sort((a, b) => once(a).compareTo(once(b)));
    for (final x in bekleyenler) {
      final sira = _sira(x);
      var i = sira.where((i) => _yerler[i].is_ == null).firstOrNull;
      // Boş arsa yoksa süren iş, bitmiş bir işin yerini alır.
      if (i == null && x.hal != IsHali.bitti) {
        i = sira.where((i) => _yerler[i].is_!.hal == IsHali.bitti).firstOrNull;
        if (i != null) _yerler[i].yikim = true;
      }
      if (i != null) _yerler[i].is_ = x;
    }
  }

  // --- zaman

  static double _yak(double a, double b, double dt, double h) =>
      a + (b - a) * (1 - math.exp(-dt * h));

  @override
  void ilerle(double dt, Size boyut) {
    zaman += dt;
    _kareSayisi++;
    for (final (i, y) in _yerler.indexed) {
      _insaat(i, y, dt);
      final x = y.is_;
      if (x != null) {
        final kendi = y.b.ajan == x.ajan;
        y.renk = x.hal == IsHali.hata ? hataRengi : sahneRengi(x.ajan);
        final boya = x.hal == IsHali.hata
            ? 1.0
            : x.hal == IsHali.bekliyor ||
                  x.hal == IsHali.bitti ||
                  kendi ||
                  i > 1 ||
                  y.asama < 1.5
            ? 0.0
            : 1.0;
        y.boya = _yak(y.boya, boya, dt, 6);
      }
      _kivilcimlar(i, y, dt);
    }
    for (final k in _kiv) {
      k
        ..omur -= dt
        ..p += k.h * dt
        ..h += Offset(0, 220 * dt);
    }
    _kiv.removeWhere((k) => k.omur <= 0);
    _trafik(dt);
    _kamera(dt, boyut);
  }

  /// İşin inşaat aşaması: ajanın kendi listesi varsa ondan, yoksa attığı
  /// adımlardan. Çatı ancak iş gerçekten bitince kapanır.
  double _asama(AjanIsi x) {
    if (x.hal == IsHali.bitti) return 3;
    final p = x.plan;
    if (p != null && p.$2 > 0) {
      return (3 * p.$1 / p.$2).floorToDouble().clamp(0, 2);
    }
    return x.adim < 8
        ? 0
        : x.adim < 30
        ? 1
        : 2;
  }

  void _insaat(int i, _Yer y, double dt) {
    if (y.yikim && y.dolu < .02) y.yikim = false;
    final x = y.yikim ? null : y.is_;
    if (i == 5) {
      final n = tablo.isler.where((x) => x.suruyor).length;
      y.dolu = _yak(y.dolu, n == 0 ? .35 : 1, dt, 1.2);
    } else if (i == 4) {
      final h = x != null
          ? (x.hal == IsHali.bitti ? .75 : 1.0)
          : tablo.isler.isEmpty
          ? .15
          : .8;
      y.dolu = _yak(y.dolu, h, dt, 1.2);
    } else {
      if (x != null) {
        final h = _asama(x);
        if (y.dolu < .02) y.asama = math.max(0, h - 1);
        // Bina bir aşamayı dokuz saniyede, alttan üste tamamlar.
        if (y.asama < h) y.asama = math.min(h, y.asama + dt / 9);
        if (y.asama > h) y.asama = h;
      }
      y.dolu = _yak(y.dolu, x == null ? 0 : 1, dt, 1.4);
    }
    if (y.dolu > .997) y.dolu = 1;
  }

  void _kivilcimlar(int i, _Yer y, double dt) {
    if (y.is_?.hal != IsHali.calisiyor || y.b.kivilcim.isEmpty) return;
    final k = y.asama.round().clamp(0, 3);
    final n = y.b.kivilcim[k];
    if (n == null) return;
    // Kaynak yanar, durur, yeniden yanar.
    if (math.sin(zaman * 1.3 + i * 2) + math.sin(zaman * .47 + i) < .1) return;
    final guc = .55;
    for (var a = 0; a < 3 && _kiv.length < 70; a++) {
      if (_rast.nextDouble() > dt * 26) continue;
      final aci = -math.pi / 2 + (_rast.nextDouble() - .5) * 2.4;
      _kiv.add(
        _Kivilcim(
          n,
          Offset(math.cos(aci), math.sin(aci)) *
              (50 + _rast.nextDouble() * 120) *
              guc,
          .25 + _rast.nextDouble() * .5,
        ),
      );
    }
  }

  void _trafik(double dt) {
    final istenen = 6 + 7 * tablo.isler.where((x) => x.suruyor).length;
    if (_araclar.length < math.min(istenen, 34) &&
        _rast.nextDouble() < dt * 3) {
      final geri = _rast.nextBool();
      final yol = _rast.nextInt(_caddeler.length + 2);
      _araclar.add(
        _Arac(
          yol >= _caddeler.length ? 3 : yol,
          geri ? 1 : 0,
          (geri ? -1 : 1) * (.05 + _rast.nextDouble() * .05),
          (geri ? -1 : 1) * (5 + _rast.nextDouble() * 9),
        ),
      );
    }
    for (final a in _araclar) {
      a.t += a.hiz * dt * (a.yol == 3 ? .7 : 1.6);
    }
    _araclar.removeWhere((a) => a.t < 0 || a.t > 1);
  }

  static Offset _yolda(List<Offset> y, double t) {
    final s = t.clamp(0.0, 1.0) * (y.length - 1),
        i = math.min(s.floor(), y.length - 2);
    return Offset.lerp(y[i], y[i + 1], s - i)!;
  }

  // --- kamera

  Offset _k = const Offset(_en / 2, _boy / 2);
  double _s = 0;
  double _elle = 0;
  double _enBuyuk = 1;

  static double _sigdir(Rect r, Size b) =>
      math.min(b.width / r.width, b.height / r.height);

  /// Fotoğraf ekranı her zaman tam doldurur (katlanır, tablet, dikey telefon:
  /// siyah bant yok). Sığmayan tarafta kamera çalışanların üstünde gezinir.
  (Offset, double) _hedefKamera(Size boyut) {
    const tam = Rect.fromLTWH(0, 0, _en, _boy);
    final kapla = math.max(boyut.width / _en, boyut.height / _boy);
    final dolu = [
      for (final (i, y) in _yerler.indexed)
        if (y.is_ != null && i != 5) y,
    ];
    var alan = tam;
    final secilen = dolu.where((y) => y.is_!.kimlik == secili).firstOrNull;
    if (secilen != null) {
      alan = secilen.b.alan.inflate(36);
    } else if (dolu.length == 1) {
      // Tek ajan: onun köşesi, çevresiyle birlikte.
      alan = dolu.first.b.alan.inflate(boyut.width < boyut.height ? 40 : 150);
    } else if (dolu.isNotEmpty) {
      alan = dolu
          .map((y) => y.b.alan)
          .reduce((a, b) => a.expandToInclude(b))
          .inflate(60);
      final suren = [
        for (final y in dolu)
          if (y.is_!.hal != IsHali.bitti) y,
      ];
      // Dar ekranda geniş plan ile yakın plan sırayla.
      if (boyut.width < 600 && zaman % 22 > 15 && suren.isNotEmpty) {
        alan = suren[(zaman / 22).floor() % suren.length].b.alan.inflate(50);
      }
    }
    alan = alan.intersect(tam);
    final s = math.max(
      kapla,
      math.min(_sigdir(alan, boyut), math.max(_enBuyuk, kapla)),
    );
    // Ekrana sığmayan geniş plan yavaşça bir uçtan öbürüne kayar.
    double gez(double bas, double son, double gorunen) {
      if (son - bas <= gorunen) return (bas + son) / 2;
      final t = .5 - .5 * math.cos(zaman * .16);
      final y = t * t * (3 - 2 * t);
      return bas + gorunen / 2 + (son - bas - gorunen) * y;
    }

    return (
      _sinirla(
        Offset(
          gez(alan.left, alan.right, boyut.width / s),
          gez(alan.top, alan.bottom, boyut.height / s),
        ),
        s,
        boyut,
      ),
      s,
    );
  }

  /// Fotoğrafın kenarı ekranın içine giremez.
  Offset _sinirla(Offset k, double s, Size boyut) {
    final gx = boyut.width / s / 2, gy = boyut.height / s / 2;
    return Offset(
      gx * 2 >= _en ? _en / 2 : k.dx.clamp(gx, _en - gx),
      gy * 2 >= _boy ? _boy / 2 : k.dy.clamp(gy, _boy - gy),
    );
  }

  void _kamera(double dt, Size boyut) {
    final dpr =
        ui.PlatformDispatcher.instance.implicitView?.devicePixelRatio ?? 1;
    // Fotoğraf en çok iki katı büyür: bulanıklaşmasın.
    _enBuyuk = 2.1 / dpr;
    if (_elle > 0) {
      _elle -= dt;
      if (_elle > 0) return;
    }
    final (k, s) = _hedefKamera(boyut);
    if (_s == 0) {
      _k = k;
      _s = s;
      return;
    }
    final nefes = 1.012 + .012 * math.sin(zaman * .21);
    _s = _yak(_s, s * nefes, dt, 1.5);
    _k = _sinirla(
      Offset(
        _yak(_k.dx, k.dx + 7 * math.sin(zaman * .17), dt, 1.5),
        _yak(_k.dy, k.dy + 4 * math.cos(zaman * .13), dt, 1.5),
      ),
      _s,
      boyut,
    );
  }

  @override
  void surukle(Offset d, double olcek, Offset nokta, Size boyut) {
    if (_s == 0) return;
    _elle = 60;
    final kapla = math.max(boyut.width / _en, boyut.height / _boy);
    final once = _k + (nokta - boyut.center(Offset.zero)) / _s;
    _s = (_s * olcek).clamp(kapla, math.max(_enBuyuk * 1.6, kapla * 2));
    _k = _sinirla(
      once - (nokta - boyut.center(Offset.zero)) / _s - d / _s,
      _s,
      boyut,
    );
  }

  @override
  void birak() => _elle = 6;

  Offset _ekran(Offset p, Size b) => (p - _k) * _s + b.center(Offset.zero);

  @override
  List<IsYeri> yerler(Size boyut) => [
    for (final y in _yerler)
      if (y.is_ != null)
        IsYeri(
          y.is_!,
          _ekran(y.b.etiket, boyut),
          Rect.fromPoints(
            _ekran(y.b.alan.topLeft, boyut),
            _ekran(y.b.alan.bottomRight, boyut),
          ),
        ),
  ];

  // --- çizim

  @override
  void ciz(Canvas canvas, Size boyut) {
    if (_s == 0) return;
    var n = 0;
    void f(double v) => _r.setFloat(n++, v);
    f(boyut.width);
    f(boyut.height);
    f(_k.dx);
    f(_k.dy);
    f(_s);
    f(zaman % 1000);
    for (final y in _yerler) {
      f(y.asama);
      f(y.dolu);
      f(y.b.taban);
      f(y.b.tepe);
    }
    for (final y in _yerler) {
      f(y.renk.r);
      f(y.renk.g);
      f(y.renk.b);
      f(y.boya);
    }
    for (final y in _yerler) {
      f(y.b.ton);
    }
    // Kareler (boş, dört aşama), sonra iki maske.
    for (final (i, g) in _g.indexed) {
      _r.setImageSampler(
        i,
        g,
        filterQuality: i < 5 ? FilterQuality.medium : FilterQuality.low,
      );
    }
    canvas.drawRect(Offset.zero & boyut, Paint()..shader = _r);
    _isiklar(canvas, boyut);
  }

  void _isiklar(Canvas canvas, Size boyut) {
    canvas.save();
    canvas.translate(boyut.width / 2, boyut.height / 2);
    canvas.scale(_s);
    canvas.translate(-_k.dx, -_k.dy);
    final kalem = Paint()
      ..blendMode = BlendMode.plus
      ..strokeCap = StrokeCap.round;
    for (final k in _kiv) {
      final a = (k.omur / k.ilk).clamp(0.0, 1.0);
      canvas.drawLine(
        k.p,
        k.p - k.h * .025,
        kalem
          ..strokeWidth = 1.6
          ..color = Color.lerp(
            const Color(0xFFFF7A1E),
            const Color(0xFFFFF3D0),
            a,
          )!.withValues(alpha: a),
      );
    }
    if (_kiv.isNotEmpty) {
      for (final y in _yerler) {
        if (y.b.kivilcim.isEmpty || y.is_?.hal != IsHali.calisiyor) continue;
        final n = y.b.kivilcim[y.asama.round().clamp(0, 3)];
        if (n == null || !_kiv.any((k) => (k.p - n).distance < 60)) continue;
        final g = .5 + .5 * math.sin(_kareSayisi * 2.3);
        canvas.drawCircle(
          n,
          30,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = ui.Gradient.radial(n, 30, [
              Color.fromRGBO(255, 214, 150, .35 + .4 * g),
              const Color(0x00FFB060),
            ]),
        );
      }
    }
    for (final a in _araclar) {
      final y = _caddeler[a.yol];
      final p = _yolda(y, a.t), q = _yolda(y, a.t - a.hiz.sign * .012);
      final yon = p - q;
      if (yon.distance < .01) continue;
      final b = yon / yon.distance, dik = Offset(-b.dy, b.dx) * a.serit.abs();
      final u = math.min(a.t, 1 - a.t), al = (u * 12).clamp(0.0, 1.0);
      final yakin = .55 + p.dy / 1100;
      // Islak yolda kayan far ve stop lambası izleri; iki lamba yan yana.
      final renk = a.hiz > 0
          ? const Color(0xFFFF3B30)
          : const Color(0xFFFFF1D6);
      final uc = p + dik, kuyruk = uc - b * 62 * yakin;
      kalem.shader = ui.Gradient.linear(uc, kuyruk, [
        renk.withValues(alpha: .85 * al),
        renk.withValues(alpha: 0),
      ]);
      final yanYana = Offset(-b.dy, b.dx) * 1.9 * yakin;
      for (final z in [yanYana, -yanYana]) {
        canvas.drawLine(uc + z, kuyruk + z, kalem..strokeWidth = 1.5 * yakin);
      }
      kalem.shader = null;
    }
    _isKonvoyu(canvas, kalem);
    canvas.restore();
  }

  /// Yöneten bir işe yazınca kuleden arsaya, rapor gelince arsadan kuleye
  /// ışıklı bir konvoy gider.
  void _isKonvoyu(Canvas canvas, Paint kalem) {
    final s = tablo.soz;
    if (s == null) return;
    final gecen = DateTime.now().difference(s.an).inMilliseconds / 1000;
    if (gecen > 7) return;
    for (var i = 0; i < 4; i++) {
      final k = _yerler[i].is_?.kimlik;
      if (k == null || (k != s.kime && k != s.kimden)) continue;
      final renk = sahneRengi(_yerler[i].is_!.ajan);
      for (var a = 0; a < 5; a++) {
        var t = gecen / 4 - a * .07;
        if (t < 0 || t > 1) continue;
        if (k == s.kimden) t = 1 - t;
        final p = _yolda(_isYollari[i], t);
        canvas.drawCircle(
          p,
          12,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = ui.Gradient.radial(p, 12, [
              Color.lerp(renk, Colors.white, .5)!,
              renk.withValues(alpha: 0),
            ]),
        );
      }
    }
  }
}
