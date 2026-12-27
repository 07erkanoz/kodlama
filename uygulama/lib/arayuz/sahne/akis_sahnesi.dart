import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../dil/dil.dart';
import '../../model/is_durumu.dart';
import 'sahne.dart';

const _yesil = Color(0xFF3FDB63);
const _sari = Color(0xFFFFB80F);
const _turuncu = Color(0xFFFF7A1E);

/// Bir düğüm: bir ajanın işi ya da tek ajan çalışırken onun bir iş türü.
class _Dugum {
  _Dugum(this.kimlik, this.p);
  final String kimlik;
  AjanIsi? is_;

  /// Tek ajanda: oku, yaz, ara, komut, web.
  String? tur;
  Offset p, hedef = Offset.zero;
  bool sol = false;

  /// Dosya kartları düğümün dış yanında mı, altında mı.
  bool kartDista = false;

  /// Belirirken merkezden büyür; gidince küçülür.
  double boy = 0;
  bool gidiyor = false;
  double yanma = 0;
  int adim = 0;
  String? dosya;

  /// Yeni atılan adımların kartları: başladığı an.
  final kartlar = <double>[];
}

class _Panel {
  _Panel(this.ad, this.r);
  final String ad;
  Rect r;
}

/// Ajanlar arasında akan işler ve dosyalar.
class AkisOyunu extends SahneOyunu {
  final _dugumler = <String, _Dugum>{};
  var _paneller = <_Panel>[];
  AjanIsi? _merkez;
  bool _tek = false, _dik = false;
  Rect _sinir = const Rect.fromLTWH(0, 0, 1536, 1024);
  Offset _mrk = const Offset(768, 512);
  int _sonAdim = -1;
  Size _boyut = Size.zero;
  double _pay = 0;

  static const _turler = ['oku', 'yaz', 'ara', 'komut', 'web'];
  static const _enCok = 10;

  @override
  void ver(IsTablosu t) {
    super.ver(t);
    _tek = t.isler.length == 1;
    _merkez = _tek ? t.isler.first : t.sef;
    final yeni = <String>{};
    if (_tek) {
      final x = t.isler.first;
      for (final tur in _turler) {
        final k = '${x.kimlik}#$tur';
        yeni.add(k);
        final d = _dugumler[k] ??= _Dugum(k, _mrk);
        d
          ..tur = tur
          ..is_ = null
          ..gidiyor = false;
        if (x.eylem == tur && x.adim != _sonAdim) {
          _adim(d, d.adim + 1, x.dosya);
          d.yanma = 1;
        }
      }
      _sonAdim = x.adim;
    } else {
      final l = [
        for (final x in t.isler)
          if (x.kimlik != _merkez?.kimlik) x,
      ]..sort((a, b) => a.hal.index.compareTo(b.hal.index));
      for (final x in l.take(_enCok)) {
        yeni.add(x.kimlik);
        final d = _dugumler[x.kimlik] ??= _Dugum(x.kimlik, _mrk)..adim = x.adim;
        if (x.adim > d.adim) _adim(d, x.adim, x.dosya);
        d
          ..is_ = x
          ..tur = null
          ..adim = x.adim
          ..dosya = x.dosya ?? d.dosya
          ..gidiyor = false;
      }
    }
    for (final d in _dugumler.values) {
      if (!yeni.contains(d.kimlik)) d.gidiyor = true;
    }
    _yerlestir();
  }

  void _adim(_Dugum d, int adim, String? dosya) {
    d
      ..adim = adim
      ..dosya = dosya ?? d.dosya;
    if (d.kartlar.length < 5) d.kartlar.add(zaman);
  }

  // --- yerleşim (onaylanan görselin ölçüleri: 1536 × 1024)

  void _yerlestir() {
    final acik = [
      for (final d in _dugumler.values)
        if (!d.gidiyor) d,
    ];
    final projeler = <String, List<_Dugum>>{};
    for (final d in acik) {
      (projeler[d.is_?.projeKimligi ?? ''] ??= []).add(d);
    }
    String ad(String k) => k.isEmpty
        ? (_merkez?.proje ?? '')
        : acik.firstWhere((d) => d.is_?.projeKimligi == k).is_!.proje;
    // İki yan: kalabalık olan sağda, ötekiler dengeyi kuracak yere.
    final yan = [<(String, List<_Dugum>)>[], <(String, List<_Dugum>)>[]];
    final sirali = projeler.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    final bir = sirali.length < 2;
    if (bir) {
      final l = sirali.isEmpty ? <_Dugum>[] : sirali.first.value;
      final y = l.length ~/ 2;
      yan[0].add(('', l.sublist(0, y)));
      yan[1].add(('', l.sublist(y)));
    } else {
      final n = [0, 0];
      for (final e in sirali) {
        final i = n[1] <= n[0] ? 1 : 0;
        yan[i].add((ad(e.key), e.value));
        n[i] += e.value.length;
      }
    }
    _paneller = [];
    _dik ? _dikey(yan) : _yatay(yan);
    if (bir && acik.isNotEmpty) {
      _paneller = [_Panel(ad(sirali.first.key), _sinir.deflate(32))];
    }
  }

