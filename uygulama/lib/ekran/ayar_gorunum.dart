import 'package:flutter/material.dart';

import '../arayuz/ayar_parcalari.dart';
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
              aciklama: tx('Renklerini duvar kâğıdından alır'),
              sag: ayarAnahtari(a.mica, c.micaDegistir),
              dokun: () => c.micaDegistir(!a.mica),
            ),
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
