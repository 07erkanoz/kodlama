import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../arayuz/is_satiri.dart';
import '../arayuz/sahne/sahne.dart';
import '../arayuz/sahne/sahne_secimi.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/is_durumu.dart';
import '../model/sohbet.dart';
import 'is_panosu.dart';

/// Çalışma alanı: ajanların canlı işleri seçilen animasyonda. Sohbetten
/// açılınca o sohbeti ve verdiği işleri, listeden açılınca bütün makineleri
/// gösterir. İzinler buradan da verilir.
class CalismaAlani extends StatefulWidget {
  const CalismaAlani({
    super.key,
    required this.calisma,
    this.sohbet,
    this.durum,
  });
  final Calisma calisma;

  /// Açık sohbet; yoksa bütün işler.
  final Sohbet? sohbet;

  /// Denemede verilir; yoksa canlı olaylardan kurulur.
  final IsDurumu? durum;

  @override
  State<CalismaAlani> createState() => _CalismaAlaniState();
}

class _CalismaAlaniState extends State<CalismaAlani> {
  Calisma get c => widget.calisma;
  late final _durum = widget.durum ?? IsDurumu(c, sabit: widget.sohbet);
  late bool _yalniz = widget.sohbet != null;
  String? _secili;
  bool _adlar = true;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (widget.durum == null) _durum.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
    // Sahneler gece: üstündeki yazılar her temada koyu düzende.
    data: ThemeData(
      brightness: Brightness.dark,
      colorSchemeSeed: const Color(0xFFFF7A2E),
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
    ),
    child: AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: sahneZemini,
        body: ListenableBuilder(
          listenable: Listenable.merge([_durum, c]),
          builder: (context, _) => LayoutBuilder(builder: _govde),
        ),
      ),
    ),
  );

  Widget _govde(BuildContext context, BoxConstraints k) {
    final hepsi = _durum.tablo;
    final tablo = _yalniz ? hepsi.yalniz(_durum.sabitKimlik) : hepsi;
    final secili = tablo.is_(_secili);
    final kartlar = [
      if (secili != null)
        secili
      else
        for (final x in tablo.isler)
          if (x.onaylar.isNotEmpty) x,
    ];
    final dar = k.maxWidth < 600 && k.maxHeight > k.maxWidth * 1.2;
    final sahne = SahneGorunumu(
      tur: SahneTuru.bul(c.ayarlar.sahne),
      tablo: tablo,
      etiketler: _adlar,
      ustPay: MediaQuery.paddingOf(context).top + 54,
      altPay: !dar && kartlar.isNotEmpty && k.maxHeight > 600 ? 172 : 0,
      dokunuldu: (x) => setState(() => _secili = x?.kimlik),
    );
    final makineler = {for (final x in tablo.isler) x.makine}.length;
    // Dikey telefonda sahne üstte, işler altta; katlanır, tablet ve
    // bilgisayarda sahne bütün ekranı kaplar.
    if (dar) {
      return Column(
        children: [
          Expanded(
            flex: 58,
            child: Stack(
              children: [
                Positioned.fill(child: sahne),
                _ust(context, hepsi, tablo, false),
              ],
            ),
          ),
          Expanded(flex: 42, child: _liste(context, tablo, makineler > 1)),
        ],
      );
    }
    return Stack(
      children: [
        Positioned.fill(child: sahne),
        _ust(context, hepsi, tablo, k.maxWidth >= 840),
        if (kartlar.isNotEmpty)
          Positioned(
            left: 0,
            bottom: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 400,
                    maxHeight: k.maxHeight * .6,
                  ),
                  child: DecoratedBox(
                    decoration: camKutu(
                      16,
                      cizgi: kartlar.any((x) => x.onaylar.isNotEmpty)
                          ? bekleyenRenk
                          : null,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final x in kartlar)
                            _satir(context, x, false, makineler > 1),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _satir(BuildContext context, AjanIsi x, bool alt, bool makine) =>
      IsSatiri(
        key: ValueKey(x.kimlik),
        calisma: c,
        is_: x,
        icerlek: alt,
        makineGoster: makine,
        secili: false,
        dokun: x.ozet == null ? null : () => isiAc(context, c, x),
        ac: (x) => isiAc(context, c, x),
      );

  Widget _liste(BuildContext context, IsTablosu t, bool makine) {
    // İzin bekleyen en üstte: düğmesi kaydırmadan görünsün.
    final bekleyen = [
      for (final x in t.isler)
        if (x.onaylar.isNotEmpty) x,
    ];
    final l = [
      for (final x in bekleyen) (x, false),
      ...isSirasi(t.isler.where((x) => x.onaylar.isEmpty)),
    ];
    return ColoredBox(
      color: const Color(0xFF0B0B0D),
      child: l.isEmpty
          ? Center(
              child: Text(
                tx('Şu an çalışan ajan yok'),
                style: const TextStyle(color: Colors.white70),
              ),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                6,
                8,
                6,
                12 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                for (final (x, alt) in l) _satir(context, x, alt, makine),
              ],
            ),
    );
  }

  Widget _dugme(IconData i, String ad, VoidCallback f) => DecoratedBox(
    decoration: camKutu(23),
    child: IconButton(
      tooltip: ad,
      onPressed: f,
      icon: Icon(i, size: 20, color: Colors.white),
    ),
  );

  Widget _ust(
    BuildContext context,
    IsTablosu hepsi,
    IsTablosu tablo,
    bool genis,
  ) => Positioned(
    left: 0,
    right: 0,
    top: 0,
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: Column(
          children: [
            Row(
              children: [
                _dugme(
                  Icons.close_rounded,
                  tx('Kapat'),
                  () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SahneSecici(calisma: c, genis: genis),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _dugme(
                  Icons.view_list_rounded,
                  tx('İş panosu'),
                  () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => IsPanosu(calisma: c, durum: _durum),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                // Başka işler de varsa hepsine geçilir.
                if (widget.sohbet != null &&
                    (!_yalniz || hepsi.isler.length > tablo.isler.length))
                  _yazili(
                    _yalniz
                        ? tx('Bütün işler ({n})', {'n': hepsi.isler.length})
                        : tx('Yalnız bu sohbet'),
                    () => setState(() => _yalniz = !_yalniz),
                  ),
                const SizedBox(width: 6),
                _dugme(
                  _adlar ? Icons.label_outline : Icons.label_off_outlined,
                  _adlar ? tx('Adları gizle') : tx('Adları göster'),
                  () => setState(() => _adlar = !_adlar),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _yazili(String m, VoidCallback f) => DecoratedBox(
    decoration: camKutu(23),
    child: TextButton(
      onPressed: f,
      child: Text(m, style: const TextStyle(color: Colors.white)),
    ),
  );
}
