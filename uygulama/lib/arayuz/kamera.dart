import 'dart:ui' show DisplayFeatureType;

import 'package:flutter/material.dart';

import 'tam_ekran.dart';

/// Tam ekranda üst boşluk (saat çubuğunun yeri) kaldırılır: içerik en üstten
/// başlar. Ön kameranın deliği (ekran kesiği) için bütün ekran aşağı
/// itilmez; yalnız kesikle çakışan üst çubuklar [KameradanKac] ile yana
/// kaçar. Tam ekran kapalıyken bir şey yapmaz.
class TamEkranUstu extends StatelessWidget {
  const TamEkranUstu({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: tamEkran,
    builder: (context, acik, _) => acik
        ? MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: child,
          )
        : child,
  );
}

/// Çocuğun ekrandaki yeri bir kamera kesiğiyle (ön kamera deliği)
/// çakışıyorsa, çakışan köşe tarafından o kadar içeri boşluk bırakır: kamera
/// sağ üstteyse sağdan, sol üstteyse soldan. Ortadaki kesiklere dokunmaz
/// (başlık solda, düğmeler sağda kalır). Kesik üst boşluğun içinde kalınca
/// (tam ekran değilken) çakışma olmaz, boşluk sıfırdır.
class KameradanKac extends StatefulWidget {
  const KameradanKac({super.key, required this.child});
  final Widget child;

  @override
  State<KameradanKac> createState() => _KameradanKacState();
}

class _KameradanKacState extends State<KameradanKac> {
  EdgeInsets _bosluk = EdgeInsets.zero;

  void _olc() {
    if (!mounted) return;
    final kutu = context.findRenderObject() as RenderBox?;
    if (kutu == null || !kutu.hasSize || !kutu.attached) return;
    final yer = kutu.localToGlobal(Offset.zero) & kutu.size;
    var sol = 0.0, sag = 0.0;
    for (final f in MediaQuery.of(context).displayFeatures) {
      if (f.type != DisplayFeatureType.cutout) continue;
      final k = f.bounds;
      if (!k.overlaps(yer)) continue;
      final ceyrek = yer.width / 4;
      if (k.left >= yer.right - ceyrek) {
        sag = (yer.right - k.left).clamp(0, yer.width / 2);
      } else if (k.right <= yer.left + ceyrek) {
        sol = (k.right - yer.left).clamp(0, yer.width / 2);
      }
    }
    final yeni = EdgeInsets.only(left: sol, right: sag);
    if (yeni != _bosluk) setState(() => _bosluk = yeni);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _olc());
    if (_bosluk == EdgeInsets.zero) return widget.child;
    // Kaçılan köşe de çubuğun zemini ve alt çizgisiyle dolsun (boş kalan
    // yalnız kameranın altıdır, çubuk kesik görünmesin).
    final cubuk = Theme.of(context).appBarTheme;
    return Material(
      color: cubuk.backgroundColor,
      shape: cubuk.shape,
      child: Padding(padding: _bosluk, child: widget.child),
    );
  }
}

/// Üst çubuktaki başlık için: kamera deliği ortadaysa (dış ekran gibi) başlık
/// deliğin solunda biter, uzun yazı orada kısalır (…); delik başlığın
/// solundaysa bir şey yapmaz. Delik tam ekran değilken üst boşlukta kalır.
class KameradanKacanBaslik extends StatefulWidget {
  const KameradanKacanBaslik({super.key, required this.child});
  final Widget child;

  @override
  State<KameradanKacanBaslik> createState() => _KameradanKacanBaslikState();
}

class _KameradanKacanBaslikState extends State<KameradanKacanBaslik> {
  double? _sinir;

  void _olc() {
    if (!mounted) return;
    final kutu = context.findRenderObject() as RenderBox?;
    if (kutu == null || !kutu.hasSize || !kutu.attached) return;
    final sol = kutu.localToGlobal(Offset.zero);
    final ustAlt = (sol.dy, sol.dy + kutu.size.height);
    double? sinir;
    for (final f in MediaQuery.of(context).displayFeatures) {
      if (f.type != DisplayFeatureType.cutout) continue;
      final k = f.bounds;
      final dikeyCakisir = k.top < ustAlt.$2 && k.bottom > ustAlt.$1;
      if (!dikeyCakisir || k.left <= sol.dx) continue;
      final g = k.left - sol.dx - 8;
      if (sinir == null || g < sinir) sinir = g;
    }
    if (sinir != _sinir) setState(() => _sinir = sinir);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _olc());
    final s = _sinir;
    if (s == null) return widget.child;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: s < 40 ? 40 : s),
        child: widget.child,
      ),
    );
  }
}
