import 'package:flutter/material.dart';

import '../arayuz/ayar_parcalari.dart';
import '../arayuz/mica.dart';
import '../arayuz/pencere.dart';
import '../arayuz/sahne/sahne.dart';
import '../arayuz/sahne/sahne_secimi.dart';
import '../arayuz/tam_ekran.dart';
import '../arayuz/yazi_boyutu.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/termux.dart';

/// Ayarlar › Görünüm ve dil: tema, zemin (mica, saydamlık), yazı, dil, ekran.
class GorunumAyarlari extends StatelessWidget {
  const GorunumAyarlari({super.key, required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: calisma,
    builder: (context, _) {
      final c = calisma, a = calisma.ayarlar;
      Widget tema(ThemeModeSecimi s, String ad) => Expanded(
        child: _TemaKutusu(
          ad: ad,
          secim: s,
          secili: c.tema == s,
          dokun: () => c.temaDegistir(s),
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AyarBasligi(tx('Tema')),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              tema(ThemeModeSecimi.acik, tx('Aydınlık')),
              tema(ThemeModeSecimi.koyu, tx('Karanlık')),
              tema(ThemeModeSecimi.sistem, tx('Sistem')),
            ],
          ),
          AyarGrubu(tx('Zemin'), [
            AyarSatiri(
              baslik: 'Mica',
              aciklama: tx('Arkada yumuşak bir renk geçişi'),
              sag: ayarAnahtari(a.mica, c.micaDegistir),
              dokun: () => c.micaDegistir(!a.mica),
            ),
            if (a.mica)
              _MicaRengi(secili: a.micaRengi, sec: c.micaRengiDegistir),
            if (a.mica)
              AyarKaydirici(
                ad: tx('Saydamlık'),
                yuzde: c.saydamlik,
                enAz: 5,
                enCok: 100,
                adim: 5,
                degisti: (v) => c.saydamlikDegistir(v, kaydet: false),
                bitti: c.saydamlikDegistir,
              ),
          ]),
          AyarGrubu(tx('Yazı ve dil'), [
            YaziBoyutuAyari(calisma: c, satir: true),
            AyarSatiri(
              baslik: tx('Dil'),
              sag: AyarDegeri(_dilAdi),
              dokun: () => _dilSec(context),
            ),
          ]),
          AyarGrubu(tx('Sohbet'), [
            AyarSatiri(
              baslik: tx('Düşünceler açık dursun'),
              aciklama: tx('Kapalıyken düşünme bitince tek satıra katlanır'),
              sag: ayarAnahtari(a.dusunceAcik, c.dusunceAcikDegistir),
              dokun: () => c.dusunceAcikDegistir(!a.dusunceAcik),
            ),
          ]),
          AyarGrubu(tx('Ekran'), [
            AyarSatiri(
              baslik: tx('Çalışma alanı animasyonu'),
              sag: AyarDegeri(SahneTuru.bul(a.sahne).ad),
              dokun: () =>
                  ayarAyrintisi(context, (_) => SahneAyari(calisma: c)),
            ),
            if (tepsiVar)
              StatefulBuilder(
                builder: (context, yenile) {
                  void degis(bool v) {
                    a.tepsideKal = v;
                    tepsiAyarla(v);
                    yenile(() {});
                  }

                  return AyarSatiri(
                    baslik: tx('Sistem tepsisinde kal'),
                    aciklama: tx(
                      'Pencereyi kapatınca ajanlar ve bildirimler sürer',
                    ),
                    sag: ayarAnahtari(a.tepsideKal, degis),
                    dokun: () => degis(!a.tepsideKal),
                  );
                },
              ),
            if (Termux.destekleniyor)
              ValueListenableBuilder<bool>(
                valueListenable: tamEkran,
                builder: (context, acik, _) {
                  void degis(bool v) {
                    a.tamEkran = v;
                    tamEkran.value = v;
                    sistemCubuklariniUygula();
                  }

                  return AyarSatiri(
                    baslik: tx('Tam ekran'),
                    aciklama: tx('Saat ve gezinme çubukları gizlenir'),
                    sag: ayarAnahtari(acik, degis),
                    dokun: () => degis(!acik),
                  );
                },
              ),
          ]),
        ],
      );
    },
  );

  String get _dilAdi => switch (calisma.ayarlar.dil) {
    'tr' => 'Türkçe',
    'en' => 'English',
    _ => Dil.sistemDili == 'tr' ? 'Türkçe' : 'English',
  };

  Future<void> _dilSec(BuildContext context) async {
    final v = await ayarSecimi<String>(
      context,
      baslik: tx('Dil'),
      aciklama: tx('Arayüz ve ajanlara giden Atölye notları bu dilde olur.'),
      secili: calisma.ayarlar.dil,
      secenekler: [
        (
          'sistem',
          tx('Sistem dili ({dil})', {
            'dil': Dil.sistemDili == 'tr' ? 'Türkçe' : 'English',
          }),
          null,
        ),
        ('tr', 'Türkçe', null),
        ('en', 'English', null),
      ],
    );
    if (v != null) calisma.dilDegistir(v);
  }
}