  void _yatay(List<List<(String, List<_Dugum>)>> yan) {
    double boy(List<(String, List<_Dugum>)> l) => l.fold<double>(
      -30,
      (a, p) => a + 30 + math.max(300, p.$2.length * 268 + 40),
    );
    // Çerçeve ekranın oranını alır: katlanırda ve tablette de tam oturur.
    final oran = _boyut.isEmpty ? 1.5 : _boyut.width / (_boyut.height - _pay);
    final h = [
      844.0,
      boy(yan[0]),
      boy(yan[1]),
      1536 / oran - 64,
    ].reduce(math.max);
    final en = math.max(1536.0, (h + 64) * oran);
    _mrk = Offset(en / 2, 90 + h / 2);
    _sinir = Rect.fromLTWH(0, 58, en, h + 64);
    // Geniş ekranda paneller genişler, merkeze uzaklık fazla açılmaz.
    final pay = (en - 1536) / 2, genis = 573 + pay * .7;
    for (var i = 0; i < 2; i++) {
      final sol = i == 0;
      final ek = yan[i].isEmpty ? 0.0 : (h - boy(yan[i])) / yan[i].length;
      var y = 90.0;
      for (final (ad, l) in yan[i]) {
        final ph = math.max(300.0, l.length * 268 + 40) + ek;
        final r = Rect.fromLTWH(sol ? 32 : en - 32 - genis, y, genis, ph);
        if (l.isNotEmpty) _paneller.add(_Panel(ad, r));
        for (final (k, d) in l.indexed) {
          final o = l.length == 2
              ? (k == 0 ? .235 : .755)
              : (k + .5) / l.length;
          final dy = y + ph * o - 14, x = _yatayYer(sol, d, dy);
          d
            ..sol = sol
            ..hedef = Offset(
              sol ? x + pay * .35 : en - 1536 + x - pay * .35,
              dy,
            );
        }
        y += ph + 30;
      }
    }
  }

  void _dikey(List<List<(String, List<_Dugum>)>> yan) {
    double boy((String, List<_Dugum>) p) =>
        p.$2.isEmpty ? 0 : ((p.$2.length + 1) ~/ 2) * 300 + 70;
    // Yer varsa düğümler ferahlar: ekranın boyuna yayılır.
    final toplam = [...yan[0], ...yan[1]].fold<double>(0, (a, p) => a + boy(p));
    final ekran = _boyut.isEmpty ? 1.6 : (_boyut.height - _pay) / _boyut.width;
    final bos = (1000 * ekran - toplam - 520).clamp(0.0, 900.0);
    var y = 40.0;
    void koy(List<(String, List<_Dugum>)> l) {
      for (final (ad, d) in l) {
        if (d.isEmpty) continue;
        final h = boy((ad, d)) + bos / 4;
        _paneller.add(_Panel(ad, Rect.fromLTWH(28, y, 944, h)));
        for (final (k, x) in d.indexed) {
          x
            ..sol = k.isEven
            ..hedef = Offset(
              k.isEven ? 336 : 664,
              y + 150 + bos / 8 + (k ~/ 2) * 300,
            );
        }
        y += h + 30;
      }
    }

    koy(yan[0]);
    y += 60 + bos / 5;
    _mrk = Offset(500, y + 130);
    y += 260 + 110 + bos / 5;
    koy(yan[1]);
    _sinir = Rect.fromLTRB(-4, 0, 1004, y + 10);
  }

  /// Kartlar hattın altında kalmasın: soldaki düğüm merkezden aşağıdaysa kartı
  /// altında, değilse dış yanında durur.
  double _yatayYer(bool sol, _Dugum d, double y) {
    d.kartDista = sol && _yigin(d) && y < _mrk.dy + 120;
    return sol ? (d.kartDista ? 400 : 178) : (_yigin(d) ? 1174 : 1226);
  }

  bool _yigin(_Dugum d) =>
      d.is_ != null &&
          d.is_!.hal != IsHali.bekliyor &&
          d.is_!.hal != IsHali.bitti &&
          d.adim > 0 ||
      d.tur != null && d.adim > 0;

  // --- zaman ve kamera

  double _s = 0, _elle = 0;
  Offset _k = Offset.zero;

  static double _yak(double a, double b, double dt, double h) =>
      a + (b - a) * (1 - math.exp(-dt * h));

