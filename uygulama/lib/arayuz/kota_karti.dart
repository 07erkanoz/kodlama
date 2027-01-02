import 'dart:async';

import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../ekran/giris_penceresi.dart';
import '../model/calisma.dart';
import '../model/inceleyen.dart';
import '../model/kota.dart';
import '../model/kota_surdurme.dart';
import '../model/sohbet.dart';
import 'inceleme_kartlari.dart' show ajanaYonelme;
import 'ortak.dart';

/// Bu sohbetin makinesindeki hesapların sınırları (sunucudaki hesap başka
/// olabilir: bilinmiyor sayılır).
Kotalar _kotalar(Calisma c, Sohbet s) =>
    s.sunucu == null ? c.guncelKotalar : const {};

List<Surduren> _surdurenler(Calisma c, Sohbet s, KotaDurusu? durus) =>
    surdurenler(
      c.ajanlarBurada(s.sunucu),
      simdiki: s.ajan,
      durus: durus,
      kotalar: _kotalar(c, s),
      gemini: s.sunucu == null && c.yetenek('gemini_ajan'),
    );

/// Köprünün reddettiği ya da ulaşmayan istek sessiz kalmaz.
Future<void> _yap(BuildContext context, Future<void> Function() is_) async {
  final m = ScaffoldMessenger.of(context);
  try {
    await is_();
  } catch (e) {
    m
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(tx('Sürdürülemedi: {e}', {'e': e}))),
      );
  }
}

double _yaziEni(BuildContext context, String yazi, TextStyle bicim) {
  final p = TextPainter(
    text: TextSpan(text: yazi, style: bicim),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final en = p.width;
  p.dispose();
  return en;
}

/// Listeden seçtirir ve işi ona verir. [durus]: kotası dolan ajan listede
/// görünsün.
Future<void> baskasiylaSurdur(
  BuildContext context,
  Calisma c,
  Sohbet s, {
  KotaDurusu? durus,
}) async {
  final ajan = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    builder: (_) => _Secici(calisma: c, sohbet: s, durus: durus),
  );
  if (ajan == null || !context.mounted) return;
  await _yap(context, () => s.kotaSurdur(ajan));
}

/// Dakikada bir ve [anlar] gelince yeniden çizer: kalan süre ilerler, kota
/// açılınca düğmeler değişir.
mixin _Saatli<T extends StatefulWidget> on State<T> {
  Timer? _saat;

  void saatiKur(Iterable<DateTime?> anlar) {
    _saat?.cancel();
    final an = simdikiAn;
    var bekle = const Duration(seconds: 30);
    for (final a in anlar) {
      if (a == null || !a.isAfter(an)) continue;
      final d = a.difference(an) + const Duration(milliseconds: 200);
      if (d < bekle) bekle = d;
    }
    _saat = Timer(bekle, () {
      if (!mounted) return;
      setState(() {});
      saatIsledi();
    });
  }

  void saatIsledi() {}

  @override
  void dispose() {
    _saat?.cancel();
    super.dispose();
  }
}

/// Ajanın kotası dolup iş yarıda kaldı: başka ajanla sürdür ya da kota
/// açılınca kendiliğinden sürsün.
class KotaKarti extends StatefulWidget {
  const KotaKarti({
    super.key,
    required this.calisma,
    required this.sohbet,
    required this.durus,
  });
  final Calisma calisma;
  final Sohbet sohbet;
  final KotaDurusu durus;

  @override
  State<KotaKarti> createState() => _KotaKartiState();
}

class _KotaKartiState extends State<KotaKarti> with _Saatli {
  Calisma get c => widget.calisma;
  Sohbet get s => widget.sohbet;
  KotaDurusu get d => widget.durus;

  @override
  void initState() {
    super.initState();
    if (s.sunucu case final sunucu?) {
      unawaited(c.sunucuAjanlariGetir(sunucu));
    }
  }

  void _liste() => unawaited(baskasiylaSurdur(context, c, s, durus: d));

  void _surdur(String? ajan) =>
      unawaited(_yap(context, () => s.kotaSurdur(ajan)));

