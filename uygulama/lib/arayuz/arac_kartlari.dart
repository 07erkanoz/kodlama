import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../dil/dil.dart';
import '../model/sohbet.dart';
import '../model/zaman_yazisi.dart';
import 'ortak.dart';

/// Ajanın köprüdeki araçlarının sohbet kartları: izleme, zamanlama, tarayıcı
/// denemesi ve veritabanı tablosu. Dördü de aynı gövdeyi kullanır.
class AracKarti extends StatelessWidget {
  const AracKarti({
    super.key,
    required this.simge,
    this.renk,
    required this.baslik,
    required this.durum,
    this.cocuklar = const [],
    this.dugmeler = const [],
  });

  final IconData simge;
  final Color? renk;
  final String baslik;
  final String durum;
  final List<Widget> cocuklar;
  final List<Widget> dugmeler;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: r.primary.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: r.primary.withValues(alpha: .4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(simge, size: 20, color: renk ?? r.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      baslik,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        letterSpacing: 0,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      durum,
                      style: TextStyle(
                        fontSize: 12.5,
                        letterSpacing: 0,
                        color: r.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          ...cocuklar,
          if (dugmeler.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.end,
                children: dugmeler,
              ),
            ),
        ],
      ),
    );
  }
}

const _dugmeBicimi = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size(0, 38)),
  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  textStyle: WidgetStatePropertyAll(
    TextStyle(fontSize: 13.5, letterSpacing: 0, fontWeight: FontWeight.w600),
  ),
);

Widget _sade(String yazi, VoidCallback? yap, {IconData? simge}) => simge == null
    ? TextButton(onPressed: yap, style: _dugmeBicimi, child: Text(yazi))
    : TextButton.icon(
        onPressed: yap,
        style: _dugmeBicimi,
        icon: Icon(simge, size: 16),
        label: Text(yazi),
      );

Widget _cerceveli(
  BuildContext context,
  String yazi,
  IconData simge,
  VoidCallback? yap,
) => OutlinedButton.icon(
  onPressed: yap,
  style: _dugmeBicimi,
  icon: Icon(
    simge,
    size: 16,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  ),
  label: Text(yazi),
);

class _Komut extends StatelessWidget {
  const _Komut(this.metin);
  final String metin;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 7),
    child: Text(
      metin,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: monospace.copyWith(
        fontSize: 11.5,
        letterSpacing: 0,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _Kutu extends StatelessWidget {
  const _Kutu(this.metin);
  final String metin;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: const Color(0xFF0F1117),
      borderRadius: BorderRadius.circular(8),
    ),
    child: SelectableText(
      metin,
      style: monospace.copyWith(
        color: const Color(0xFFE5E7EB),
        fontSize: 12,
        letterSpacing: 0,
      ),
    ),
  );
}

/// "40 sn", "7 dk", "2 sa 5 dk".
String izlemeSuresi(double sn) {
  if (sn < 60) return tx('{sn} sn', {'sn': math.max(0, sn.round())});
  final dk = (sn / 60).floor();
  return dk < 60
      ? tx('{n} dk', {'n': dk})
      : tx('{sa} sa {dk} dk', {'sa': dk ~/ 60, 'dk': dk % 60});
}

/// Köprünün izlediği uzun iş. Sürerken geçen süre ve Durdur; bitince aynı kart
/// sonucu gösterir.
class IzlemeKarti extends StatefulWidget {
  const IzlemeKarti({super.key, required this.oge, required this.durdur});
  final IzlemeOge oge;
  final Future<void> Function() durdur;

  @override
  State<IzlemeKarti> createState() => _IzlemeKartiState();
}

class _IzlemeKartiState extends State<IzlemeKarti> {
  Timer? _saat;
  bool _acik = false, _duruyor = false;

  @override
  void initState() {
    super.initState();
    _saatiKur();
  }

