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

/// Ayar kartlarının rengi: arkadaki zemini biraz geçirir.
Color ayarDolgusu(ColorScheme r) => r.brightness == Brightness.dark
    ? Colors.white.withValues(alpha: .055)
    : Colors.white.withValues(alpha: .7);

/// Yuvarlak köşeli ayar kartı.
class AyarKarti extends StatelessWidget {
  const AyarKarti({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Material(
      color: ayarDolgusu(r),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: r.outlineVariant),
      ),
      child: child,
    );
  }
}

class AyarGrubu extends StatelessWidget {
  const AyarGrubu(this.baslik, this.satirlar, {super.key, this.bilgi});
  final String? baslik, bilgi;
  final List<Widget> satirlar;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (baslik != null) AyarBasligi(baslik!, bilgi: bilgi),
      AyarKarti(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, s) in satirlar.indexed) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 14,
                  endIndent: 14,
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: .07),
                ),
              s,
            ],
          ],
        ),
      ),
    ],
  );
}

class AyarBasligi extends StatelessWidget {
  const AyarBasligi(this.yazi, {super.key, this.sag, this.bilgi});
  final String yazi;
  final Widget? sag;

  /// Uzun açıklama: yanındaki "i" simgesine dokununca okunur.
  final String? bilgi;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      6,
      bilgi == null && sag == null ? 18 : 10,
      6,
      bilgi == null && sag == null ? 7 : 0,
    ),
    child: Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  yazi,
                  style: ayarGrisi.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (bilgi case final b?)
                IconButton(
                  tooltip: tx('Bilgi'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  icon: const Icon(Icons.info_outline_rounded),
                  onPressed: () => ayarAyrintisi(
                    context,
                    (c) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ayarBasi(c, yazi),
                        Text(
                          b,
                          style: const TextStyle(
                            fontSize: 14.5,
                            height: 1.45,
                            letterSpacing: 0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        ?sag,
      ],
    ),
  );
}

class AyarSatiri extends StatelessWidget {
  const AyarSatiri({
    super.key,
    required this.baslik,
    this.aciklama,
    this.simge,
    this.sag,
    this.dokun,
    this.aciklamaRengi,
  });
  final String baslik;
  final String? aciklama;
  final Widget? simge, sag;
  final VoidCallback? dokun;
  final Color? aciklamaRengi;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return InkWell(
      onTap: dokun,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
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
                      style: ayarGrisi.copyWith(
                        color: aciklamaRengi ?? r.onSurfaceVariant,
                      ),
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

/// Satırın sağındaki değer ve ok: dokununca seçim açılır.
class AyarDegeri extends StatelessWidget {
  const AyarDegeri(this.yazi, {super.key});
  final String yazi;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 170),
          child: Text(
            yazi,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              letterSpacing: 0,
              color: r.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 2),
        Icon(Icons.chevron_right_rounded, size: 20, color: r.onSurfaceVariant),
      ],
    );
  }
}

/// Satırın sağındaki küçük düğme.
class AyarDugmesi extends StatelessWidget {
  const AyarDugmesi(this.yazi, this.bas, {super.key});
  final String yazi;
  final VoidCallback? bas;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: r.primary.withValues(alpha: .14),
        foregroundColor: r.primary,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: bas,
      child: Text(
        yazi,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 13,
          letterSpacing: 0,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Adı, yüzdesi ve altında kaydırıcısı olan satır.
class AyarKaydirici extends StatelessWidget {
  const AyarKaydirici({
    super.key,
    required this.ad,
    required this.yuzde,
    required this.enAz,
    required this.enCok,
    required this.adim,
    required this.degisti,
    this.bitti,
  });
  final String ad;
  final int yuzde, enAz, enCok, adim;
  final ValueChanged<int>? degisti, bitti;

  int _tam(double v) => (v / adim).round() * adim;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  ad,
                  style: const TextStyle(
                    fontSize: 14.5,
                    letterSpacing: 0,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Text(
                tx('%{n}', {'n': yuzde}),
                style: TextStyle(
                  fontSize: 14,
                  letterSpacing: 0,
                  color: r.onSurfaceVariant,
                ),
              ),
            ],
          ),
          SliderTheme(
            data: const SliderThemeData(
              trackHeight: 5,
              overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
              tickMarkShape: RoundSliderTickMarkShape(tickMarkRadius: 0),
            ),
            child: SizedBox(
              height: 36,
              child: Slider(
                value: yuzde.toDouble(),
                min: enAz.toDouble(),
                max: enCok.toDouble(),
                divisions: (enCok - enAz) ~/ adim,
                label: tx('%{n}', {'n': yuzde}),
                onChanged: degisti == null
                    ? null
                    : (v) {
                        if (_tam(v) != yuzde) degisti!(_tam(v));
                      },
                onChangeEnd: bitti == null ? null : (v) => bitti!(_tam(v)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bir satırın ayrıntısı: dar ekranda alttan, geniş ekranda ortada açılır.
Future<void> ayarAyrintisi(
  BuildContext context,
  Widget Function(BuildContext) icerik,
) {
  Widget sar(BuildContext b, double ust) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        18,
        ust,
        18,
        18 + MediaQuery.viewInsetsOf(b).bottom,
      ),
      child: icerik(b),
    ),
  );
  if (MediaQuery.sizeOf(context).width >= 600) {
    return showDialog<void>(
      context: context,
      builder: (b) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: sar(b, 18),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (b) => sar(b, 0),
  );
}

/// Seçenek listesi; seçilen değer, vazgeçilince null.
Future<T?> ayarSecimi<T extends Object>(
  BuildContext context, {
  required String baslik,
  String? aciklama,
  required List<(T, String, String?)> secenekler,
  required T secili,
}) async {
  T? sonuc;
  await ayarAyrintisi(context, (b) {
    final r = Theme.of(b).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ayarBasi(b, baslik),
        if (aciklama != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              aciklama,
              style: ayarGrisi.copyWith(color: r.onSurfaceVariant),
            ),
          ),
        AyarGrubu(null, [
          for (final (deger, ad, alt) in secenekler)
            AyarSatiri(
              baslik: ad,
              aciklama: alt,
              sag: deger == secili
                  ? Icon(Icons.check_rounded, size: 20, color: r.primary)
                  : const SizedBox(width: 20),
              dokun: () {
                sonuc = deger;
                Navigator.pop(b);
              },
            ),
        ]),
      ],
    );
  });
  return sonuc;
}

/// Ayrıntı penceresinin başlığı.
Widget ayarBasi(BuildContext context, String yazi) => Padding(
  padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
  child: Text(
    yazi,
    style: const TextStyle(
      fontSize: 18,
      letterSpacing: 0,
      fontWeight: FontWeight.w700,
    ),
  ),
);

/// Bağlı (yeşil), bekleyen (sarı) ya da kapalı (gri) noktası.
class AyarNoktasi extends StatelessWidget {
  const AyarNoktasi({super.key, required this.acik, this.bekliyor = false});
  final bool acik, bekliyor;

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: bekliyor
          ? const Color(0xFFF59E0B)
          : acik
          ? const Color(0xFF22C55E)
          : Theme.of(context).colorScheme.outline,
    ),
  );
}
