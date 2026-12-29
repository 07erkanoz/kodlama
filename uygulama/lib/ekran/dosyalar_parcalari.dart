import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../dil/dil.dart';
import '../model/aktarim.dart';
import '../servis/cihaz_dosyasi.dart';
import '../servis/indirme.dart';
import 'onizleme.dart';

/// Bilgisayardaki bir dosya, klasör ya da çöpteki bir öge.
class UzakOge {
  UzakOge(Map d, String klasorYolu)
    : ad = d['ad'] as String,
      klasor = d['klasor'] == true,
      boyut = (d['boyut'] as num?)?.toInt() ?? 0,
      zaman = (d['zaman'] as num?)?.toInt() ?? 0,
      sayi = (d['sayi'] as num?)?.toInt(),
      kimlik = d['kimlik'] as String?,
      asil = d['asil'] as String?,
      yol =
          d['yol'] as String? ??
          d['dosya'] as String? ??
          yolBirlestir(klasorYolu, d['ad'] as String);

  final String ad, yol;
  final bool klasor;
  final int boyut, zaman;
  final int? sayi;

  /// Çöpteki ögenin künyesi ve silinmeden önceki yeri.
  final String? kimlik, asil;

  /// Aynı yoldaki dosya değişirse eski kopyası gösterilmesin.
  String anahtar(String makine) => '$makine|$zaman|$boyut|$yol';
}

/// Bilgisayar Windows da olabilir: ayraç yolun kendisinden anlaşılır.
String yolAyraci(String yol) => yol.startsWith('/') ? '/' : r'\';
String yolBirlestir(String klasor, String ad) {
  final a = yolAyraci(klasor);
  return klasor.endsWith(a) ? '$klasor$ad' : '$klasor$a$ad';
}

/// '4,1 MB', '820 KB', '212 MB'.
String dosyaBoyutu(num b) {
  var birim = 0;
  var x = b.toDouble();
  while (x >= 1000 && birim < 4) {
    x /= 1024;
    birim++;
  }
  var m = birim >= 2 && x < 100 ? x.toStringAsFixed(1) : x.toStringAsFixed(0);
  if (m.endsWith('.0')) m = m.substring(0, m.length - 2);
  if (!Dil.ingilizce) m = m.replaceAll('.', ',');
  return '$m ${const ['B', 'KB', 'MB', 'GB', 'TB'][birim]}';
}

String yuzde(double o) {
  final n = (o * 100).floor();
  return Dil.ingilizce ? '$n%' : '%$n';
}

String _kalan(Duration d) => d.inSeconds < 60
    ? tx('{n} sn', {'n': d.inSeconds})
    : d.inMinutes < 60
    ? tx('{n} dk', {'n': d.inMinutes})
    : tx('{s} sa {d} dk', {'s': d.inHours, 'd': d.inMinutes % 60});

const klasorRengi = Color(0xFF8B8CF8);

(IconData, Color) _tur(String ad) {
  final u = ad.contains('.') ? ad.split('.').last.toLowerCase() : '';
  return switch (u) {
    'pdf' => (Icons.picture_as_pdf_outlined, const Color(0xFFF87171)),
    'xlsx' ||
    'xls' ||
    'xlsm' ||
    'csv' ||
    'tsv' ||
    'ods' => (Icons.table_chart_outlined, const Color(0xFF4ADE80)),
    'zip' ||
    '7z' ||
    'rar' ||
    'tar' ||
    'gz' ||
    'xz' ||
    'zst' ||
    'bz2' => (Icons.folder_zip_outlined, const Color(0xFFFBBF24)),
    'doc' ||
    'docx' ||
    'odt' ||
    'rtf' => (Icons.article_outlined, const Color(0xFF60A5FA)),
    'ppt' ||
    'pptx' ||
    'odp' => (Icons.slideshow_outlined, const Color(0xFFFB923C)),
    'apk' => (Icons.android, const Color(0xFF4ADE80)),
    _ when resimMi(ad) => (Icons.image_outlined, const Color(0xFF60A5FA)),
    _ when videoMu(ad) => (Icons.movie_outlined, const Color(0xFFF472B6)),
    _ => (dosyaSimgesi(ad), const Color(0xFFA1A1AA)),
  };
}