  @override
  void ilerle(double dt, Size boyut) {
    zaman += dt;
    final dik = boyut.height > boyut.width * 1.15;
    if (dik != _dik ||
        _pay != ustPay + altPay ||
        (boyut - _boyut as Offset).distance > 1) {
      _dik = dik;
      _pay = ustPay + altPay;
      _boyut = boyut;
      _yerlestir();
      _s = 0;
    }
    for (final d in _dugumler.values) {
      if (d.boy < .02 && !d.gidiyor) d.p = Offset.lerp(_mrk, d.hedef, .55)!;
      d
        ..p = Offset.lerp(d.p, d.hedef, 1 - math.exp(-dt * 4))!
        ..boy = _yak(d.boy, d.gidiyor ? 0 : 1, dt, d.gidiyor ? 7 : 4)
        ..yanma = math.max(0, d.yanma - dt / 9)
        ..kartlar.removeWhere((t) => zaman - t > 2.2);
    }
    _dugumler.removeWhere((_, d) => d.gidiyor && d.boy < .03);
    if (_elle > 0 && (_elle -= dt) > 0) return;
    final (k, s) = _hedefKamera(boyut);
    if (_s == 0) {
      _k = k;
      _s = s;
    } else {
      _k = Offset.lerp(_k, k, 1 - math.exp(-dt * 2.5))!;
      _s = _yak(_s, s, dt, 2.5);
    }
  }

  (Offset, double) _hedefKamera(Size b) {
    final s = math.min(
      b.width / _sinir.width,
      (b.height - ustPay - altPay) / _sinir.height,
    );
    return (_sinir.center - Offset(0, (ustPay - altPay) / 2 / s), s);
  }

  @override
  void surukle(Offset d, double olcek, Offset nokta, Size boyut) {
    if (_s == 0) return;
    _elle = 60;
    final o = boyut.center(Offset.zero);
    final once = _k + (nokta - o) / _s;
    final enAz = _hedefKamera(boyut).$2 * .8;
    _s = (_s * olcek).clamp(enAz, enAz * 6);
    final k = once - (nokta - o) / _s - d / _s;
    _k = Offset(
      k.dx.clamp(_sinir.left, _sinir.right),
      k.dy.clamp(_sinir.top, _sinir.bottom),
    );
  }

  @override
  void birak() => _elle = 6;

  Offset _ekran(Offset p) => (p - _k) * _s + _boyut.center(Offset.zero);

  @override
  List<IsYeri> yerler(Size boyut) => [
    for (final d in _dugumler.values)
      if (d.is_ != null && !d.gidiyor)
        IsYeri(
          d.is_!,
          _ekran(d.p + const Offset(0, 90)),
          Rect.fromCenter(
            center: _ekran(d.p),
            width: math.max(48, 190 * _s),
            height: math.max(48, 230 * _s),
          ),
        ),
    if (_merkez != null)
      IsYeri(
        _merkez!,
        _ekran(_mrk + const Offset(0, 140)),
        Rect.fromCenter(
          center: _ekran(_mrk),
          width: 256 * _s,
          height: 256 * _s,
        ),
      ),
  ];

  // --- çizim

  /// Son iş kaldırılırken kutuları hâlâ solar: tablo boş olabilir.
  Color get _anaRenk {
    final x = _merkez ?? tablo.isler.firstOrNull;
    return x == null ? _turuncu : _renk(x);
  }

  Color _renk(AjanIsi x) => switch (x.hal) {
    IsHali.bekliyor => _sari,
    IsHali.hata => hataRengi,
    IsHali.bitti => _yesil,
    _ => sahneRengi(x.ajan),
  };

  @override
  void ciz(Canvas c, Size boyut) {
    c.drawRect(Offset.zero & boyut, Paint()..color = const Color(0xFF0F1115));
    c.save();
    c.translate(boyut.width / 2, boyut.height / 2);
    c.scale(_s);
    c.translate(-_k.dx, -_k.dy);
    for (final p in _paneller) {
      _panel(c, p.r);
    }
    for (final d in _dugumler.values) {
      _hat(c, d);
    }
    _merkezCiz(c);
    for (final d in _dugumler.values) {
      _dugum(c, d);
    }
    c.restore();
    _yazilar(c);
    _sozCiz(c);
  }