  @override
  void didUpdateWidget(IzlemeKarti eski) {
    super.didUpdateWidget(eski);
    _saatiKur();
  }

  void _saatiKur() {
    if (widget.oge.durum != 'suruyor') {
      _saat?.cancel();
      _saat = null;
    } else {
      _saat ??= Timer.periodic(const Duration(seconds: 15), (_) {
        if (!mounted) return;
        setState(() {});
        _saatiKur();
      });
    }
  }

  @override
  void dispose() {
    _saat?.cancel();
    super.dispose();
  }

  Future<void> _durdur() async {
    setState(() => _duruyor = true);
    final m = ScaffoldMessenger.of(context);
    try {
      await widget.durdur();
    } catch (e) {
      m.showSnackBar(
        SnackBar(content: Text(tx('Durdurulamadı: {e}', {'e': e}))),
      );
    }
    if (mounted) setState(() => _duruyor = false);
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final o = widget.oge;
    final baslik = o.makine == null ? o.ad : '${o.ad} · ${o.makine}';
    if (o.durum == 'suruyor') {
      final gecen = DateTime.now().millisecondsSinceEpoch / 1000 - o.basladi;
      return AracKarti(
        simge: Icons.hourglass_top_rounded,
        baslik: baslik,
        durum: tx('İzleniyor · {sure} · beklerken kota harcanmaz', {
          'sure': izlemeSuresi(gecen),
        }),
        cocuklar: [
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: RepaintBoundary(
              child: LinearProgressIndicator(
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
                backgroundColor: r.surfaceContainerHighest,
              ),
            ),
          ),
          if (o.komut != o.ad) _Komut(o.komut),
        ],
        dugmeler: [
          _cerceveli(
            context,
            tx('Durdur'),
            Icons.stop_rounded,
            _duruyor ? null : _durdur,
          ),
        ],
      );
    }
    final tamam = o.durum == 'bitti' && o.kod == 0;
    final sure = izlemeSuresi(o.sure ?? 0);
    return AracKarti(
      simge: tamam
          ? Icons.check_circle_outline_rounded
          : o.durum == 'durduruldu'
          ? Icons.stop_circle_outlined
          : Icons.error_outline_rounded,
      renk: tamam
          ? r.tertiary
          : o.durum == 'durduruldu'
          ? r.onSurfaceVariant
          : r.error,
      baslik: baslik,
      durum: switch (o.durum) {
        'bitti' when tamam => tx('Bitti · {sure} sürdü', {'sure': sure}),
        'bitti' => tx('Hata verdi · {sure} sürdü · çıkış kodu {kod}', {
          'sure': sure,
          'kod': o.kod,
        }),
        'sure' => tx('Süresi doldu, durduruldu · {sure}', {'sure': sure}),
        'durduruldu' => tx('Durduruldu · {sure}', {'sure': sure}),
        'birakildi' => tx('Uzakta durdurulamadı, sürüyor olabilir · {sure}', {
          'sure': sure,
        }),
        _ => tx('Sonucu alınamadan kesildi'),
      },
      cocuklar: [if (_acik) _Kutu(o.cikti.trim())],
      dugmeler: [
        if (!tamam && o.cikti.trim().isNotEmpty)
          _sade(
            _acik ? tx('Çıktıyı gizle') : tx('Çıktıyı göster'),
            () => setState(() => _acik = !_acik),
          ),
      ],
    );
  }
}

/// Ajanın sohbetten kurduğu zamanlanmış iş.
class ZamanlamaKarti extends StatefulWidget {
  const ZamanlamaKarti({
    super.key,
    required this.oge,
    required this.duzenle,
    required this.kaldir,
  });
  final ZamanlamaOge oge;
  final Future<void> Function() duzenle;
  final Future<void> Function() kaldir;

  @override
  State<ZamanlamaKarti> createState() => _ZamanlamaKartiState();
}

class _ZamanlamaKartiState extends State<ZamanlamaKarti> {
  bool _mesgul = false;