/// Micanın rengi: duvar kâğıdından, hazır renklerden ya da kendi seçtiğinden.
class _MicaRengi extends StatefulWidget {
  const _MicaRengi({required this.secili, required this.sec});

  /// null: duvar kâğıdından.
  final int? secili;
  final ValueChanged<int?> sec;

  @override
  State<_MicaRengi> createState() => _MicaRengiState();
}

class _MicaRengiState extends State<_MicaRengi> {
  static const _hazir = [
    (0x6366F1, 'Çivit'),
    (0x3B82F6, 'Mavi'),
    (0x14B8A6, 'Turkuaz'),
    (0x22C55E, 'Yeşil'),
    (0xEAB308, 'Sarı'),
    (0xF97316, 'Turuncu'),
    (0xEF4444, 'Kırmızı'),
    (0xEC4899, 'Pembe'),
    (0xA855F7, 'Mor'),
    (0x8A8A8A, 'Gri'),
  ];

  /// Karanlık temada zemini koyultanlar.
  static const _koyular = [
    (0x000000, 'Siyah'),
    (0x24272D, 'Antrasit'),
    (0x14284F, 'Lacivert'),
    (0x0B3B3A, 'Petrol'),
    (0x12402A, 'Koyu yeşil'),
    (0x4A1524, 'Bordo'),
    (0x2E1A4F, 'Koyu mor'),
  ];

  late bool _kendi =
      widget.secili != null &&
      ![..._hazir, ..._koyular].any((h) => h.$1 == widget.secili);

  // Çok koyu renkten ton tam okunamaz: kaydırırken buradaki değerler geçerli.
  double _ton = 240, _koyuluk = 0;

  @override
  void initState() {
    super.initState();
    _oku();
  }

  void _oku() {
    final s = widget.secili;
    if (s == null) return;
    final h = HSLColor.fromColor(Color(0xFF000000 | s));
    if (h.saturation > 0) _ton = h.hue;
    _koyuluk = ((.55 - h.lightness) / .49).clamp(0, 1);
  }

  static int _rengi(double ton, double koyuluk) =>
      HSLColor.fromAHSL(
        1,
        ton % 360,
        .8,
        .55 - .49 * koyuluk,
      ).toColor().toARGB32() &
      0xFFFFFF;

  String _ad(String s) => switch (s) {
    'Çivit' => tx('Çivit'),
    'Mavi' => tx('Mavi'),
    'Turkuaz' => tx('Turkuaz'),
    'Yeşil' => tx('Yeşil'),
    'Sarı' => tx('Sarı'),
    'Turuncu' => tx('Turuncu'),
    'Kırmızı' => tx('Kırmızı'),
    'Pembe' => tx('Pembe'),
    'Mor' => tx('Mor'),
    'Siyah' => tx('Siyah'),
    'Antrasit' => tx('Antrasit'),
    'Lacivert' => tx('Lacivert'),
    'Petrol' => tx('Petrol'),
    'Koyu yeşil' => tx('Koyu yeşil'),
    'Bordo' => tx('Bordo'),
    'Koyu mor' => tx('Koyu mor'),
    _ => tx('Gri'),
  };