  void _panel(Canvas c, Rect r) {
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(38));
    c.drawRRect(
      rr,
      Paint()
        ..shader = ui.Gradient.linear(r.topCenter, r.bottomCenter, const [
          Color(0xFF1C1D21),
          Color(0xFF15161A),
        ]),
    );
    c.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..shader = ui.Gradient.linear(r.topCenter, r.bottomCenter, const [
          Color(0xFF4A4C51),
          Color(0xFF2B2D32),
        ]),
    );
  }

  /// Camdan kutu: üstü aydınlık, altı koyu, gölgesi yumuşak.
  void _kutu(Canvas c, Rect r, double yari) {
    for (var i = 4; i > 0; i--) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          r.shift(const Offset(0, 7)).inflate(i * 3.5),
          Radius.circular(yari + i * 3.5),
        ),
        Paint()..color = const Color(0x1C000000),
      );
    }
    final rr = RRect.fromRectAndRadius(r, Radius.circular(yari));
    c.drawRRect(
      rr,
      Paint()
        ..shader = ui.Gradient.linear(
          r.topCenter,
          r.bottomCenter,
          const [Color(0xFF2E3034), Color(0xFF1F2024), Color(0xFF17181B)],
          const [0, .35, 1],
        ),
    );
    c.drawRRect(
      rr.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..shader = ui.Gradient.linear(r.topCenter, r.bottomCenter, const [
          Color(0xFF55575C),
          Color(0xFF26282C),
        ]),
    );
  }

  void _halka(Canvas c, Offset o, double r, Color k, double guc, double en) {
    c.drawCircle(o, r, Paint()..color = const Color(0xFF17181B));
    final p = Paint()..style = PaintingStyle.stroke;
    for (var i = 3; i > 0; i--) {
      c.drawCircle(
        o,
        r,
        p
          ..strokeWidth = en + i * 5
          ..color = k.withValues(alpha: .055 * guc),
      );
    }
    c.drawCircle(
      o,
      r,
      p
        ..strokeWidth = en
        ..color = Color.lerp(const Color(0xFF3A3C41), k, .25 + .75 * guc)!,
    );
  }

  void _merkezCiz(Canvas c) {
    if (tablo.isler.isEmpty && _dugumler.isEmpty) {
      _kutu(c, Rect.fromCenter(center: _mrk, width: 258, height: 262), 50);
      _halka(c, _mrk, 100, const Color(0xFF6B6E75), .3, 6);
      _simge(c, _mrk, 1.75, 'ajan', .5);
      return;
    }
    final x = _merkez;
    final k = x == null ? _turuncu : _renk(x);
    final suruyor = tablo.isler.any((x) => x.suruyor);
    final n = suruyor ? .8 + .2 * math.sin(zaman * 1.8) : .8;
    _kutu(c, Rect.fromCenter(center: _mrk, width: 258, height: 262), 50);
    _halka(c, _mrk, 100, k, n, 6);
    if (suruyor) _donenIsik(c, _mrk, 100, k, .55);
    _simge(
      c,
      _mrk,
      1.75,
      _tek ? (x!.hal == IsHali.bitti ? 'bitti' : 'robot') : 'ajan',
      1,
      x?.hal == IsHali.bitti ? _yesil : Colors.white,
    );
    if (x?.hal == IsHali.bekliyor)
      _duraklat(c, _mrk + const Offset(88, 88), 1.35);
  }

  /// Halkanın üstünde dolaşan parıltı: çalışıyor.
  void _donenIsik(Canvas c, Offset o, double r, Color k, double hiz) {
    final a = zaman * hiz * 2 * math.pi % (2 * math.pi);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 6; i++) {
      c.drawArc(
        Rect.fromCircle(center: o, radius: r),
        a - i * .1,
        .1,
        false,
        p
          ..strokeWidth = 6 - i * .4
          ..color = Color.lerp(k, Colors.white, .85 - i * .13)!,
      );
    }
  }

  void _duraklat(Canvas c, Offset o, double b) {
    for (var i = 0; i < 3; i++) {
      final t = (zaman * .45 + i / 3) % 1;
      c.drawCircle(
        o,
        (27 + 36 * t) * b,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 * b
          ..color = _sari.withValues(alpha: .5 * (1 - t)),
      );
    }
    c.drawCircle(o, 27 * b, Paint()..color = const Color(0xFF3A2A08));
    c.drawCircle(
      o,
      26 * b,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5 * b
        ..color = _sari,
    );
    final p = Paint()
      ..color = Colors.white
      ..strokeWidth = 4.5 * b
      ..strokeCap = StrokeCap.round;
    for (final x in const [-5.0, 5.0]) {
      c.drawLine(o + Offset(x, -8) * b, o + Offset(x, 8) * b, p);
    }
  }

  // Merkezden düğüme iki hat: üstteki işi götürür, alttaki sonucu getirir.
  Path _yol(_Dugum d, double kay) {
    final yon = d.sol ? -1.0 : 1.0;
    if (_dik) {
      final alt = d.p.dy > _mrk.dy ? 1.0 : -1.0;
      final x = _mrk.dx + yon * (26 + (kay + 1) * 9);
      final bas = Offset(x, _mrk.dy + alt * 128);
      final son = Offset(d.p.dx - yon * -1 * 0 - yon * 74, d.p.dy + kay * 20);
      final o = Offset(_mrk.dx + yon * (22 + (kay + 1) * 6), son.dy);
      return Path()
        ..moveTo(bas.dx, bas.dy)
        ..cubicTo(
          x,
          bas.dy + (son.dy - bas.dy) * .5,
          o.dx,
          son.dy - (son.dy - bas.dy) * .16,
          son.dx,
          son.dy,
        );
    }
    final son = Offset(d.p.dx - yon * 74, d.p.dy + kay * 25);
    final dy = d.p.dy - _mrk.dy;
    final yan = dy.sign;
    if (!d.sol && dy.abs() > 155) {
      // Yukarıdaki ve aşağıdaki düğüme kutunun köşesinden çıkılır; dıştaki
      // hat üst (alt) kenardan, içteki yan kenardan.
      final dis = kay == yan || kay == 0;
      final bas = _mrk + (dis ? Offset(98, yan * 130) : Offset(127, yan * 104));
      final f = son - bas;
      return Path()
        ..moveTo(bas.dx, bas.dy)
        ..cubicTo(
          bas.dx + f.dx * .22,
          bas.dy + f.dy * .58,
          bas.dx + f.dx * .52,
          son.dy,
          son.dx,
          son.dy,
        );
    }
    final bas = _mrk + Offset(yon * 129, dy.clamp(-60.0, 60.0) * .7 + kay * 8);
    final f = son.dx - bas.dx;
    return Path()
      ..moveTo(bas.dx, bas.dy)
      ..cubicTo(
        bas.dx + f * .36,
        bas.dy + (son.dy - bas.dy) * .06,
        bas.dx + f * .46,
        son.dy,
        son.dx,
        son.dy,
      );
  }

  void _hat(Canvas c, _Dugum d) {
    final x = d.is_;
    final al = d.boy.clamp(0.0, 1.0);
    if (al < .05) return;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    Path uza(Path y) {
      if (al > .98) return y;
      final m = y.computeMetrics().first;
      return m.extractPath(0, m.length * al);
    }

    final hal = x?.hal;
    if (hal == IsHali.bitti) {
      c.drawPath(
        uza(_yol(d, 0)),
        p
          ..strokeWidth = 3.5
          ..color = const Color(0xFF46604E),
      );
      return;
    }
    if (hal == IsHali.bekliyor) {
      final m = _yol(d, 0).computeMetrics().first;
      p
        ..strokeWidth = 3.5
        ..color = _sari.withValues(alpha: .75 + .25 * math.sin(zaman * 3));
      for (var t = 0.0; t < m.length * al; t += 21) {
        c.drawPath(m.extractPath(t, t + 12), p);
      }
      return;
    }
    final k = x == null ? _anaRenk : _renk(x);
    final guc = x != null
        ? (hal == IsHali.dusunuyor ? .6 : 1.0)
        : (_merkez?.suruyor ?? false)
        ? .22 + .78 * math.min(1.0, d.yanma * 1.6)
        : .22;
    for (final (i, kay) in const [(0, -1.0), (1, 1.0)]) {
      final y = uza(_yol(d, kay));
      c.drawPath(
        y,
        p
          ..strokeWidth = 11
          ..color = k.withValues(alpha: .07 * guc),
      );
      c.drawPath(
        y,
        p
          ..strokeWidth = 3.5
          ..color = Color.lerp(const Color(0xFF24262B), k, .15 + .7 * guc)!,
      );
      if (al < .9) continue;
      final m = y.computeMetrics().first;
      final geri = i == 1;
      double yer(double t) => m.length * (geri ? 1 - t : t);
      final akan = x != null
          ? x.suruyor
          : d.yanma > .05 && (_merkez?.suruyor ?? false);
      if (!akan) continue;
      // İki hatta ara ara nokta, ikisi arasında belge.
      final tohum = d.kimlik.hashCode % 97 / 97;
      final belge = hal != IsHali.dusunuyor;
      for (var n = 0; n < 2; n++) {
        final t = (zaman * .13 + tohum + n / 2 + i * .27) % 1;
        final s = math.sin(t * math.pi).clamp(0.0, .35) / .35;
        final u = m.getTangentForOffset(yer(t));
        if (u != null && belge) {
          _belge(c, u.position, geri ? -u.vector : u.vector, k, s, 1 - .12 * n);
        }
        final v = m.getTangentForOffset(yer((t + .22) % 1));
        if (v != null) {
          c.drawCircle(v.position, 7, Paint()..color = k.withValues(alpha: .3));
          c.drawCircle(v.position, 3.2, Paint()..color = Colors.white);
        }
      }
      // Gerçekten atılan her adım, düğümden merkeze parlak bir belge yollar.
      if (geri) {
        for (final b in d.kartlar) {
          final t = Curves.easeInOut.transform(((zaman - b) / 2.2).clamp(0, 1));
          final u = m.getTangentForOffset(yer(t));
          if (u != null) _belge(c, u.position, -u.vector, k, 1, 1.35);
        }
      }
    }
  }

  void _belge(Canvas c, Offset o, Offset yon, Color k, double al, double b) {
    if (al < .02) return;
    final iz = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.6 * b;
    for (final (y, u) in const [(-7.0, 34.0), (0.0, 48.0), (7.0, 30.0)]) {
      final a = o + Offset(0, y * b);
      final z = a - yon * u * b;
      iz.shader = ui.Gradient.linear(a, z, [
        k.withValues(alpha: .75 * al),
        k.withValues(alpha: 0),
      ]);
      c.drawLine(a, z, iz);
    }
    c.drawCircle(
      o,
      30 * b,
      Paint()
        ..shader = ui.Gradient.radial(o, 30 * b, [
          k.withValues(alpha: .5 * al),
          k.withValues(alpha: 0),
        ]),
    );
    final p = _belgeYolu(o, 11 * b, 13 * b, 7 * b, 3 * b);
    c.drawPath(
      p,
      Paint()
        ..color = Color.lerp(k, Colors.white, .35)!.withValues(alpha: .85 * al),
    );
    c.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2.6 * b
        ..color = Colors.white.withValues(alpha: al),
    );
  }

  static Path _belgeYolu(Offset o, double w, double h, double kose, double r) =>
      Path()
        ..moveTo(o.dx - w + r, o.dy - h)
        ..lineTo(o.dx + w - kose, o.dy - h)
        ..lineTo(o.dx + w, o.dy - h + kose)
        ..lineTo(o.dx + w, o.dy + h - r)
        ..quadraticBezierTo(o.dx + w, o.dy + h, o.dx + w - r, o.dy + h)
        ..lineTo(o.dx - w + r, o.dy + h)
        ..quadraticBezierTo(o.dx - w, o.dy + h, o.dx - w, o.dy + h - r)
        ..lineTo(o.dx - w, o.dy - h + r)
        ..quadraticBezierTo(o.dx - w, o.dy - h, o.dx - w + r, o.dy - h);

  void _dugum(Canvas c, _Dugum d) {
    final b = Curves.easeOutBack.transform(d.boy.clamp(0.0, 1.0));
    if (b < .03) return;
    final x = d.is_;
    final k = x == null ? _anaRenk : _renk(x);
    if (_yigin(d) && d.boy > .9) _yiginCiz(c, d, k);
    c.save();
    c.translate(d.p.dx, d.p.dy);
    c.scale(b);
    _kutu(c, Rect.fromCenter(center: Offset.zero, width: 150, height: 154), 32);
    final guc = x != null
        ? 1.0
        : d.adim > 0
        ? .45 + .55 * math.min(1.0, d.yanma * 1.6)
        : .12;
    _halka(c, Offset.zero, 58.5, k, guc, 5);
    if (x?.hal == IsHali.calisiyor) {
      _donenIsik(c, Offset.zero, 58.5, k, .7);
    } else if (x?.hal == IsHali.dusunuyor) {
      for (var i = 0; i < 3; i++) {
        final t = .5 + .5 * math.sin(zaman * 4 - i * .9);
        c.drawCircle(
          Offset(-18.0 + 18 * i, 0),
          4.5 + 2 * t,
          Paint()..color = Colors.white.withValues(alpha: .35 + .65 * t),
        );
      }
    }
    if (x?.hal != IsHali.dusunuyor) {
      _simge(
        c,
        Offset.zero,
        1,
        x?.hal == IsHali.bitti ? 'bitti' : (d.tur ?? x?.eylem ?? ''),
        x != null || d.adim > 0 ? 1 : .35,
        x?.hal == IsHali.bitti ? _yesil : Colors.white,
      );
    }
    if (x?.hal == IsHali.bekliyor) _duraklat(c, const Offset(60, 56), 1);
    c.restore();
  }

  Offset _yiginYeri(_Dugum d) => _dik
      ? d.p + Offset(d.sol ? -200 : 200, 0)
      : !d.sol
      ? d.p + const Offset(210, 0)
      : d.kartDista
      ? d.p + const Offset(-210, 0)
      : d.p + const Offset(208, 70);

  /// Dokunulan dosyaların kartları: iş ilerledikçe üst üste birikir.
  void _yiginCiz(Canvas c, _Dugum d, Color k) {
    final o = _yiginYeri(d);
    final n = d.adim < 3
        ? 1
        : d.adim < 8
        ? 2
        : 3;
    for (var i = n - 1; i >= 0; i--) {
      _kutu(
        c,
        Rect.fromCenter(
          center: o + Offset(i * -10.5 + 5, i * -20.5 + 9),
          width: 180 - i * 6,
          height: 116,
        ),
        19,
      );
    }
    final sol = o + const Offset(5 - 68, 9);
    final p = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 12;
    void cizgi(double y, double a, double b, Color r) =>
        c.drawLine(sol + Offset(a, y), sol + Offset(b, y), p..color = r);
    cizgi(-29, 0, 56, const Color(0xFF66686D));
    cizgi(-1, 0, 107, const Color(0xFF66686D));
    cizgi(28, 0, 126, const Color(0xFF46484D));
    final plan = (d.is_ ?? _merkez)?.plan;
    if (d.tur == null && plan != null && plan.$2 > 0) {
      final u = 126.0 * plan.$1 / plan.$2;
      cizgi(28, 0, math.max(u, 1), k);
      cizgi(28, math.max(u - 6, 0), math.max(u, 1), Colors.white70);
      return;
    }
    // Listesi olmayan iş yüzde uydurmaz: ışık gidip gelir.
    final aktif = d.is_?.suruyor ?? d.yanma > .05;
    if (!aktif) return;
    final t = .5 - .5 * math.cos(zaman * 1.5 + d.kimlik.hashCode % 7);
    cizgi(28, t * 86, t * 86 + 40, k);
    cizgi(28, t * 86 + 34, t * 86 + 40, Colors.white70);
  }

  /// Görseldeki ince beyaz çizgi simgeler.
  void _simge(
    Canvas c,
    Offset o,
    double b,
    String ad,
    double al, [
    Color renk = Colors.white,
  ]) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2 * (b > 1 ? .62 * b : 1)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = (renk == Colors.white ? const Color(0xFFF1F1F3) : renk)
          .withValues(alpha: al);
    Offset q(double x, double y) => o + Offset(x, y) * b;
    void yol(List<Offset> l) => c.drawPath(Path()..addPolygon(l, false), p);
    switch (ad) {
      case 'bitti':
        p.strokeWidth = 7 * b;
        yol([q(-28, 4), q(-11, 21), q(28, -18)]);
      case 'oku':
        c.drawPath(_belgeYolu(o, 24 * b, 30 * b, 17 * b, 4 * b), p);
        yol([q(7, -30), q(7, -13), q(24, -13)]);
      case 'yaz':
        yol([q(-16, -19), q(-34, 0), q(-16, 19)]);
        yol([q(16, -19), q(34, 0), q(16, 19)]);
      case 'ara':
        c.drawCircle(q(-6, -6), 21 * b, p);
        yol([q(10, 10), q(27, 27)]);
      case 'komut':
        yol([q(-26, -18), q(-8, 0), q(-26, 18)]);
        yol([q(0, 20), q(26, 20)]);
      case 'web':
        c.drawCircle(o, 32 * b, p);
        c.drawOval(
          Rect.fromCenter(center: o, width: 28 * b, height: 64 * b),
          p,
        );
        yol([q(-32, 0), q(32, 0)]);
        yol([q(-27, -16), q(27, -16)]);
        yol([q(-27, 16), q(27, 16)]);
      case 'plan':
        for (final y in const [-18.0, 0.0, 18.0]) {
          c.drawCircle(q(-24, y), 3 * b, p);
          yol([q(-10, y), q(27, y)]);
        }
      case 'ajan':
        c.drawCircle(q(0, -25), 7.5 * b, p);
        yol([q(0, -17), q(0, 12)]);
        c.drawPath(
          Path()
            ..moveTo(q(-26, 12).dx, q(-26, 12).dy)
            ..lineTo(q(-26, 6).dx, q(-26, 6).dy)
            ..quadraticBezierTo(
              q(-26, -1).dx,
              q(-26, -1).dy,
              q(-19, -1).dx,
              q(-19, -1).dy,
            )
            ..lineTo(q(19, -1).dx, q(19, -1).dy)
            ..quadraticBezierTo(
              q(26, -1).dx,
              q(26, -1).dy,
              q(26, 6).dx,
              q(26, 6).dy,
            )
            ..lineTo(q(26, 12).dx, q(26, 12).dy),
          p,
        );
        for (final x in const [-26.0, 0.0, 26.0]) {
          c.drawCircle(q(x, 20), 7.5 * b, p);
        }
      default:
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: q(0, 5), width: 54 * b, height: 40 * b),
            Radius.circular(11 * b),
          ),
          p,
        );
        yol([q(0, -15), q(0, -26)]);
        c.drawCircle(q(0, -29), 3 * b, p);
        c.drawCircle(q(-11, 4), 2 * b, p);
        c.drawCircle(q(11, 4), 2 * b, p);
    }
  }

  // --- yazılar: ekran boyunda, her yakınlıkta okunur

  void _yaz(
    Canvas c,
    String m,
    Offset orta,
    TextStyle s,
    double en, {
    bool sola = false,
  }) {
    if (m.isEmpty || en < 24) return;
    final t = yazi(m, s, en: en.roundToDouble());
    t.paint(c, sola ? orta : orta - Offset(t.width / 2, 0));
  }

  static const _ad = TextStyle(
    color: Color(0xFFF1F1F3),
    fontSize: 12,
    fontWeight: FontWeight.w600,
  );
  static const _alt = TextStyle(color: Color(0xFF9A9CA3), fontSize: 11);

  void _yazilar(Canvas c) {
    for (final p in _paneller) {
      _yaz(
        c,
        p.ad,
        _ekran(p.r.topLeft) + Offset(30 * _s + 4, 14 * _s + 2),
        _alt.copyWith(fontWeight: FontWeight.w600),
        (p.r.width - 80) * _s,
        sola: true,
      );
    }
    final en = math.max((_dik ? 420 : 286) * _s, 84.0);
    for (final d in _dugumler.values) {
      if (d.boy < .85 || d.gidiyor) continue;
      final x = d.is_;
      final o =
          _ekran(d.p + Offset(_dik ? (d.sol ? -96 : 96) : 0, 84)) +
          const Offset(0, 3);
      if (x != null) {
        _yaz(c, x.baslik, o, _ad, en);
        _yaz(
          c,
          x.suruyor && x.ne.isNotEmpty ? x.ne : halAdi(x.hal),
          o + const Offset(0, 16),
          _alt.copyWith(
            color: x.hal == IsHali.calisiyor || x.hal == IsHali.dusunuyor
                ? null
                : _renk(x),
          ),
          en,
        );
      } else {
        _yaz(
          c,
          _turAdi(d.tur!),
          _ekran(d.p + const Offset(0, 84)) + const Offset(0, 3),
          _ad,
          en,
        );
        if (d.adim > 0) {
          _yaz(
            c,
            d.dosya ?? tx('{n} kez', {'n': d.adim}),
            _ekran(d.p + const Offset(0, 84)) + const Offset(0, 19),
            _alt,
            en,
          );
        }
      }
      if (!_dik && x != null && _yigin(d) && d.dosya != null) {
        _yaz(
          c,
          d.dosya!,
          _ekran(_yiginYeri(d) + const Offset(5, 74)),
          _alt,
          200 * _s,
        );
      }
    }
    final x = _merkez;
    final o = _ekran(_mrk + const Offset(0, 140)) + const Offset(0, 4);
    if (tablo.isler.isEmpty) {
      _yaz(c, tx('Çalışan ajan yok'), o, _alt, 260);
    } else if (_dik) {
      // Dikeyde hatlar altından geçer: ad kutunun yanında durur.
      final y = _ekran(_mrk + const Offset(150, -26));
      _yaz(c, x?.baslik ?? tx('Atölye'), y, _ad, 330 * _s, sola: true);
      if (x != null)
        _yaz(
          c,
          x.suruyor ? x.ne : halAdi(x.hal),
          y + const Offset(0, 16),
          _alt,
          330 * _s,
          sola: true,
        );
    } else {
      _yaz(c, x?.baslik ?? tx('Atölye'), o, _ad, 300 * _s);
      if (x != null)
        _yaz(
          c,
          x.suruyor ? x.ne : halAdi(x.hal),
          o + const Offset(0, 16),
          _alt,
          300 * _s,
        );
    }
  }

  static String _turAdi(String t) => switch (t) {
    'oku' => tx('Dosya okuma'),
    'yaz' => tx('Kod yazma'),
    'ara' => tx('Arama'),
    'komut' => tx('Komut'),
    _ => tx('Web'),
  };

  /// Yönetenle iş arasında geçen son söz, kısa süre üstte görünür.
  void _sozCiz(Canvas c) {
    final s = tablo.soz;
    if (s == null || s.metin.isEmpty) return;
    final gecen = DateTime.now().difference(s.an).inMilliseconds / 1000;
    if (gecen > 7) return;
    final d = _dugumler[s.kime] ?? _dugumler[s.kimden];
    if (d == null || d.is_ == null) return;
    final al = (math.min(gecen, 7 - gecen) * 3).clamp(0.0, 1.0);
    final m = _yol(d, 0).computeMetrics().first;
    final t = Curves.easeInOut.transform((gecen / 5).clamp(.12, .8));
    final o = _ekran(
      m
          .getTangentForOffset(m.length * (d.kimlik == s.kime ? t : 1 - t))!
          .position,
    );
    final y = yazi(
      s.metin,
      _ad.copyWith(
        color: Colors.white.withValues(alpha: (al * 10).round() / 10),
      ),
      en: 190,
      satir: 2,
    );
    final r = Rect.fromCenter(
      center: o,
      width: y.width + 22,
      height: y.height + 14,
    );
    final kay = Offset(
      math.max(6 - r.left, 0) - math.max(r.right - _boyut.width + 6, 0),
      0,
    );
    final rr = RRect.fromRectAndRadius(r.shift(kay), const Radius.circular(12));
    c.drawRRect(
      rr,
      Paint()..color = const Color(0xFF26282D).withValues(alpha: .95 * al),
    );
    c.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = _renk(d.is_!).withValues(alpha: al),
    );
    y.paint(c, r.shift(kay).topLeft + const Offset(11, 7));
  }
}