/// Koyu zemin için seçilen canlı renkler açık temada okunsun diye koyulaşır.
Color _uyarla(BuildContext context, Color renk) =>
    Theme.of(context).brightness == Brightness.dark
    ? renk
    : Color.lerp(renk, Colors.black, .28)!;

class DosyaSimgesi extends StatelessWidget {
  const DosyaSimgesi(this.oge, {super.key, this.boy = 22, this.yuvarlak = 8});
  final UzakOge oge;
  final double boy, yuvarlak;

  @override
  Widget build(BuildContext context) {
    final (simge, ham) = oge.klasor
        ? (Icons.folder, klasorRengi)
        : _tur(oge.ad);
    final renk = _uyarla(context, ham);
    return Container(
      decoration: BoxDecoration(
        color: renk.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(yuvarlak),
      ),
      alignment: Alignment.center,
      child: Icon(simge, color: renk, size: boy),
    );
  }
}

/// Resim ve videonun küçüğü; ötekilerin, küçüğü çıkarılamayanın ve gelene
/// kadar hepsinin simgesi.
class DosyaKaresi extends StatelessWidget {
  const DosyaKaresi(
    this.oge, {
    super.key,
    required this.makine,
    required this.adres,
    this.en = 128,
    this.simgeBoyu = 22,
    this.yuvarlak = 8,
  });
  final UzakOge oge;
  final String makine;
  final Uri? Function(String yol, int en) adres;
  final int en;
  final double simgeBoyu, yuvarlak;

  /// Testler köprüsüz çizsin.
  @visibleForTesting
  static ImageProvider? Function(UzakOge)? deneme;

