import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';
import 'ayar_parcalari.dart';

/// Sistemin yazı ölçeğini [carpan] ile çarpar.
class _Olcek extends TextScaler {
  const _Olcek(this.alt, this.carpan);

  final TextScaler alt;
  final double carpan;

  @override
  double scale(double fontSize) => alt.scale(fontSize) * carpan;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => alt.textScaleFactor * carpan;

  @override
  bool operator ==(Object other) =>
      other is _Olcek && other.alt == alt && other.carpan == carpan;

  @override
  int get hashCode => Object.hash(alt, carpan);
}

/// Sohbetin yazılarını (iletiler, kod, araçlar, yazma kutusu) kullanıcının
/// seçtiği boyutta gösterir; uygulamanın öteki ekranlarına dokunmaz.
class SohbetYazisi extends StatelessWidget {
  const SohbetYazisi({super.key, required this.oran, required this.child});

  final double oran;
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: oran == 1
          ? MediaQuery.textScalerOf(context)
          : _Olcek(MediaQuery.textScalerOf(context), oran),
    ),
    child: child,
  );
}

const enKucukYazi = .8, enBuyukYazi = 2.0;

/// Sohbet yazısının boyutu: − kaydırıcı +, yüzde ve (istenirse) örnek.
class YaziBoyutuAyari extends StatelessWidget {
  const YaziBoyutuAyari({
    super.key,
    required this.calisma,
    this.ornek = true,
    this.satir = false,
  });

  final Calisma calisma;
  final bool ornek;

  /// Ayarlar kartının bir satırı: ad, yüzde ve kaydırıcı.
  final bool satir;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: calisma,
    builder: (context, _) {
      final t = Theme.of(context);
      final oran = calisma.ayarlar.sohbetYazisi;
      void sec(double v) => calisma.sohbetYazisiDegistir(
        ((v * 10).round() / 10).clamp(enKucukYazi, enBuyukYazi),
      );
      if (satir) {
        return AyarKaydirici(
          ad: tx('Sohbet yazı boyutu'),
          yuzde: (oran * 100).round(),
          enAz: (enKucukYazi * 100).round(),
          enCok: (enBuyukYazi * 100).round(),
          adim: 10,
          degisti: (v) => sec(v / 100),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tx('Sohbet yazı boyutu'),
                  style: t.textTheme.bodyLarge,
                ),
              ),
              TextButton(
                onPressed: oran == 1 ? null : () => sec(1),
                child: Text('%${(oran * 100).round()}'),
              ),
            ],
          ),
          Row(
            children: [
              IconButton(
                tooltip: tx('Yazıyı küçült'),
                onPressed: oran <= enKucukYazi ? null : () => sec(oran - .1),
                icon: const Icon(Icons.text_decrease_rounded),
              ),
              Expanded(
                child: Slider(
                  value: oran,
                  min: enKucukYazi,
                  max: enBuyukYazi,
                  divisions: ((enBuyukYazi - enKucukYazi) * 10).round(),
                  label: '%${(oran * 100).round()}',
                  onChanged: sec,
                ),
              ),
              IconButton(
                tooltip: tx('Yazıyı büyüt'),
                onPressed: oran >= enBuyukYazi ? null : () => sec(oran + .1),
                icon: const Icon(Icons.text_increase_rounded),
              ),
            ],
          ),
          if (ornek)
            SohbetYazisi(
              oran: oran,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  tx('Sohbette yazılar bu boyutta görünür.'),
                  style: const TextStyle(fontSize: 15, height: 1.5),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Sohbetin menüsünden: arkadaki sohbet görünür kalır, boyut canlı değişir.
Future<void> yaziBoyutuAc(BuildContext context, Calisma c) =>
    showModalBottomSheet<void>(
      context: context,
      barrierColor: Colors.transparent,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 16),
          child: YaziBoyutuAyari(calisma: c, ornek: false),
        ),
      ),
    );