  void _bekle(bool acik) => unawaited(_yap(context, () => s.kotayiBekle(acik)));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([c, s]),
    builder: (context, _) {
      final bekle = s.kotaBekleme;
      saatiKur([d.acilis, bekle, s.kotaOncesi?.acilis]);
      final r = Theme.of(context).colorScheme;
      final oneri = surdurenSec(
        _surdurenler(c, s, null),
        simdiki: s.ajan,
        asil: s.kotaOncesi,
      );
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: r.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: r.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: bekle != null
              ? _bekleyen(context, bekle, oneri)
              : _dolu(context, oneri),
        ),
      );
    },
  );

  Widget _baslik(BuildContext context, String baslik, String alt) {
    final t = Theme.of(context);
    return Row(
      children: [
        AjanRozeti(ajan: d.ajan, boyut: 34),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                baslik,
                style: t.textTheme.bodyLarge?.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              LayoutBuilder(
                builder: (context, k) {
                  final bicim = t.textTheme.bodySmall!.copyWith(
                    fontSize: 13,
                    color: t.colorScheme.onSurfaceVariant,
                  );
                  // Tek satıra sığmazsa ortadaki noktadan bölünür.
                  return Text(
                    _yaziEni(context, alt, bicim) <= k.maxWidth
                        ? alt
                        : alt.replaceAll(' · ', '\n'),
                    style: bicim,
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _dolu(BuildContext context, String? oneri) {
    final acik = d.acildi;
    final ana = acik
        ? _AnaDugme(
            metin: tx('Devam et'),
            mesgul: s.kotaIsleniyor,
            bas: () => _surdur(null),
            ok: _liste,
          )
        : _AnaDugme(
            metin: oneri == null
                ? tx('Başka ajanla sürdür')
                : tx('{ajanla} sürdür', {'ajanla': ajanla(oneri)}),
            mesgul: s.kotaIsleniyor,
            bas: oneri == null ? _liste : () => _surdur(oneri),
            ok: oneri == null ? null : _liste,
          );
    final beklet = acik || d.acilis == null
        ? null
        : _CizgiliDugme(
            metin: basBuyuk(
              tx('{saatte} kendiliğinden sürsün', {
                'saatte': kotaVakti(d.acilis!),
              }),
            ),
            bas: s.kotaIsleniyor ? null : () => _bekle(true),
          );
    return [
      _baslik(
        context,
        acik
            ? tx('{ajanin} kotası açıldı', {'ajanin': ajanin(d.ajan)})
            : tx('{ajanin} kotası doldu', {'ajanin': ajanin(d.ajan)}),
        acik ? tx('İş yarıda kaldı, sürdürebilirsin') : kotaAciklamasi(d),
      ),
      const SizedBox(height: 14),
      LayoutBuilder(
        builder: (context, k) => beklet == null
            ? ana
            : k.maxWidth >= 520
            ? Row(
                children: [
                  Expanded(child: ana),
                  const SizedBox(width: 10),
                  Expanded(child: beklet),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [ana, const SizedBox(height: 8), beklet],
              ),
      ),
    ];
  }

  List<Widget> _bekleyen(BuildContext context, DateTime vakit, String? oneri) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final geldi = !vakit.isAfter(simdikiAn);
    final p = {'ajan': ajanKisaAdi(d.ajan), 'saatte': kotaVakti(vakit)};
    Widget dugme(String metin, Color renk, VoidCallback bas) => TextButton(
      onPressed: s.kotaIsleniyor ? null : bas,
      style: TextButton.styleFrom(
        foregroundColor: renk,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        minimumSize: const Size(44, 44),
        textStyle: t.textTheme.labelLarge?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      child: Text(metin),
    );
    return [
      _baslik(
        context,
        geldi
            ? tx('{ajan} birazdan sürdürecek', {'ajan': p['ajan']})
            : tx('{ajan} {saatte} sürdürecek', p),
        geldi
            ? tx('Kota açıldı, başlamak üzere')
            : tx('{sure} kaldı · başlayınca bildirim gelir', {
                'sure': kotaKalani(vakit),
              }),
      ),
      const SizedBox(height: 12),
      Text(
        c.kopruBuTelefonda && c.linuxta
            ? tx('Atölye arka planda, telefon açık kalsın.')
            : c.kopruBuTelefonda
            ? tx("Atölye'yi kapatabilirsin, telefon açık kalsın.")
            : tx("Atölye'yi kapatabilirsin, bilgisayar açık kalsın."),
        style: t.textTheme.bodySmall?.copyWith(
          fontSize: 13,
          color: r.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 4),
      // Sığmazsa (küçük ekran, büyük yazı) alt alta.
      OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        overflowAlignment: OverflowBarAlignment.start,
        children: [
          dugme(
            oneri == null
                ? tx('Başka ajanla sürdür')
                : tx('Şimdi {ajanla} sürdür', {'ajanla': ajanla(oneri)}),
            r.primary,
            oneri == null ? _liste : () => _surdur(oneri),
          ),
          dugme(tx('Vazgeç'), r.onSurfaceVariant, () => _bekle(false)),
        ],
      ),
    ];
  }
}

/// Dolu düğme; [ok] verilirse sağında listeyi açan ok.
class _AnaDugme extends StatelessWidget {
  const _AnaDugme({
    required this.metin,
    required this.mesgul,
    required this.bas,
    this.ok,
  });
  final String metin;
  final bool mesgul;
  final VoidCallback bas;
  final VoidCallback? ok;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Material(
      color: r.primary,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: mesgul ? null : bas,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                    child: mesgul
                        ? SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: r.onPrimary,
                            ),
                          )
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              metin,
                              style: t.textTheme.labelLarge?.copyWith(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: r.onPrimary,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
            if (ok != null) ...[
              Container(
                width: 1,
                height: 22,
                color: r.onPrimary.withValues(alpha: .25),
              ),
              Tooltip(
                message: tx('Başka ajan seç'),
                child: InkWell(
                  onTap: mesgul ? null : ok,
                  child: SizedBox(
                    width: 43,
                    height: 44,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: r.onPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CizgiliDugme extends StatelessWidget {
  const _CizgiliDugme({required this.metin, required this.bas});
  final String metin;
  final VoidCallback? bas;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: r.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: bas,
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.schedule_rounded, size: 18, color: r.onSurface),
                    const SizedBox(width: 9),
                    Text(
                      metin,
                      style: t.textTheme.labelLarge?.copyWith(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: r.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sohbette ince çizgi: "Buradan sonrası Codex" ya da geçmişte kalmış bir
/// kota duruşu.
class SohbetCizgisi extends StatelessWidget {
  const SohbetCizgisi({super.key, required this.ajan, required this.metin});
  final String ajan, metin;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    Widget cizgi() =>
        Expanded(child: Divider(height: 1, color: r.outlineVariant));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder: (context, k) => Row(
          children: [
            cizgi(),
            const SizedBox(width: 10),
            AjanRozeti(ajan: ajan, boyut: 18),
            const SizedBox(width: 7),
            // Uzun yazıda da iki yanda çizgi kalır.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: (k.maxWidth - 85).clamp(0, double.infinity),
              ),
              child: Text(
                metin,
                style: t.textTheme.labelMedium?.copyWith(
                  color: r.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 10),
            cizgi(),
          ],
        ),
      ),
    );
  }
}

/// İşi başkası sürdürürken asıl ajanın kotası açıldı: "Claude'a dön".
class DonusSeridi extends StatefulWidget {
  const DonusSeridi({
    super.key,
    required this.calisma,
    required this.sohbet,
    required this.acildi,
  });
  final Calisma calisma;
  final Sohbet sohbet;

  /// Ekran açıkken kota açıldı: "incelet" düğmesi de o ajanı önerebilir.
  final VoidCallback acildi;

  @override
  State<DonusSeridi> createState() => _DonusSeridiState();
}

class _DonusSeridiState extends State<DonusSeridi> with _Saatli {
  Calisma get c => widget.calisma;
  Sohbet get s => widget.sohbet;

  late bool _acikti;

  @override
  void initState() {
    super.initState();
    _acikti = s.kotaOncesi?.acildi ?? false;
  }

  @override
  void saatIsledi() {
    final acik = s.kotaOncesi?.acildi ?? false;
    if (acik && !_acikti) widget.acildi();
    _acikti = acik;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([c, s]),
    builder: (context, _) {
      final asil = s.kotaOncesi;
      saatiKur([asil?.acilis]);
      if (asil == null ||
          !asil.acildi ||
          asil.ajan == s.ajan ||
          s.calisiyor ||
          s.kotaKartinda != null ||
          !c.yetenek('kota_surdur') ||
          kotaDurumu(_kotalar(c, s), asil.ajan)?.bos == 0) {
        return const SizedBox.shrink();
      }
      final t = Theme.of(context);
      final r = t.colorScheme;
      return Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
        decoration: BoxDecoration(
          color: r.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: r.outlineVariant),
        ),
        child: LayoutBuilder(
          builder: (context, k) {
            final yaziBicimi = t.textTheme.bodySmall!.copyWith(
              fontSize: 13,
              color: r.onSurface,
            );
            final dugmeBicimi = t.textTheme.labelLarge!.copyWith(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            );
            final yazi = tx('{ajanin} kotası açıldı', {
              'ajanin': ajanin(asil.ajan),
            });
            final don = tx('{ajana} dön', {'ajana': ajanaYonelme(asil.ajan)});
            // Rozet, boşluklar, düğmenin payı ve × çıkınca kalan.
            final sigar =
                _yaziEni(context, yazi, yaziBicimi) +
                    _yaziEni(context, don, dugmeBicimi) +
                    84 <=
                k.maxWidth;
            final dugme = TextButton(
              onPressed: s.kotaIsleniyor
                  ? null
                  : () => unawaited(
                      _yap(
                        context,
                        () => s.kotaSurdur(asil.ajan, surdur: false),
                      ),
                    ),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size(44, sigar ? 44 : 36),
                textStyle: dugmeBicimi,
              ),
              child: Text(don),
            );
            final ust = Row(
              children: [
                AjanRozeti(ajan: asil.ajan, boyut: 18),
                const SizedBox(width: 9),
                Expanded(child: Text(yazi, style: yaziBicimi)),
                if (sigar) dugme,
                IconButton(
                  tooltip: tx('Kapat'),
                  iconSize: 18,
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 44,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => unawaited(_yap(context, s.kotaDonmeKapat)),
                  icon: Icon(Icons.close_rounded, color: r.onSurfaceVariant),
                ),
              ],
            );
            return sigar
                ? ust
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ust,
                      Padding(
                        padding: const EdgeInsets.only(left: 19),
                        child: dugme,
                      ),
                    ],
                  );
          },
        ),
      );
    },
  );
}

/// "Kiminle sürdürelim?": dokunulan ajanı döndürür; girişi yoksa önce giriş.
class _Secici extends StatefulWidget {
  const _Secici({required this.calisma, required this.sohbet, this.durus});
  final Calisma calisma;
  final Sohbet sohbet;
  final KotaDurusu? durus;

  @override
  State<_Secici> createState() => _SeciciState();
}

class _SeciciState extends State<_Secici> {
  bool _yukleniyor = false;

  Calisma get c => widget.calisma;
  Sohbet get s => widget.sohbet;

  @override
  void initState() {
    super.initState();
    if (s.sunucu != null) _sunucuyaBak();
  }

  Future<void> _sunucuyaBak() async {
    setState(() => _yukleniyor = true);
    await c.sunucuAjanlariGetir(s.sunucu!, yenile: true);
    if (mounted) setState(() => _yukleniyor = false);
  }

  bool get _belirsiz => s.sunucu != null && c.ajanlarBurada(s.sunucu).isEmpty;

  Future<void> _sec(Surduren x) async {
    if (x.hal != InceleyenHali.hazir) {
      await girisPenceresi(context, c, x.ajan, sunucu: s.sunucu);
      if (!mounted) return;
      if (s.sunucu != null) {
        await _sunucuyaBak();
      } else {
        await c.yenile();
      }
      if (!mounted) return;
      final yeni = _surdurenler(
        c,
        s,
        widget.durus,
      ).where((y) => y.ajan == x.ajan).firstOrNull;
      if (yeni?.hazir != true) return;
    }
    if (mounted) Navigator.pop(context, x.ajan);
  }

  Widget _satir(Surduren x, bool son) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final simdiki = x.ajan == s.ajan;
    final bekle = _yukleniyor && !simdiki;
    final kapali = bekle || x.dolu || x.hal == InceleyenHali.kuruluDegil;
    return Opacity(
      opacity: x.hazir && !bekle ? 1 : .45,
      child: InkWell(
        onTap: kapali ? null : () => _sec(x),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: son
              ? null
              : BoxDecoration(
                  border: Border(bottom: BorderSide(color: r.outlineVariant)),
                ),
          child: Row(
            children: [
              AjanRozeti(ajan: x.ajan, boyut: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ajanKisaAdi(x.ajan),
                      style: t.textTheme.bodyLarge?.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      _belirsiz && !simdiki
                          ? (_yukleniyor
                                ? tx('Bakılıyor…')
                                : tx('Durumu öğrenilemedi'))
                          : x.aciklama,
                      style: t.textTheme.bodySmall?.copyWith(
                        color: r.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .86,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 15, bottom: 16),
              width: 32,
              height: 4,
              decoration: BoxDecoration(
                color: r.outline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx('Kiminle sürdürelim?'),
                  style: t.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  tx('Dokununca iş kaldığı yerden devam eder'),
                  style: t.textTheme.bodySmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (_yukleniyor)
            const LinearProgressIndicator(minHeight: 1)
          else
            Divider(height: 1, color: r.outlineVariant),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                4,
                20,
                14 + MediaQuery.paddingOf(context).bottom,
              ),
              child: ListenableBuilder(
                listenable: c,
                builder: (context, _) {
                  final l = _surdurenler(c, s, widget.durus);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final x in l) _satir(x, identical(x, l.last)),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
