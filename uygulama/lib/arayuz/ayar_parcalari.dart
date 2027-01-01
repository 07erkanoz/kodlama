/// Ayar sayfalarının ortak parçaları: başlıklı kart grubu, satır, harfli simge.
library;

import 'package:flutter/material.dart';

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