  Future<void> _yap(Future<void> Function() is_) async {
    setState(() => _mesgul = true);
    final m = ScaffoldMessenger.of(context);
    try {
      await is_();
    } catch (e) {
      m.showSnackBar(
        SnackBar(content: Text(tx('Kaydedilemedi: {e}', {'e': e}))),
      );
    }
    if (mounted) setState(() => _mesgul = false);
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final o = widget.oge;
    final silindi = o.durum == 'silindi';
    final birKez = o.is_['tarih'] != null;
    final kontrol = o.is_['kontrol'] as String? ?? '';
    return AracKarti(
      simge: birKez ? Icons.event_rounded : Icons.schedule_rounded,
      renk: o.durum == 'acik' ? null : r.onSurfaceVariant,
      baslik: '${o.is_['ad'] ?? ''}',
      durum: [
        if (silindi) tx('Kaldırıldı'),
        if (o.durum == 'duraklatildi') tx('Duraklatıldı'),
        zamanYazisi(o.is_),
      ].join(' · '),
      cocuklar: [if (kontrol.isNotEmpty && !silindi) _Komut(kontrol)],
      dugmeler: silindi || zamaniGecti(o.is_)
          ? const []
          : [
              _sade(tx('Kaldır'), _mesgul ? null : () => _yap(widget.kaldir)),
              _cerceveli(
                context,
                tx('Düzenle'),
                Icons.edit_outlined,
                _mesgul ? null : () => _yap(widget.duzenle),
              ),
            ],
    );
  }
}

/// Ajanın sayfayı görünmeyen tarayıcıda denediği kart: ekran görüntüsü ve
/// kaç adımda ne çıktığı.
class TarayiciKarti extends StatelessWidget {
  const TarayiciKarti({
    super.key,
    required this.oge,
    required this.resim,
    required this.ac,
  });
  final OnizlemeOge oge;
  final ImageProvider Function(String yol) resim;
  final void Function(int ilk) ac;

  Widget _resim(BuildContext context, int i, {double? genislik}) {
    final r = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () => ac(i),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340),
          child: Image(
            image: resim(oge.yollar[i]),
            width: genislik,
            fit: genislik == null ? BoxFit.fitHeight : BoxFit.cover,
            alignment: Alignment.topCenter,
            errorBuilder: (_, _, _) => Container(
              width: genislik ?? 160,
              height: 120,
              color: r.surfaceContainerHigh,
              child: Icon(
                Icons.broken_image_outlined,
                color: r.onSurfaceVariant,
              ),
            ),
            frameBuilder: (_, c, kare, hemen) => kare != null || hemen
                ? c
                : Container(
                    width: genislik ?? 160,
                    height: 200,
                    color: r.surfaceContainerHigh,
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AracKarti(
    simge: Icons.travel_explore_rounded,
    baslik: oge.baslik.isEmpty ? tx('Tarayıcıda denendi') : oge.baslik,
    durum: [
      if (oge.adim > 0)
        oge.adim == 1 ? tx('1 adım') : tx('{n} adım', {'n': oge.adim}),
      switch (oge.sorun) {
        0 => tx('hata yok'),
        1 => tx('1 hata'),
        final n => tx('{n} hata', {'n': n}),
      },
    ].join(' · '),
    cocuklar: [
      Padding(
        padding: const EdgeInsets.only(top: 9),
        child: oge.yollar.length == 1
            ? _resim(context, 0, genislik: double.infinity)
            : SizedBox(
                height: 240,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: oge.yollar.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => _resim(context, i),
                ),
              ),
      ),
    ],
    dugmeler: [
      _sade(tx('Büyüt'), () => ac(0), simge: Icons.open_in_full_rounded),
    ],
  );
}

/// Veritabanından okunan tablo. Geniş tablo yana kayar; ilk satırlar görünür,
/// kalanı düğmeyle açılır.
class TabloKarti extends StatefulWidget {
  const TabloKarti({super.key, required this.oge});
  final TabloOge oge;

