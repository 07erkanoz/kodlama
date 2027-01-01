import 'dart:ui' show DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/material.dart';

import 'tema.dart';

/// Ekran sınıfı: Material 3 pencere boyu sınıflarına göre.
///   dar    < 600  : telefon (dikey), kapalı katlanır telefon
///   orta   < 840  : açık katlanır telefon, küçük tablet, yatay telefon
///   genis  ≥ 840  : tablet, büyük katlanır telefon yatay
enum EkranSinifi { dar, orta, genis }

EkranSinifi ekranSinifi(double genislik) => genislik < 600
    ? EkranSinifi.dar
    : genislik < 840
    ? EkranSinifi.orta
    : EkranSinifi.genis;

/// Katlanır telefonun ekranı gerçekten ikiye ayıran dikey menteşesi:
/// ekranı kaplayan bir menteşe (iki ayrı ekranlı cihaz) ya da kitap gibi
/// yarı açık tutulan katlama çizgisi. Düz açık katlanır telefonun (Galaxy Z
/// Fold gibi) katlama çizgisi görünmez bir çizgidir, ekranı bölmez: o zaman
/// null döner ve uygulama ekranı tek parça (paneller kapanabilir) kullanır.
/// Yatay ayraçlar (masaüstü duruşu) yok sayılır.
Rect? dikeyMentese(BuildContext context) {
  final mq = MediaQuery.of(context);
  for (final f in mq.displayFeatures) {
    final dikey = f.bounds.height >= mq.size.height * .9;
    final ortada = f.bounds.left > 0 && f.bounds.right < mq.size.width;
    if (!dikey || !ortada) continue;
    final kaplayan = f.type == DisplayFeatureType.hinge && f.bounds.width > 0;
    final yariAcik =
        (f.type == DisplayFeatureType.fold ||
            f.type == DisplayFeatureType.hinge) &&
        f.state == DisplayFeatureState.postureHalfOpened;
    if (kaplayan || yariAcik) return f.bounds;
  }
  return null;
}

/// İki paneli yan yana dizer. Katlanır telefonda bölme menteşenin
/// üstüne denk gelir ve menteşenin kapladığı alan boş bırakılır; düz
/// ekranda [solGenislik] kullanılır.
class IkiPanel extends StatelessWidget {
  const IkiPanel({
    super.key,
    required this.sol,
    required this.sag,
    this.solGenislik = 320,
    this.solAcik = true,
  });

  /// Kapalıysa yalnız sağ panel görünür (menteşesiz ekranda).
  final bool solAcik;

  final Widget sol;
  final Widget sag;
  final double solGenislik;

  @override
  Widget build(BuildContext context) {
    final mentese = dikeyMentese(context);
    if (mentese != null && solAcik) {
      return Row(
        children: [
          SizedBox(width: mentese.left, child: sol),
          SizedBox(width: mentese.width),
          Expanded(child: sag),
        ],
      );
    }
    return Row(
      children: [
        Kayan(genislik: solAcik ? solGenislik : 0, child: sol),
        Expanded(child: sag),
      ],
    );
  }
}

/// Açılıp kapanan yan panel: genişliği yumuşakça değişir, içerik açık
/// genişliğinde kalır (kayarak gizlenir), kapalıyken çizilmez.
class Kayan extends StatefulWidget {
  const Kayan({
    super.key,
    required this.genislik,
    required this.child,
    this.sagda = false,
  });
  final double genislik;
  final Widget child;

  /// Sağdaki panel sağa, soldaki sola doğru kayar.
  final bool sagda;

  @override
  State<Kayan> createState() => _KayanState();
}

class _KayanState extends State<Kayan> {
  late double _acik = widget.genislik > 0 ? widget.genislik : 280;

  @override
  Widget build(BuildContext context) {
    if (widget.genislik > 0) _acik = widget.genislik;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: widget.genislik),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, g, cocuk) => g < 1
          ? const SizedBox.shrink()
          : ClipRect(
              child: SizedBox(
                width: g,
                child: OverflowBox(
                  alignment: widget.sagda
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  minWidth: _acik,
                  maxWidth: _acik,
                  child: cocuk,
                ),
              ),
            ),
      child: widget.child,
    );
  }
}

/// Sohbetin yüzeyi: sol üst köşesi yuvarlak, menü ve başlık çubuğu köşenin
/// dışında kalan yerde sürer. Zeminin rengini içindeki sayfa çizer.
class IcerikYuzeyi extends StatelessWidget {
  const IcerikYuzeyi({super.key, required this.child, this.kose = true});
  final Widget child;
  final bool kose;

  static const yaricap = Radius.circular(14);

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: kose ? _KoseDisi(Zemin.of(context).kenar) : null,
      foregroundPainter: kose
          ? _KoseCizgisi(Theme.of(context).colorScheme.outlineVariant)
          : null,
      child: ClipRRect(
        borderRadius: kose
            ? const BorderRadius.only(topLeft: yaricap)
            : BorderRadius.zero,
        child: child,
      ),
    );
  }
}

class _KoseDisi extends CustomPainter {
  _KoseDisi(this.renk);
  final Color renk;

  @override
  void paint(Canvas canvas, Size size) {
    final y = IcerikYuzeyi.yaricap.x;
    canvas.drawPath(
      Path()
        ..lineTo(y, 0)
        ..arcToPoint(
          Offset(0, y),
          radius: IcerikYuzeyi.yaricap,
          clockwise: false,
        )
        ..close(),
      Paint()..color = renk,
    );
  }

  @override
  bool shouldRepaint(_KoseDisi o) => o.renk != renk;
}

class _KoseCizgisi extends CustomPainter {
  _KoseCizgisi(this.renk);
  final Color renk;

  @override
  void paint(Canvas canvas, Size size) {
    final y = IcerikYuzeyi.yaricap.x;
    canvas.drawPath(
      Path()
        ..moveTo(.5, size.height)
        ..lineTo(.5, y)
        ..arcToPoint(Offset(y, .5), radius: IcerikYuzeyi.yaricap)
        ..lineTo(size.width, .5),
      Paint()
        ..color = renk
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_KoseCizgisi o) => o.renk != renk;
}
