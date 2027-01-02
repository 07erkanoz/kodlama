import 'package:flutter/material.dart';

import '../dil/dil.dart';
import 'ajan_isareti.dart';
import 'tema.dart';

const kurulumYesili = Color(0xFF22C55E);

/// Düğme yazısı temadan türer ki kullanıcının seçtiği yazı tipi uygulansın.
TextStyle? dugmeYazisi(BuildContext context, double boyut) =>
    Theme.of(context).textTheme.labelLarge
        ?.copyWith(fontSize: boyut, fontWeight: FontWeight.w600);

Widget ajanSimgesi(ColorScheme r, String ad) => AjanIsareti(
  ajan: ad,
  boyut: 26,
  renk: switch (ad) {
    'codex' => r.onSurface,
    'opencode' => r.tertiary,
    'kendi' => r.primary,
    _ => Tema.ajanRengi(ad),
  },
);

/// Ajan ya da Tailscale satırı: solda simge, sağda seçim kutusu, durum ya da
/// düğme.
class SecimSatiri extends StatelessWidget {
  const SecimSatiri({
    super.key,
    required this.simge,
    required this.baslik,
    this.alt,
    this.altWidget,
    this.secili,
    this.son,
    this.dokun,
  });
  final Widget simge;
  final String baslik;
  final String? alt;
  final Widget? altWidget;

  /// null: seçilen bir satır değil.
  final bool? secili;
  final Widget? son;
  final VoidCallback? dokun;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final acik = secili == true;
    final sekil = BorderRadius.circular(12);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        checked: secili,
        child: Material(
          color: acik
              ? Color.alphaBlend(
                  r.primary.withValues(alpha: .08),
                  r.surfaceContainer,
                )
              : r.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: sekil,
            side: BorderSide(
              color: acik ? r.primary : r.outlineVariant,
              width: 1.5,
            ),
          ),
          child: InkWell(
            borderRadius: sekil,
            onTap: dokun,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  SizedBox(width: 26, height: 26, child: simge),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          baslik,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        altWidget ??
                            Text(
                              alt ?? '',
                              style: TextStyle(
                                fontSize: 14,
                                color: r.onSurfaceVariant,
                              ),
                            ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (secili != null) _Kutu(acik: acik) else ?son,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Kutu extends StatelessWidget {
  const _Kutu({required this.acik});
  final bool acik;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: acik ? r.primary : null,
        border: Border.all(color: acik ? r.primary : r.outline, width: 2),
        borderRadius: BorderRadius.circular(7),
      ),
      child: acik ? Icon(Icons.check, size: 17, color: r.onPrimary) : null,
    );
  }
}

class KurulumCipi extends StatelessWidget {
  const KurulumCipi({
    super.key,
    required this.metin,
    required this.secili,
    required this.dokun,
  });
  final String metin;
  final bool secili;
  final VoidCallback dokun;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final renk = secili ? r.onPrimaryContainer : r.onSurface;
    return Semantics(
      selected: secili,
      button: true,
      child: Material(
        color: secili ? r.primaryContainer : r.surfaceContainer,
        shape: StadiumBorder(
          side: BorderSide(
            color: secili ? r.primary : r.outlineVariant,
            width: 1.5,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: dokun,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (secili) ...[
                  Icon(Icons.check, size: 16, color: renk),
                  const SizedBox(width: 6),
                ],
                Text(metin, style: TextStyle(fontSize: 15.5, color: renk)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TamamYazisi extends StatelessWidget {
  const TamamYazisi(this.metin, {super.key});
  final String metin;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.check, size: 17, color: kurulumYesili),
      const SizedBox(width: 5),
      Text(
        metin,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: kurulumYesili,
        ),
      ),
    ],
  );
}

class SuruyorYazisi extends StatelessWidget {
  const SuruyorYazisi(this.metin, {super.key});
  final String metin;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(
          width: 15,
          height: 15,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
        const SizedBox(width: 9),
        Text(metin, style: TextStyle(fontSize: 15, color: r.primary)),
      ],
    );
  }
}

class KurulumDugmesi extends StatelessWidget {
  const KurulumDugmesi({
    super.key,
    required this.metin,
    required this.bas,
    this.vurgulu = false,
  });
  final String metin;
  final VoidCallback? bas;
  final bool vurgulu;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: vurgulu
            ? r.primaryContainer
            : r.surfaceContainerHighest,
        foregroundColor: vurgulu ? r.onPrimaryContainer : r.onSurface,
        textStyle: dugmeYazisi(context, 15),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      ),
      onPressed: bas,
      child: Text(metin),
    );
  }
}

/// "Ajanlar", "Ne geliştireceksin?  isteğe bağlı".
Widget kurulumAltBasligi(ColorScheme r, String metin, {bool istege = false}) =>
    Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Text.rich(
        TextSpan(
          text: metin,
          children: [
            if (istege)
              TextSpan(
                text: '  ${tx('isteğe bağlı')}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                  color: r.onSurfaceVariant.withValues(alpha: .8),
                ),
              ),
          ],
        ),
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: r.onSurfaceVariant,
        ),
      ),
    );

Widget kurulumBasligi(ColorScheme r, String baslik, String alt) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Text(
      baslik,
      style: const TextStyle(
        fontSize: 29,
        fontWeight: FontWeight.w700,
        letterSpacing: -.5,
        height: 1.2,
      ),
    ),
    const SizedBox(height: 6),
    Text(alt, style: TextStyle(fontSize: 17, color: r.onSurfaceVariant)),
  ],
);

/// Geniş ekranda yan yana iki sütun, darda alt alta.
Widget kurulumKolonlari(bool iki, List<Widget> sol, List<Widget> sag) {
  Widget kolon(List<Widget> x) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: x);
  return iki
      ? Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: kolon(sol)),
            const SizedBox(width: 40),
            Expanded(child: kolon(sag)),
          ],
        )
      : kolon([...sol, ...sag]);
}

ButtonStyle buyukDugme(BuildContext context) => FilledButton.styleFrom(
  padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 20),
  textStyle: dugmeYazisi(context, 18),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
);

/// Köprü çalışıyor (ajanların "Çalışıyor"u İngilizcede "Working"dir).
String get calisiyorYazisi => Dil.ingilizce ? 'Running' : 'Çalışıyor';

class TailscaleSimgesi extends StatelessWidget {
  const TailscaleSimgesi({super.key, required this.renk});
  final Color renk;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(26), painter: _Noktalar(renk));
}

class _Noktalar extends CustomPainter {
  _Noktalar(this.renk);
  final Color renk;

  @override
  void paint(Canvas canvas, Size size) {
    final b = size.width / 24;
    final boya = Paint()..color = renk;
    for (final (x, y) in const [
      (5, 5),
      (12, 5),
      (19, 5),
      (5, 12),
      (12, 12),
      (19, 12),
      (12, 19),
    ]) {
      canvas.drawCircle(Offset(x * b, y * b), 2.3 * b, boya);
    }
  }

  @override
  bool shouldRepaint(_Noktalar eski) => eski.renk != renk;
}