  @override
  State<TabloKarti> createState() => _TabloKartiState();
}

class _TabloKartiState extends State<TabloKarti> {
  static const _ilk = 10;
  bool _sorgu = false, _hepsi = false, _kopyalandi = false;
  Timer? _sayac;

  @override
  void dispose() {
    _sayac?.cancel();
    super.dispose();
  }

  Future<void> _kopyala() async {
    final o = widget.oge;
    // Sekmeyle ayrılmış: hesap tablosuna yapıştırınca sütunlara oturur.
    String h(Object? v) => '${v ?? ''}'.replaceAll(RegExp(r'[\t\r\n]+'), ' ');
    await Clipboard.setData(
      ClipboardData(
        text: [
          o.kolonlar.map(h).join('\t'),
          for (final s in o.satirlar) s.map(h).join('\t'),
        ].join('\n'),
      ),
    );
    if (!mounted) return;
    setState(() => _kopyalandi = true);
    _sayac?.cancel();
    _sayac = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _kopyalandi = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final o = widget.oge;
    final satirlar = _hepsi ? o.satirlar : o.satirlar.take(_ilk).toList();
    // Sayı sütunları sağa yaslanır.
    final sayi = [
      for (var i = 0; i < o.kolonlar.length; i++)
        o.satirlar.any((s) => i < s.length && s[i] is num) &&
            o.satirlar.every(
              (s) => i >= s.length || s[i] == null || s[i] is num,
            ),
    ];
    Widget hucre(String s, int i, {bool bas = false, bool bos = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: Text(
              s,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: sayi[i] ? TextAlign.right : TextAlign.left,
              style: TextStyle(
                fontSize: 12.5,
                letterSpacing: 0,
                fontWeight: bas ? FontWeight.w500 : null,
                color: bas || bos ? r.onSurfaceVariant : r.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        );
    final cizgi = BoxDecoration(
      border: Border(bottom: BorderSide(color: r.outlineVariant)),
    );
    final n = o.satirlar.length;
    return AracKarti(
      simge: Icons.table_chart_outlined,
      baslik: o.baslik,
      durum: o.fazla
          ? tx('ilk {n} satır · yalnız okundu', {'n': n})
          : n == 1
          ? tx('1 satır · yalnız okundu')
          : tx('{n} satır · yalnız okundu', {'n': n}),
      cocuklar: [
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, k) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: k.maxWidth),
              child: Table(
                defaultColumnWidth: const IntrinsicColumnWidth(flex: 1),
                children: [
                  TableRow(
                    decoration: cizgi,
                    children: [
                      for (final (i, x) in o.kolonlar.indexed)
                        hucre(x, i, bas: true),
                    ],
                  ),
                  for (final s in satirlar)
                    TableRow(
                      decoration: cizgi,
                      children: [
                        for (var i = 0; i < o.kolonlar.length; i++)
                          i < s.length && s[i] != null
                              ? hucre('${s[i]}'.replaceAll('\n', ' '), i)
                              : hucre('—', i, bos: true),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        if (_sorgu) _Kutu(o.sorgu),
      ],
      dugmeler: [
        if (n > _ilk)
          _sade(
            _hepsi ? tx('Daha az') : tx('Hepsini göster'),
            () => setState(() => _hepsi = !_hepsi),
          ),
        if (o.sorgu.trim().isNotEmpty)
          _sade(
            _sorgu ? tx('Sorguyu gizle') : tx('Sorguyu gör'),
            () => setState(() => _sorgu = !_sorgu),
          ),
        _cerceveli(
          context,
          _kopyalandi ? tx('Kopyalandı') : tx('Kopyala'),
          _kopyalandi ? Icons.check_rounded : Icons.copy_rounded,
          _kopyala,
        ),
      ],
    );
  }
}
