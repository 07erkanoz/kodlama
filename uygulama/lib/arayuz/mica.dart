import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../servis/duvar_kagidi.dart';
import 'tema.dart';

/// Mica: pencerenin zemini duvar kâğıdından renk alır. Resim bir kez küçültülüp
/// bulanıklaştırılır (96×60 piksel); sonra her karede yalnız o küçük resim
/// büyütülerek çizilir, çalışırken bulanıklık hesaplanmaz. Duvar kâğıdı
/// bilinmiyorsa (ve Android'de) üç renkli yumuşak bir geçiş çizilir.
class Mica extends ChangeNotifier {
  Mica._();
  static final ornek = Mica._();

  static const _en = 96, _boy = 60;
  static const varsayilanKoyu = [
    Color(0xFF2A3A58),
    Color(0xFF1F2A40),
    Color(0xFF43333A),
  ];
  static const varsayilanAcik = [
    Color(0xFFD3E4F5),
    Color(0xFFE4EAF2),
    Color(0xFFF2E6DA),
  ];

  ui.Image? _koyu, _acik;
  List<Color> _renkKoyu = varsayilanKoyu, _renkAcik = varsayilanAcik;
  String? _iz;
  Future<void>? _surer;

  ui.Image? resim(bool koyu) => koyu ? _koyu : _acik;
  List<Color> renkler(bool koyu) => koyu ? _renkKoyu : _renkAcik;

  /// Duvar kâğıdını okur; değişmediyse hiçbir şey yapmaz. Uygulama öne
  /// gelince yeniden çağrılır: duvar kâğıdı değişmiş olabilir.
  Future<void> yenile() =>
      _surer ??= _yenile().whenComplete(() => _surer = null);

  Future<void> _yenile() async {
    if (Tema.saydam == 0) return;
    try {
      final l = await DuvarKagidi.renkler();
      if (l != null) {
        if (_iz == '$l') return;
        _iz = '$l';
        _renkKoyu = paletten(l, true);
        _renkAcik = paletten(l, false);
        notifyListeners();
        return;
      }
      final f = await DuvarKagidi.dosya();
      if (f == null) return;
      final d = await f.stat();
      final iz = '${f.path}|${d.modified.microsecondsSinceEpoch}|${d.size}';
      if (iz == _iz) return;
      final kaynak = await _kucult(await f.readAsBytes());
      final koyu = await _resme(boya(kaynak, _en, _boy, koyu: true));
      final acik = await _resme(boya(kaynak, _en, _boy, koyu: false));
      _iz = iz;
      // Eskisi o an çizilen karede olabilir: bırakılır, çöp toplayıcı kapatır.
      _koyu = koyu;
      _acik = acik;
      notifyListeners();
    } catch (_) {
      // Okunamayan ya da tanınmayan resim: Atölye'nin renkleri kalır.
    }
  }

  static Future<Uint8List> _kucult(Uint8List b) async {
    final c = await ui.instantiateImageCodec(
      b,
      targetWidth: _en,
      targetHeight: _boy,
    );
    final i = (await c.getNextFrame()).image;
    final v = await i.toByteData();
    i.dispose();
    c.dispose();
    return v!.buffer.asUint8List();
  }

  static Future<ui.Image> _resme(Uint8List b) {
    final s = Completer<ui.Image>();
    ui.decodeImageFromPixels(b, _en, _boy, ui.PixelFormat.rgba8888, s.complete);
    return s.future;
  }