  @override
  Widget build(BuildContext context) {
    final simge = DosyaSimgesi(oge, boy: simgeBoyu, yuvarlak: yuvarlak);
    final video = videoMu(oge.ad);
    if (oge.klasor || !(video || resimMi(oge.ad))) return simge;
    final a = oge.anahtar(makine);
    final resim =
        deneme?.call(oge) ??
        (KucukResim.yok.contains(a)
            ? null
            : KucukResim(a, en, () => adres(oge.yol, en)));
    if (resim == null) return simge;
    return ClipRRect(
      borderRadius: BorderRadius.circular(yuvarlak),
      child: Image(
        image: resim,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => simge,
        frameBuilder: (_, c, kare, _) => kare == null
            ? simge
            : Stack(
                fit: StackFit.expand,
                children: [
                  c,
                  if (video)
                    const Center(
                      child: Icon(
                        Icons.play_circle_fill,
                        color: Colors.white,
                        size: 26,
                        shadows: [Shadow(blurRadius: 6, color: Colors.black45)],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// Köprünün hazırladığı küçük resim; yalnız bellekte tutulur (köprüde önbelleği
/// var). Hızlı kaydırınca istekler sıraya girer, sohbetin bağlantısı boğulmaz.
class KucukResim extends ImageProvider<KucukResim> {
  const KucukResim(this.anahtar, this.en, this.adres);
  final String anahtar;
  final int en;
  final Uri? Function() adres;

  /// Küçüğü çıkarılamayanlar: her kaydırmada yeniden sorulmaz.
  static final yok = <String>{};

  static final _istemci = HttpClient()
    ..maxConnectionsPerHost = 4
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 20);

  @override
  Future<KucukResim> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(KucukResim key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _al(key, decode), scale: 1);

  Future<ui.Codec> _al(KucukResim key, ImageDecoderCallback decode) async {
    try {
      for (var i = 0; ; i++) {
        final u = adres();
        if (u == null) throw const SocketException('bağlı değil');
        final y = await (await _istemci.getUrl(u))
            .close()
            .timeout(const Duration(seconds: 25));
        if (y.statusCode == 503 && i < 4) {
          await y.drain<void>();
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }
        if (y.statusCode == 404) {
          if (yok.length > 3000) yok.clear();
          yok.add(anahtar);
          await y.drain<void>();
        }
        if (y.statusCode != 200) throw HttpException('${y.statusCode}');
        return await decode(
          await ui.ImmutableBuffer.fromUint8List(
            await consolidateHttpClientResponseBytes(y),
          ),
        );
      }
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is KucukResim && other.anahtar == anahtar && other.en == en;
  @override
  int get hashCode => Object.hash(anahtar, en);
}

// --- aktarımlar

/// Atölye telefonda ya da tablette mi çalışıyor.
bool get telefonda => defaultTargetPlatform == TargetPlatform.android;

String cihazaAlYazisi() =>
    telefonda ? tx('Telefona al') : tx('Bu bilgisayara al');

/// 'Telefona iniyor · %64 · 8,2 MB/sn · 40 sn kaldı'; [kisa] sol panelde.
String aktarimDurumu(Aktarim a, {bool kisa = false}) {
  final o = a.oran == null ? dosyaBoyutu(a.yapilan) : yuzde(a.oran!);
  final yon = a.gonder
      ? tx('{m} bilgisayarına gidiyor', {'m': a.makineAdi})
      : telefonda
      ? tx('Telefona iniyor')
      : tx('Bu bilgisayara iniyor');
  switch (a.hal) {
    case AktarimHali.hata:
      return a.hata ?? tx('Olmadı');
    case AktarimHali.durdu:
      return [tx('Duraklatıldı'), o].join(' · ');
    case AktarimHali.bitti:
      return [
        a.gonder
            ? tx('{m} bilgisayarına gönderildi', {'m': a.makineAdi})
            : tx('İndirilenler klasörüne indi'),
        ?a.uyari,
      ].join(' · ');
    case AktarimHali.suruyor:
      if (a.bekliyor) {
        return [tx('Bağlantı bekleniyor'), o].join(' · ');
      }
      final h = a.hiz, k = a.kalan;
      if (kisa) {
        return [
          o,
          if (h != null) tx('{b}/sn', {'b': dosyaBoyutu(h)}),
          if (k != null)
            _kalan(k)
          else
            a.gonder ? tx('bilgisayara gidiyor') : tx('iniyor'),
        ].join(' · ');
      }
      return [
        yon,
        o,
        if (h != null) tx('{b}/sn', {'b': dosyaBoyutu(h)}),
        if (k != null) tx('{s} kaldı', {'s': _kalan(k)}),
      ].join(' · ');
  }
}

/// Süren aktarım: ad, oran, hız, kalan süre; duraklat ve durdur.
class AktarimSatiri extends StatelessWidget {
  const AktarimSatiri({
    super.key,
    required this.a,
    required this.aktarimlar,
    this.dugmeler = true,
    this.kisa = false,
    this.ek = 0,
  });
  final Aktarim a;
  final Aktarimlar aktarimlar;
  final bool dugmeler, kisa;

  /// Bundan başka süren aktarım sayısı.
  final int ek;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final bitti = a.hal == AktarimHali.bitti, hata = a.hal == AktarimHali.hata;
    return Row(
      children: [
        Icon(
          bitti
              ? Icons.check
              : hata
              ? Icons.error_outline
              : a.gonder
              ? Icons.arrow_upward
              : Icons.arrow_downward,
          size: 18,
          color: hata ? r.error : r.primary,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                ek > 0
                    ? tx('{ad} ve {n} aktarım daha', {'ad': a.ad, 'n': ek})
                    : a.ad,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (!bitti && !hata) ...[
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: a.oran ?? 0,
                    minHeight: 4,
                    backgroundColor: r.surfaceContainerHighest,
                  ),
                ),
              ],
              const SizedBox(height: 5),
              Text(
                aktarimDurumu(a, kisa: kisa),
                maxLines: hata && !kisa ? 3 : 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: hata ? r.error : r.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (dugmeler) ...[
          const SizedBox(width: 6),
          if (a.hal == AktarimHali.suruyor)
            IconButton(
              tooltip: tx('Duraklat'),
              onPressed: () => aktarimlar.durdur(a),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.pause, size: 20),
            )
          else if (bitti && !a.gonder && a.sonuc != null)
            TextButton(
              onPressed: () => ineniAc(context, a),
              child: Text(tx('Aç')),
            )
          else if (!bitti)
            IconButton(
              tooltip: hata ? tx('Yeniden dene') : tx('Sürdür'),
              onPressed: () => aktarimlar.surdur(a),
              visualDensity: VisualDensity.compact,
              icon: Icon(hata ? Icons.refresh : Icons.play_arrow, size: 20),
            ),
          IconButton(
            tooltip: bitti ? tx('Listeden kaldır') : tx('Vazgeç'),
            onPressed: () => aktarimlar.kaldir(a),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 20),
          ),
        ],
      ],
    );
  }
}

Future<void> ineniAc(BuildContext context, Aktarim a) async {
  final m = ScaffoldMessenger.of(context);
  try {
    final oldu = telefonda
        ? await CihazDosyalari.goster(a.sonuc!, a.ad)
        : await launchUrl(Uri.file(a.sonuc!));
    if (oldu) return;
    m.showSnackBar(SnackBar(content: Text(tx('açacak uygulama bulunamadı'))));
  } catch (e) {
    m.showSnackBar(SnackBar(content: Text(tx('Açılamadı: {e}', {'e': e}))));
  }
}

/// Bütün aktarımlar.
Future<void> aktarimlariAc(BuildContext context, Aktarimlar a) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .7,
          ),
          child: ListenableBuilder(
            listenable: a,
            builder: (context, _) {
              final r = Theme.of(context).colorScheme;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            tx('Aktarımlar'),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (a.liste.any((x) => x.hal == AktarimHali.bitti))
                          TextButton(
                            onPressed: a.bitenleriTemizle,
                            child: Text(tx('Bitenleri temizle')),
                          ),
                      ],
                    ),
                  ),
                  if (a.liste.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                      child: Text(
                        tx('Süren aktarım yok.'),
                        style: TextStyle(color: r.onSurfaceVariant),
                      ),
                    ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final x in a.liste.reversed)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 9, 6, 9),
                            child: AktarimSatiri(a: x, aktarimlar: a),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

// --- uygulamanın içinde açma

/// Resimler arasında kaydırılır; video, ses ve pdf tek açılır.
class DosyaGorunumu extends StatefulWidget {
  const DosyaGorunumu({
    super.key,
    required this.ogeler,
    required this.ilk,
    required this.makine,
    required this.adres,
    this.al,
    this.paylas,
  });
  final List<UzakOge> ogeler;
  final int ilk;
  final String makine;
  final DosyaAdresi Function(String yol) adres;
  final void Function(UzakOge)? al, paylas;

  @override
  State<DosyaGorunumu> createState() => _DosyaGorunumuState();
}

class _DosyaGorunumuState extends State<DosyaGorunumu> {
  late final _sayfa = PageController(initialPage: widget.ilk);
  late int _no = widget.ilk;

  @override
  void dispose() {
    _sayfa.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.ogeler[_no];
    final koyu = resimMi(o.ad) || videoMu(o.ad);
    return Scaffold(
      backgroundColor: koyu ? Colors.black : null,
      appBar: AppBar(
        backgroundColor: koyu ? Colors.black : null,
        foregroundColor: koyu ? Colors.white : null,
        title: Text(
          o.ad,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).appBarTheme.titleTextStyle
              ?.copyWith(color: koyu ? Colors.white : null),
        ),
        actions: [
          if (widget.paylas != null)
            IconButton(
              tooltip: tx('Paylaş'),
              onPressed: () => widget.paylas!(o),
              icon: const Icon(Icons.share_outlined),
            ),
          if (widget.al != null)
            IconButton(
              tooltip: cihazaAlYazisi(),
              onPressed: () => widget.al!(o),
              icon: const Icon(Icons.download_outlined),
            ),
        ],
      ),
      body: SafeArea(
        child: PageView.builder(
          controller: _sayfa,
          itemCount: widget.ogeler.length,
          onPageChanged: (n) => setState(() => _no = n),
          itemBuilder: (_, n) {
            final x = widget.ogeler[n];
            return uzakOnizleme(
              x.ad,
              x.anahtar(widget.makine),
              widget.adres(x.yol),
            )!;
          },
        ),
      ),
    );
  }
}
