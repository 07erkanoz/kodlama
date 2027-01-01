/// Ayar sayfalarının ortak parçaları: başlıklı kart grubu, satır, harfli simge.
library;

import 'package:flutter/material.dart';

import '../dil/dil.dart';
import 'ortak.dart';

const ayarGrisi = TextStyle(fontSize: 12.5, letterSpacing: 0);

/// Uygulamanın harfli simgesi; renk adından gelir, her açılışta aynıdır.
class HarfSimgesi extends StatelessWidget {
  const HarfSimgesi(this.ad, {super.key, this.renk, this.boyut = 38});

  /// Ajanın harfi ve rengi.
  factory HarfSimgesi.ajan(String ajan) => HarfSimgesi(
    ajanKisaAdi(ajan),
    renk: switch (ajan) {
      'claude' => const Color(0xFFC4683F),
      'codex' => const Color(0xFF0F8F72),
      'agy' => const Color(0xFF1A73E8),
      'gemini' => const Color(0xFF7B5FE0),
      _ => const Color(0xFF52525B),
    },
  );

  final String ad;
  final Color? renk;
  final double boyut;

  static const _renkler = [
    Color(0xFF0F766E),
    Color(0xFF3557C9),
    Color(0xFFB9501C),
    Color(0xFF7C3AED),
    Color(0xFFBE185D),
    Color(0xFF52525B),
    Color(0xFF15803D),
  ];

  @override
  Widget build(BuildContext context) => Container(
    width: boyut,
    height: boyut,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color:
          renk ??
          _renkler[ad.codeUnits.fold(0, (a, b) => a * 31 + b & 0xFFFFFF) %
              _renkler.length],
      borderRadius: BorderRadius.circular(boyut * .26),
    ),
    child: Text(
      ad.isEmpty ? '?' : ad.characters.first.toUpperCase(),
      textScaler: TextScaler.noScaling,
      style: TextStyle(
        color: Colors.white,
        fontSize: boyut * .45,
        letterSpacing: 0,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class AyarGrubu extends StatelessWidget {
  const AyarGrubu(this.baslik, this.satirlar);
  final String? baslik;
  final List<Widget> satirlar;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (baslik != null) AyarBasligi(baslik!),
        Material(
          color: r.surfaceContainerLow,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: r.outlineVariant),
          ),
          child: Column(
            children: [
              for (final (i, s) in satirlar.indexed) ...[
                if (i > 0) const Divider(height: 1, thickness: 1),
                s,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class AyarBasligi extends StatelessWidget {
  const AyarBasligi(this.yazi);
  final String yazi;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 7),
    child: Text(
      yazi,
      style: ayarGrisi.copyWith(
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class AyarSatiri extends StatelessWidget {
  const AyarSatiri({
    required this.baslik,
    this.aciklama,
    this.simge,
    this.sag,
    this.dokun,
  });
  final String baslik;
  final String? aciklama;
  final Widget? simge, sag;
  final VoidCallback? dokun;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return InkWell(
      onTap: dokun,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(
          children: [
            if (simge != null) ...[simge!, const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    baslik,
                    style: const TextStyle(
                      fontSize: 14.5,
                      letterSpacing: 0,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (aciklama?.isNotEmpty ?? false)
                    Text(
                      aciklama!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ayarGrisi.copyWith(color: r.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            if (sag != null) ...[const SizedBox(width: 8), sag!],
          ],
        ),
      ),
    );
  }
}

/// Geniş ekranda ortalanan, telefonda kenara dayanan sayfa gövdesi.
Widget ayarSayfasi(BuildContext context, List<Widget> cocuklar) =>
    LayoutBuilder(
      builder: (context, k) {
        final yan = (k.maxWidth - 720).clamp(28, double.infinity) / 2;
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            yan,
            0,
            yan,
            20 + MediaQuery.paddingOf(context).bottom,
          ),
          children: cocuklar,
        );
      },
    );

Widget ayarNotu(BuildContext context, String yazi, {Color? renk}) => Padding(
  padding: const EdgeInsets.fromLTRB(2, 12, 2, 0),
  child: Text(
    yazi,
    style: ayarGrisi.copyWith(
      color: renk ?? Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  ),
);

Widget ayarAnahtari(bool acik, ValueChanged<bool>? degisti) => SizedBox(
  width: 48,
  height: 38,
  child: FittedBox(
    child: Switch(value: acik, onChanged: degisti),
  ),
);

Widget get ayarOku => const Icon(Icons.chevron_right_rounded, size: 20);

/// Sayfanın ne işe yaradığını üç adımda anlatan kart. [acik] değilse yalnız
/// başlığı durur, dokununca açılır.
class TanitimKarti extends StatefulWidget {
  const TanitimKarti({
    super.key,
    required this.simge,
    required this.baslik,
    required this.metin,
    required this.adimlar,
    this.acik = true,
  });
  final IconData simge;
  final String baslik;
  final String metin;
  final List<(String, String)> adimlar;
  final bool acik;

  @override
  State<TanitimKarti> createState() => _TanitimKartiState();
}

class _TanitimKartiState extends State<TanitimKarti> {
  late bool _acik = widget.acik;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final gri = ayarGrisi.copyWith(color: r.onSurfaceVariant, height: 1.35);
    const kalin = TextStyle(
      fontSize: 13.5,
      letterSpacing: 0,
      fontWeight: FontWeight.w600,
    );
    Widget adim(int i, (String, String) a) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: r.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Text(
            '$i',
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontSize: 12,
              letterSpacing: 0,
              fontWeight: FontWeight.w700,
              color: r.onPrimaryContainer,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(a.$1, style: kalin),
              Text(a.$2, style: gri),
            ],
          ),
        ),
      ],
    );
    return Material(
      color: r.surfaceContainer,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() => _acik = !_acik),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(widget.simge, size: 20, color: r.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _acik ? widget.baslik : tx('Nasıl çalışır?'),
                      style: kalin.copyWith(fontSize: _acik ? 15 : 13.5),
                    ),
                  ),
                  Icon(
                    _acik
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: r.onSurfaceVariant,
                  ),
                ],
              ),
              if (_acik) ...[
                const SizedBox(height: 6),
                Text(widget.metin, style: gri),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, k) {
                    final l = [
                      for (final (i, a) in widget.adimlar.indexed)
                        adim(i + 1, a),
                    ];
                    return k.maxWidth < 620
                        ? Column(spacing: 10, children: l)
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 16,
                            children: [for (final x in l) Expanded(child: x)],
                          );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