  /// Resmi bulanıklaştırır; renkleri kalır, parlaklığı temaya göre sabitlenir:
  /// hangi duvar kâğıdı olursa olsun yazı okunur.
  @visibleForTesting
  static Uint8List boya(Uint8List b, int en, int boy, {required bool koyu}) {
    final sigma = en * .065;
    final r = (sigma * 2.6).ceil();
    final cek = [
      for (var i = -r; i <= r; i++) math.exp(-i * i / (2 * sigma * sigma)),
    ];
    final top = cek.reduce((a, b) => a + b);
    var v = Float64List(en * boy * 3);
    for (var i = 0; i < en * boy; i++) {
      for (var k = 0; k < 3; k++) {
        v[i * 3 + k] = b[i * 4 + k] / 255;
      }
    }
    for (final yatay in [true, false]) {
      final y = Float64List(v.length);
      for (var s = 0; s < boy; s++) {
        for (var x = 0; x < en; x++) {
          for (var i = -r; i <= r; i++) {
            final sx = yatay ? (x + i).clamp(0, en - 1) : x;
            final ss = yatay ? s : (s + i).clamp(0, boy - 1);
            final c = cek[i + r] / top;
            for (var k = 0; k < 3; k++) {
              y[(s * en + x) * 3 + k] += v[(ss * en + sx) * 3 + k] * c;
            }
          }
        }
      }
      v = y;
    }
    double isik(int i) =>
        v[i * 3] * .299 + v[i * 3 + 1] * .587 + v[i * 3 + 2] * .114;
    var orta = 0.0;
    for (var i = 0; i < en * boy; i++) {
      orta += isik(i) / (en * boy);
    }
    final (hedef, oynak, doygun) = koyu ? (.22, .35, 2.0) : (.86, .10, 1.0);
    final son = Uint8List(en * boy * 4);
    final p = Float64List(3);
    for (var i = 0; i < en * boy; i++) {
      final l = isik(i);
      for (var k = 0; k < 3; k++) {
        final d = hedef + (l - orta) * oynak + (v[i * 3 + k] - l) * doygun;
        p[k] = d.clamp(0.0, 1.0);
      }
      // Çok doygun renk (ör. düz yeşil) kırpılınca parlar ya da kararır:
      // gerçek parlaklığı sınırda tutulur.
      final g =
          .2126 * math.pow(p[0], 2.2) +
          .7152 * math.pow(p[1], 2.2) +
          .0722 * math.pow(p[2], 2.2);
      if (koyu && g > .07) {
        final o = math.pow(.07 / g, 1 / 2.2);
        for (var k = 0; k < 3; k++) {
          p[k] *= o;
        }
      } else if (!koyu && g < .68) {
        final o = (.68 - g) / (1 - g);
        for (var k = 0; k < 3; k++) {
          p[k] = math
              .pow(math.pow(p[k], 2.2) * (1 - o) + o, 1 / 2.2)
              .toDouble();
        }
      }
      for (var k = 0; k < 3; k++) {
        son[i * 4 + k] = (p[k] * 255).round();
      }
      son[i * 4 + 3] = 255;
    }
    return son;
  }

  /// Android'in renklerinden üç duraklı geçiş: tonu duvar kâğıdından,
  /// açıklığı temadan gelir.
  @visibleForTesting
  static List<Color> paletten(List<int> renkler, bool koyu) {
    final kalip = koyu ? varsayilanKoyu : varsayilanAcik;
    return [
      for (var i = 0; i < 3; i++)
        () {
          final h = HSLColor.fromColor(
            Color(renkler[i % renkler.length]).withValues(alpha: 1),
          );
          return HSLColor.fromAHSL(
            1,
            h.hue,
            math.min(h.saturation * (koyu ? .6 : .8), koyu ? .36 : .6),
            HSLColor.fromColor(kalip[i]).lightness,
          ).toColor();
        }(),
    ];
  }
}

/// Sayfanın altındaki zemin. Her sayfa kendi zeminini çizer: geçişte alttaki
/// sayfa görünmez. Düz zemin seçiliyse yalnız temanın rengi.
class MicaZemin extends StatelessWidget {
  const MicaZemin({super.key, required this.child, this.ust = 0});
  final Widget child;

  /// Sayfanın üstünde pencerenin zeminden pay alan kısmı (başlık çubuğu).
  final double ust;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return CustomPaint(
      painter: _Boya(
        t.brightness == Brightness.dark,
        t.colorScheme.surface,
        Tema.saydam > 0,
        ust,
      ),
      child: child,
    );
  }
}

class _Boya extends CustomPainter {
  _Boya(this.koyu, this.duz, this.mica, this.ust) : super(repaint: Mica.ornek);
  final bool koyu, mica;
  final Color duz;
  final double ust;

  @override
  void paint(Canvas canvas, Size size) {
    final alan = Offset.zero & size;
    if (!mica) {
      canvas.drawRect(alan, Paint()..color = duz);
      return;
    }
    final pencere = Rect.fromLTRB(0, -ust, size.width, size.height);
    final resim = Mica.ornek.resim(koyu);
    if (resim == null) {
      canvas.drawRect(
        alan,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: Mica.ornek.renkler(koyu),
          ).createShader(pencere),
      );
      return;
    }
    // Pencereyi kaplayacak kadar büyütülür, oranı bozulmaz.
    final tam = Size(resim.width.toDouble(), resim.height.toDouble());
    final f = applyBoxFit(BoxFit.cover, tam, pencere.size);
    canvas
      ..save()
      ..clipRect(alan)
      ..drawImageRect(
        resim,
        Alignment.center.inscribe(f.source, Offset.zero & tam),
        pencere,
        Paint()..filterQuality = FilterQuality.high,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_Boya o) =>
      o.koyu != koyu || o.mica != mica || o.duz != duz || o.ust != ust;
}

/// Sayfa geçişi platformun kendi geçişi; yalnız gelen sayfa kendi zeminiyle gelir.
class MicaGecisi extends PageTransitionsBuilder {
  const MicaGecisi(this.asil);
  final PageTransitionsBuilder asil;

  @override
  Duration get transitionDuration => asil.transitionDuration;
  @override
  Duration get reverseTransitionDuration => asil.reverseTransitionDuration;
  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      asil.delegatedTransition;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => asil.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    MicaZemin(ust: Tema.ustPay, child: child),
  );
}