  Widget _daire({
    required String ad,
    required bool secili,
    required VoidCallback dokun,
    Color? renk,
    Color? kenar,
    Gradient? gecis,
    IconData? simge,
  }) {
    final r = Theme.of(context).colorScheme;
    return Tooltip(
      message: ad,
      child: Semantics(
        button: true,
        selected: secili,
        label: ad,
        child: InkResponse(
          onTap: dokun,
          radius: 22,
          child: Container(
            width: 38,
            height: 38,
            padding: const EdgeInsets.all(3.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                width: 2.4,
                color: secili ? r.primary : Colors.transparent,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: renk,
                gradient: gecis,
                border: Border.all(color: kenar ?? r.outlineVariant),
              ),
              child: simge == null
                  ? null
                  : Icon(
                      simge,
                      size: 16,
                      color: gecis == null ? r.onSurface : Colors.white,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  /// Üstünde renkleri gösteren kaydırıcı; [deger] 0–1.
  Widget _serit({
    required String ad,
    required List<Color> renkler,
    required double deger,
    required ValueChanged<double> degisti,
  }) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ad,
          style: TextStyle(
            fontSize: 13,
            letterSpacing: 0,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Container(
                height: 10,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  gradient: LinearGradient(colors: renkler),
                ),
              ),
            ),
            SliderTheme(
              data: const SliderThemeData(
                trackHeight: 10,
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbColor: Colors.white,
                overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
              ),
              child: SizedBox(
                height: 36,
                child: Semantics(
                  label: ad,
                  child: Slider(value: deger.clamp(0, 1), onChanged: degisti),
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final s = widget.secili;
    final tonlar = [
      for (var t = 0; t <= 360; t += 30)
        Color(0xFF000000 | _rengi(t.toDouble(), 0)),
    ];
    // Aydınlık temada yazı koyudur: zemin koyulaşamaz.
    final acikta =
        s != null &&
        Theme.of(context).brightness == Brightness.light &&
        HSLColor.fromColor(Color(0xFF000000 | s)).lightness < Mica.koyuSinir;
    void kendi({double? ton, double? koyuluk}) {
      setState(() {
        _kendi = true;
        _ton = ton ?? _ton;
        _koyuluk = koyuluk ?? _koyuluk;
      });
      widget.sec(_rengi(_ton, _koyuluk));
    }

    Widget hazir(int renk, String isim, {bool koyu = false}) => _daire(
      ad: _ad(isim),
      secili: !_kendi && s == renk,
      renk: Color(0xFF000000 | renk),
      kenar: koyu ? r.outline : null,
      dokun: () {
        setState(() => _kendi = false);
        widget.sec(renk);
      },
    );
    final ad = s == null
        ? tx('Duvar kâğıdından')
        : _kendi
        ? tx('Kendi rengin')
        : _ad([..._hazir, ..._koyular].firstWhere((h) => h.$1 == s).$2);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                tx('Renk'),
                style: const TextStyle(
                  fontSize: 14.5,
                  letterSpacing: 0,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  ad,
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    letterSpacing: 0,
                    color: r.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _daire(
                ad: tx('Duvar kâğıdından'),
                secili: s == null,
                simge: Icons.wallpaper_rounded,
                renk: r.onSurface.withValues(alpha: .08),
                dokun: () {
                  setState(() => _kendi = false);
                  widget.sec(null);
                },
              ),
              for (final (renk, isim) in _hazir) hazir(renk, isim),
              _daire(
                ad: tx('Kendi rengin'),
                secili: _kendi,
                simge: Icons.colorize_rounded,
                gecis: SweepGradient(colors: tonlar),
                dokun: () {
                  if (_kendi) return;
                  _oku();
                  kendi();
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (renk, isim) in _koyular)
                hazir(renk, isim, koyu: true),
            ],
          ),
          if (_kendi) ...[
            _serit(
              ad: tx('Renk tonu'),
              renkler: tonlar,
              deger: _ton / 359,
              degisti: (v) => kendi(ton: v * 359),
            ),
            _serit(
              ad: tx('Koyuluk'),
              renkler: [
                for (final k in const [0.0, .5, 1.0])
                  Color(0xFF000000 | _rengi(_ton, k)),
              ],
              deger: _koyuluk,
              degisti: (v) => kendi(koyuluk: v),
            ),
          ],
          if (acikta)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tx('Aydınlık temada bu rengin açık tonu kullanılır.'),
                style: TextStyle(
                  fontSize: 13,
                  letterSpacing: 0,
                  color: r.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Temanın küçük resmi ve adı.
class _TemaKutusu extends StatelessWidget {
  const _TemaKutusu({
    required this.ad,
    required this.secim,
    required this.secili,
    required this.dokun,
  });
  final String ad;
  final ThemeModeSecimi secim;
  final bool secili;
  final VoidCallback dokun;

  static Widget _pencere(bool koyu) => ColoredBox(
    color: koyu ? const Color(0xFF1B2130) : const Color(0xFFE6ECF6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColoredBox(
          color: koyu ? const Color(0xFF263049) : const Color(0xFFD3DFF1),
          child: const SizedBox(width: 24),
        ),
        Expanded(
          child: ClipRect(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 5,
                children: [
                  for (final (en, boy, renk) in [
                    (30.0, 5.0, koyu ? Colors.white30 : Colors.black26),
                    (20.0, 5.0, koyu ? Colors.white30 : Colors.black26),
                    (
                      26.0,
                      9.0,
                      koyu ? const Color(0xFFA5A3FF) : const Color(0xFF4B45D6),
                    ),
                  ])
                    Container(
                      width: en,
                      height: boy,
                      decoration: BoxDecoration(
                        color: renk,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: secili,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: dokun,
        child: Column(
          children: [
            Container(
              height: 70,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  width: secili ? 2.4 : 1,
                  color: secili ? r.primary : r.outlineVariant,
                ),
              ),
              child: secim == ThemeModeSecimi.sistem
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _pencere(false)),
                        Expanded(child: _pencere(true)),
                      ],
                    )
                  : _pencere(secim == ThemeModeSecimi.koyu),
            ),
            const SizedBox(height: 6),
            Text(
              ad,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                letterSpacing: 0,
                fontWeight: secili ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
