import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../arayuz/pencere.dart';
import '../arayuz/profil_secici.dart';
import '../model/calisma.dart';
import '../model/kota.dart';
import '../servis/kopru_istemci.dart';
import 'calisma_alani.dart';
import 'is_panosu.dart';
import 'ayarlar_ekrani.dart';
import 'kullanim_ekrani.dart';
import 'oturum_arama.dart';
import '../dil/dil.dart';
import '../model/yol.dart';

/// Kenar çubuğu: yeni oturum, gruplanmış oturumlar, kota ve tema.
/// Dar ekranda çekmecede açılır.
class OturumListesi extends StatefulWidget {
  const OturumListesi({super.key, required this.calisma, this.secildi});

  final Calisma calisma;

  /// Dar ekranda çekmeceyi kapatmak için.
  final VoidCallback? secildi;

  @override
  State<OturumListesi> createState() => _OturumListesiState();
}

/// Bir sohbetin projesi: anahtarı (gruplama ve kapatma için) ve görünen adı.
(String, String) _proje(Map<String, dynamic> o) {
  final sunucu = o['sunucu'] as String?;
  if (sunucu != null) {
    final uzak = (o['uzak_klasor'] as String? ?? '~');
    final ad = uzak.yolParcalari.lastOrNull ?? uzak;
    return ('$sunucu:$uzak', '$sunucu · $ad');
  }
  final cwd = o['cwd'] as String? ?? '';
  return (cwd, cwd.yolParcalari.lastOrNull ?? cwd);
}

class _OturumListesiState extends State<OturumListesi> {
  Calisma get calisma => widget.calisma;
  VoidCallback? get secildi => widget.secildi;

  /// Proje grupları: çalışan proje kendiliğinden açık, ötekiler kapalı.
  /// Elle açılan / kapatılan yalnız bu açılışta geçerli (kalıcı değil):
  /// uygulama yeniden açılınca yine yalnız aktif projeler açık gelir.
  static final _elleAcilan = <String>{};
  static final _elleKapatilan = <String>{};

  bool _projeAcik(String anahtar, bool calisiyor) => calisiyor
      ? !_elleKapatilan.contains(anahtar)
      : _elleAcilan.contains(anahtar);

  void _projeAcKapa(String anahtar, bool calisiyor) {
    final kume = calisiyor ? _elleKapatilan : _elleAcilan;
    if (!kume.remove(anahtar)) kume.add(anahtar);
    setState(() {});
  }

  void _grubuAcKapa(String anahtar) {
    final acik = calisma.ayarlar.acikGruplar;
    if (!acik.remove(anahtar)) acik.add(anahtar);
    calisma.ayarlar.acikGruplar = acik;
    setState(() {});
  }

  Future<void> _yenidenAdlandir(String anahtar, String ad) async {
    final kutu = TextEditingController(text: ad);
    final yeni = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Grubu yeniden adlandır')),
        content: TextField(
          controller: kutu,
          autofocus: true,
          decoration: InputDecoration(
            labelText: tx('Ad'),
            helperText: anahtar,
            helperMaxLines: 2,
          ),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: Text(tx('Varsayılan ad')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, kutu.text),
            child: Text(tx('Kaydet')),
          ),
        ],
      ),
    );
    kutu.dispose();
    if (yeni == null) return;
    final adlar = calisma.ayarlar.grupAdlari;
    if (yeni.trim().isEmpty) {
      adlar.remove(anahtar);
    } else {
      adlar[anahtar] = yeni.trim();
    }
    calisma.ayarlar.grupAdlari = adlar;
    setState(() {});
  }

  Future<void> _grubuSil(
    String ad,
    List<Map<String, dynamic>> oturumlar,
  ) async {
    final calisan = oturumlar.where((o) => o['durum'] == 'calisiyor').length;
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          oturumlar.length == 1
              ? tx('"{ad}" grubundaki 1 sohbet silinsin mi?', {'ad': ad})
              : tx('"{ad}" grubundaki {n} sohbet silinsin mi?', {
                  'ad': ad,
                  'n': oturumlar.length,
                }),
        ),
        content: Text(
          tx(
                'Sohbetler listeden ve Atölye kaydından silinir; proje klasörü ve '
                'dosyalar silinmez.',
              ) +
              (calisan == 0
                  ? ''
                  : calisan == 1
                  ? ' ${tx('Çalışan 1 iş durdurulur.')}'
                  : ' ${tx('Çalışan {n} iş durdurulur.', {'n': calisan})}'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tx('Sil')),
          ),
        ],
      ),
    );
    if (evet != true) return;
    for (final o in oturumlar) {
      await calisma.oturumSil(o['id'] as String);
    }
  }

  Future<void> _yeniOturum(Map<String, dynamic> ornek, String makine) async {
    if (makine != calisma.etkinMakine) {
      await calisma.profilSec(makine == 'yerel' ? null : makine);
    }
    final sunucu = ornek['sunucu'] as String?;
    calisma.baslangica(
      cwd: sunucu == null ? ornek['cwd'] as String? : null,
      sunucu: sunucu,
      uzakKlasor: ornek['uzak_klasor'] as String?,
    );
    secildi?.call();
  }

  /// Projeye göre gruplar: çalışanlar, sonra en son çalışılan proje üstte;
  /// yalnız çalışan projeler açık gelir. Her grubun içinde
  /// sohbetler en yeniden eskiye.
  List<Widget> _projeGruplari(
    BuildContext context,
    List<Map<String, dynamic>> oturumlar, {
    String makine = 'yerel',
    double girinti = 0,
  }) {
    // Anahtar makineyle başlar: iki makinede aynı adlı klasör ayrı gruptur.
    final gruplar = <String, (String, List<Map<String, dynamic>>)>{};
    for (final o in oturumlar) {
      final (anahtar, ad) = _proje(o);
      (gruplar['$makine|$anahtar'] ??= (ad, [])).$2.add(o);
    }
    num son(List<Map<String, dynamic>> l) => l
        .map((o) => o['guncelleme'] as num? ?? 0)
        .fold<num>(0, (a, b) => a > b ? a : b);
    // Çalışan projeler en üstte, sonra en son işlem yapılan.
    int calisanMi(List<Map<String, dynamic>> l) =>
        l.any((o) => o['durum'] == 'calisiyor') ? 1 : 0;
    final sirali = gruplar.entries.toList()
      ..sort((a, b) {
        final c = calisanMi(b.value.$2) - calisanMi(a.value.$2);
        return c != 0 ? c : son(b.value.$2).compareTo(son(a.value.$2));
      });
    final adlar = calisma.ayarlar.grupAdlari;
    final seciliId = calisma.secili?.id;
    bool calisan(MapEntry<String, (String, List<Map<String, dynamic>>)> g) =>
        g.value.$2.any((o) => o['durum'] == 'calisiyor');
    return [
      for (final g in sirali) ...[
        _GrupBasligi(
          girinti: girinti,
          ad: adlar[g.key] ?? g.value.$1,
          ipucu: g.key.substring(g.key.indexOf('|') + 1),
          sayi: g.value.$2.length,
          calisiyor: calisan(g),
          acik: _projeAcik(g.key, calisan(g)),
          onTap: () => _projeAcKapa(g.key, calisan(g)),
          yeniOturum: () => _yeniOturum(g.value.$2.first, makine),
          yenidenAdlandir: () =>
              _yenidenAdlandir(g.key, adlar[g.key] ?? g.value.$1),
          sil: () => _grubuSil(adlar[g.key] ?? g.value.$1, g.value.$2),
        ),
        ..._grupSatirlari(
          context,
          g.value.$2,
          acik: _projeAcik(g.key, calisan(g)),
          seciliId: seciliId,
          makine: makine,
          girinti: girinti,
        ),
      ],
    ];
  }

  /// Alt oturumu açık ana sohbetler (yalnız bu açılışta; varsayılan kapalı).
  static final _altAcik = <String>{};

  /// Bir projenin sohbetleri: ajanın açtığı alt oturumlar (araştırma vb.)
  /// kendi ana sohbetinin altında "n alt oturum" satırına katlanır. Kapalı
  /// grupta yalnız seçili sohbet görünür.
  List<Widget> _grupSatirlari(
    BuildContext context,
    List<Map<String, dynamic>> liste, {
    required bool acik,
    required String? seciliId,
    required String makine,
    required double girinti,
  }) {
    final idler = {for (final o in liste) o['id']};
    final altlar = <Object?, List<Map<String, dynamic>>>{};
    for (final o in liste) {
      final ana = o['ana_oturum'];
      if (ana != null && ana != o['id'] && idler.contains(ana)) {
        (altlar[ana] ??= []).add(o);
      }
    }
    final cocuklar = {for (final l in altlar.values) ...l.map((o) => o['id'])};
    Widget satir(Map<String, dynamic> o, {double ek = 0}) => _satir(
      context,
      o,
      girinti: true,
      makine: makine,
      ekGirinti: girinti + ek,
    );
    return [
      for (final o in liste)
        if (!cocuklar.contains(o['id']))
          ...() {
            final alt = altlar[o['id']] ?? const <Map<String, dynamic>>[];
            final altSecili = alt.any((x) => x['id'] == seciliId);
            final altAcik = _altAcik.contains(o['id']);
            return [
              if (acik || o['id'] == seciliId || altSecili) satir(o),
              if (alt.isNotEmpty && acik)
                _AltOturumSatiri(
                  girinti: girinti + 46,
                  sayi: alt.length,
                  calisiyor: alt.any((x) => x['durum'] == 'calisiyor'),
                  acik: altAcik,
                  onTap: () => setState(() {
                    if (!_altAcik.remove(o['id'])) {
                      _altAcik.add(o['id'] as String);
                    }
                  }),
                ),
              for (final x in alt)
                if ((acik && altAcik) || x['id'] == seciliId) satir(x, ek: 24),
            ];
          }(),
    ];
  }

  /// Birden çok makine varken: makine › proje › sohbet. Etkin makinenin
  /// sohbetleri Calisma'dan, ötekilerinki arka plan bağlantısından gelir.
  List<Widget> _makineGruplari(BuildContext context) {
    final c = calisma;
    final acik = c.ayarlar.acikGruplar;
    return [
      for (final (id, ad) in c.makineListesi)
        ...() {
          final etkin = id == c.etkinMakine;
          final m = c.arkaMakineler[id];
          final oturumlar = <Map<String, dynamic>>[
            for (final o in etkin ? c.oturumlar : m?.oturumlar ?? const [])
              if (o['asistan'] != true) o,
          ];
          final baglanti = etkin ? c.baglanti : m?.baglanti;
          // Makineler açık gelir; kapatılan "m-kapali:<id>" olarak saklanır.
          final kapali = acik.contains('m-kapali:$id');
          return [
            _MakineBasligi(
              ad: ad,
              yerel: id == 'yerel',
              bagli: baglanti == BaglantiDurumu.bagli,
              hata: etkin ? c.profilHatasi : m?.hata,
              calisiyor: oturumlar.any((o) => o['durum'] == 'calisiyor'),
              onay: etkin ? 0 : m?.onaySayisi ?? 0,
              acik: !kapali,
              onTap: () => _grubuAcKapa('m-kapali:$id'),
            ),
            if (!kapali)
              if (oturumlar.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(34, 2, 8, 8),
                  child: Text(
                    baglanti == BaglantiDurumu.bagli
                        ? tx('Sohbet yok')
                        : tx('Bağlanılıyor…'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                ..._projeGruplari(context, oturumlar, makine: id, girinti: 12),
          ];
        }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return ListenableBuilder(
      listenable: calisma,
      builder: (context, _) {
        final c = calisma;
        final bugun = DateTime.now();
        final gunBasi =
            DateTime(
              bugun.year,
              bugun.month,
              bugun.day,
            ).millisecondsSinceEpoch /
            1000;
        // Asistan sohbetleri kendi grubunda; projelerle karışmaz.
        final projeler = [
          for (final o in c.oturumlar)
            if (o['asistan'] != true) o,
        ];
        final asistan = c.asistanOturumlari;
        final bugunku = [
          for (final o in projeler)
            if ((o['guncelleme'] as num? ?? 0) >= gunBasi) o,
        ];
        final onceki = [
          for (final o in projeler)
            if ((o['guncelleme'] as num? ?? 0) < gunBasi) o,
        ];
        return Material(
          color: r.surfaceContainerLow,
          child: SafeArea(
            right: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Linux masaüstünde logo, arama ve bağlantı pencere çubuğunda.
                if (ozelPencereCubugu)
                  const SizedBox(height: 12)
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
                    child: Row(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: r.primary,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.terminal_rounded,
                            size: 17,
                            color: r.onPrimary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Atölye',
                                style: t.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              ProfilSecici(
                                calisma: c,
                                yonet: () {
                                  secildi?.call();
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => AyarlarEkrani(
                                        calisma: c,
                                        kategori: 'baglanti',
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        if (c.yetenek('ara'))
                          IconButton(
                            tooltip: tx('Oturumlarda ara'),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              secildi?.call();
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => OturumArama(calisma: c),
                                ),
                              );
                            },
                            icon: const Icon(Icons.search, size: 20),
                          ),
                        BaglantiIsareti(durum: c.baglanti),
                      ],
                    ),
                  ),
                if (c.profilHatasi != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Material(
                      color: r.errorContainer,
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              c.profilHatasi!,
                              style: t.textTheme.bodySmall?.copyWith(
                                color: r.onErrorContainer,
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: c.baslat,
                                  child: Text(tx('Yeniden dene')),
                                ),
                                TextButton(
                                  onPressed: () => c.profilSec(null),
                                  child: Text(tx('Bu cihaza dön')),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: FilledButton.icon(
                    onPressed: c.baglanti == BaglantiDurumu.bagli
                        ? () {
                            c.baslangica();
                            secildi?.call();
                          }
                        : null,
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(tx('Yeni oturum')),
                  ),
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      foregroundColor: r.onSurface,
                      iconColor: r.primary,
                    ),
                    onPressed: () {
                      secildi?.call();
                      magazaAc(context, c);
                    },
                    icon: const Icon(Icons.storefront_outlined, size: 18),
                    label: Text(
                      tx('Araç mağazası'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: c.oturumlar.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              c.baglanti == BaglantiDurumu.bagli
                                  ? tx('Henüz oturum yok.')
                                  : tx('Köprü bekleniyor…'),
                              style: t.textTheme.bodySmall?.copyWith(
                                color: r.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          children: [
                            _GruplamaSecici(
                              projeye: c.ayarlar.projeyeGoreGrupla,
                              degisti: (v) => setState(
                                () => c.ayarlar.projeyeGoreGrupla = v,
                              ),
                            ),
                            if (c.ayarlar.projeyeGoreGrupla &&
                                c.makineListesi.length > 1)
                              ..._makineGruplari(context)
                            else if (c.ayarlar.projeyeGoreGrupla)
                              ..._projeGruplari(context, projeler)
                            else ...[
                              if (bugunku.isNotEmpty) ...[
                                _Baslik(tx('Bugün')),
                                for (final o in bugunku) _satir(context, o),
                              ],
                              if (onceki.isNotEmpty) ...[
                                _Baslik(tx('Önceki')),
                                for (final o in onceki) _satir(context, o),
                              ],
                            ],
                            if (asistan.isNotEmpty) ...[
                              _Baslik(tx('Asistan')),
                              for (final o in asistan) _satir(context, o),
                            ],
                          ],
                        ),
                ),
                Divider(height: 1, color: r.outlineVariant),
                if (c.guncelKotalar.isNotEmpty) KotaPaneli(calisma: c),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: Row(
                    children: [
                      // Dar yan panelde (katlanır telefonun iç ekranı) taşmasın: gerekirse küçülür.
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _TemaDugmesi(calisma: c),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: tx('Ayarlar · GitHub · SSH'),
                        onPressed: () {
                          secildi?.call();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => AyarlarEkrani(calisma: c),
                            ),
                          );
                        },
                        icon: const Icon(Icons.settings_outlined, size: 20),
                      ),
                      IconButton(
                        tooltip: tx('İş panosu'),
                        onPressed: () {
                          secildi?.call();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => IsPanosu(calisma: c),
                            ),
                          );
                        },
                        icon: const Icon(Icons.view_list_rounded, size: 20),
                      ),
                      IconButton(
                        tooltip: tx('Çalışma alanı: ajanları canlı izle'),
                        onPressed: () {
                          secildi?.call();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => CalismaAlani(calisma: c),
                            ),
                          );
                        },
                        icon: const Icon(Icons.smart_toy_outlined, size: 20),
                      ),
                      IconButton(
                        tooltip: tx('Yenile'),
                        onPressed: c.yenile,
                        icon: const Icon(Icons.refresh, size: 20),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _satir(
    BuildContext context,
    Map<String, dynamic> o, {
    bool girinti = false,
    String? makine,
    double ekGirinti = 0,
  }) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final secili = calisma.secili?.id == o['id'];
    return Padding(
      padding: EdgeInsets.only(bottom: 2, left: (girinti ? 10 : 0) + ekGirinti),
      child: Material(
        color: secili ? r.surfaceContainerHighest : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            if (makine != null && makine != calisma.etkinMakine) {
              calisma.makinedeAc(makine, o);
            } else {
              calisma.sec(o);
            }
            secildi?.call();
          },
          onLongPress: () => _sil(context, o),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                AjanRozeti(
                  ajan: o['ajan'] as String,
                  boyut: 26,
                  calisiyor: o['durum'] == 'calisiyor',
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        o['baslik'] as String? ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodyMedium?.copyWith(
                          fontWeight: secili
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: r.onSurface,
                        ),
                      ),
                      // Bir ajanın açtığı yan oturum: hangi oturumdan açıldığı.
                      if (o['ana_oturum'] != null)
                        Text(
                          tx('↳ {baslik} oturumundan', {
                            'baslik':
                                o['ana_baslik'] as String? ??
                                tx('kapanmış bir oturum'),
                          }),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall?.copyWith(
                            color: r.primary,
                          ),
                        ),
                      // Ajanın şu an çalışan alt ajanları (Claude'un Agent aracı).
                      if ((o['alt_ajanlar'] as List?)?.isNotEmpty == true)
                        Text(
                          _altAjanSatiri(o['alt_ajanlar'] as List),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall?.copyWith(
                            color: r.tertiary,
                          ),
                        ),
                      const SizedBox(height: 1),
                      Text(
                        girinti
                            ? goreliZaman(o['guncelleme'] as num?)
                            : '${(o['cwd'] as String? ?? '').yolAdi} · ${goreliZaman(o['guncelleme'] as num?)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodySmall?.copyWith(
                          color: r.onSurfaceVariant,
                        ),
                      ),
                      // Ajanın son yanıtı: ne yapıldığının kısa özeti.
                      if ((o['son_metin'] as String? ?? '').isNotEmpty)
                        Text(
                          o['son_metin'] as String,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall?.copyWith(
                            color: r.outline,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _sil(BuildContext context, Map<String, dynamic> o) async {
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Oturum silinsin mi?')),
        content: Text(
          tx(
            '"{baslik}" listeden ve Atölye kaydından silinir. '
            'Klasördeki dosyalara dokunulmaz.',
            {'baslik': o['baslik']},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tx('Sil')),
          ),
        ],
      ),
    );
    if (evet == true) await calisma.oturumSil(o['id'] as String);
  }
}

/// Kenar çubuğunun üstünde: sohbetleri projeye ya da tarihe göre sırala.
class _GruplamaSecici extends StatelessWidget {
  const _GruplamaSecici({required this.projeye, required this.degisti});
  final bool projeye;
  final ValueChanged<bool> degisti;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    Widget dugme(bool deger, IconData simge, String ad) {
      final secili = projeye == deger;
      return Expanded(
        child: Material(
          color: secili ? r.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: secili ? null : () => degisti(deger),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    simge,
                    size: 15,
                    color: secili ? r.onSecondaryContainer : r.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    ad,
                    style: t.textTheme.labelMedium?.copyWith(
                      color: secili
                          ? r.onSecondaryContainer
                          : r.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 4),
      child: Row(
        children: [
          dugme(true, Icons.folder_outlined, tx('Projeler')),
          const SizedBox(width: 4),
          dugme(false, Icons.schedule_outlined, tx('Tarih')),
        ],
      ),
    );
  }
}

/// Makine başlığı (Bu cihaz, Ofis PC…): bağlantı noktası, çalışan iş, bekleyen onay.
class _MakineBasligi extends StatelessWidget {
  const _MakineBasligi({
    required this.ad,
    required this.yerel,
    required this.bagli,
    required this.hata,
    required this.calisiyor,
    required this.onay,
    required this.acik,
    required this.onTap,
  });
  final String ad;
  final bool yerel, bagli, calisiyor, acik;
  final String? hata;
  final int onay;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Tooltip(
        message: bagli
            ? tx('{ad}: bağlı', {'ad': ad})
            : (hata ?? tx('{ad}: bağlanılıyor', {'ad': ad})),
        waitDuration: const Duration(milliseconds: 600),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: acik ? 0 : -.25,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 18,
                    color: r.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  yerel ? Icons.smartphone_outlined : Icons.dns_outlined,
                  size: 17,
                  color: bagli ? r.onSurface : r.outline,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    ad,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.titleSmall?.copyWith(
                      color: bagli ? r.onSurface : r.outline,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (onay > 0)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withValues(alpha: .2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      tx('{n} onay', {'n': onay}),
                      style: t.textTheme.labelSmall?.copyWith(
                        color: const Color(0xFFF59E0B),
                      ),
                    ),
                  ),
                if (calisiyor)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: SizedBox.square(
                      dimension: 10,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: r.primary,
                      ),
                    ),
                  ),
                Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: bagli ? const Color(0xFF22C55E) : r.outline,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Proje grubunun başlığı: açılır/kapanır; sohbet sayısı, çalışan varsa işaret.
/// Ana sohbetin altındaki "3 alt oturum" satırı: dokununca alt oturumlar
/// açılır / kapanır; biri çalışıyorsa döner.
class _AltOturumSatiri extends StatelessWidget {
  const _AltOturumSatiri({
    required this.girinti,
    required this.sayi,
    required this.calisiyor,
    required this.acik,
    required this.onTap,
  });
  final double girinti;
  final int sayi;
  final bool calisiyor, acik;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Padding(
      padding: EdgeInsets.only(left: girinti, bottom: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            children: [
              AnimatedRotation(
                turns: acik ? 0 : -.25,
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  Icons.expand_more_rounded,
                  size: 16,
                  color: r.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  sayi == 1
                      ? tx('1 alt oturum')
                      : tx('{n} alt oturum', {'n': sayi}),
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.labelSmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
              ),
              if (calisiyor) ...[
                const SizedBox(width: 6),
                SizedBox.square(
                  dimension: 10,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: r.primary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _GrupBasligi extends StatelessWidget {
  const _GrupBasligi({
    this.girinti = 0,
    required this.ad,
    required this.ipucu,
    required this.sayi,
    required this.calisiyor,
    required this.acik,
    required this.onTap,
    required this.yeniOturum,
    required this.yenidenAdlandir,
    required this.sil,
  });
  final String ad, ipucu;
  final int sayi;
  final bool calisiyor, acik;
  final double girinti;
  final VoidCallback onTap, yeniOturum, yenidenAdlandir, sil;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Padding(
      padding: EdgeInsets.only(top: 6, bottom: 2, left: girinti),
      child: Tooltip(
        message: ipucu,
        waitDuration: const Duration(milliseconds: 600),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: acik ? 0 : -.25,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 18,
                    color: r.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.folder_outlined,
                  size: 16,
                  color: r.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    ad,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.labelLarge?.copyWith(
                      color: r.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (calisiyor)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: SizedBox.square(
                      dimension: 10,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: r.primary,
                      ),
                    ),
                  ),
                Text(
                  '$sayi',
                  style: t.textTheme.labelSmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
                SizedBox(
                  width: 28,
                  height: 24,
                  child: PopupMenuButton<String>(
                    tooltip: tx('Grup'),
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    icon: Icon(Icons.more_vert, color: r.onSurfaceVariant),
                    onSelected: (v) => switch (v) {
                      'yeni' => yeniOturum(),
                      'ad' => yenidenAdlandir(),
                      _ => sil(),
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'yeni',
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.add),
                          title: Text(tx('Bu projede yeni oturum')),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'ad',
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.edit_outlined),
                          title: Text(tx('Yeniden adlandır')),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'sil',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.delete_outline, color: r.error),
                          title: Text(
                            tx('Sohbetleri sil'),
                            style: TextStyle(color: r.error),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Baslik extends StatelessWidget {
  const _Baslik(this.metin);
  final String metin;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 6),
      child: Text(
        metin.toUpperCase(),
        style: t.textTheme.labelSmall?.copyWith(
          color: t.colorScheme.onSurfaceVariant,
          letterSpacing: .8,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class BaglantiIsareti extends StatelessWidget {
  const BaglantiIsareti({required this.durum});
  final BaglantiDurumu durum;

  @override
  Widget build(BuildContext context) {
    final (renk, metin) = switch (durum) {
      BaglantiDurumu.bagli => (const Color(0xFF22C55E), tx('Bağlı')),
      BaglantiDurumu.baglaniyor => (const Color(0xFFF59E0B), tx('Bağlanıyor')),
      BaglantiDurumu.yetkisiz => (
        const Color(0xFFEF4444),
        tx('Anahtar yanlış'),
      ),
      BaglantiDurumu.kapali => (
        const Color(0xFF71717A),
        Dil.ingilizce ? 'Offline' : 'Kapalı',
      ),
    };
    final t = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      margin: const EdgeInsets.only(right: 4),
      decoration: BoxDecoration(
        color: renk.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: renk, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            metin,
            style: t.textTheme.labelSmall?.copyWith(
              color: renk,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Kenar çubuğunun altındaki kullanım sınırları: başlığa dokununca açılır /
/// kapanır (seçim kalıcı). Kapalıyken her ajanın en dolu sınırı başlıkta
/// tek satırda görünür.
class KotaPaneli extends StatefulWidget {
  const KotaPaneli({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<KotaPaneli> createState() => _KotaPaneliState();
}

class _KotaPaneliState extends State<KotaPaneli> {
  Calisma get calisma => widget.calisma;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final kotalar = calisma.guncelKotalar;
    final acik = calisma.ayarlar.kotaAcik;
    final ozet = [
      for (final a in kotaSirasi(kotalar))
        '${a == 'claude' ? 'Claude' : ajanAdi(a)} ${tx('%{n}', {'n': kotaYuzdesi(enDoluKota(kotalar, a)!)})}',
    ].join(' · ');
    final stil = t.textTheme.labelSmall?.copyWith(
      color: r.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 2, 6, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => calisma.ayarlar.kotaAcik = !acik),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        AnimatedRotation(
                          turns: acik ? 0 : -.25,
                          duration: const Duration(milliseconds: 150),
                          child: Icon(
                            Icons.expand_more_rounded,
                            size: 16,
                            color: r.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(tx('Kullanım sınırları'), style: stil),
                        if (!acik && ozet.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              ozet,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: stil?.copyWith(
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (acik && calisma.yetenek('kullanim'))
                IconButton(
                  tooltip: tx('Kullanım ayrıntıları'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => KullanimEkrani(calisma: calisma),
                    ),
                  ),
                  icon: const Icon(Icons.bar_chart_rounded),
                ),
              if (acik && calisma.yetenek('kota_oku'))
                IconButton(
                  tooltip: tx('Yenile'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  onPressed: calisma.kotaOkunuyor ? null : calisma.kotaYenile,
                  icon: const Icon(Icons.refresh_rounded),
                ),
            ],
          ),
          if (acik)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: KotaSinirlari(calisma: calisma),
            ),
        ],
      ),
    );
  }
}

/// Bütün sınırlar ve ne zaman okundukları: sol menü, üst çubuktaki panel ve
/// kullanım sayfası aynı listeyi gösterir.
class KotaSinirlari extends StatelessWidget {
  const KotaSinirlari({super.key, required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: calisma,
    builder: (context, _) {
      final t = Theme.of(context);
      final kotalar = calisma.guncelKotalar;
      final ajanlar = kotaSirasi(kotalar);
      // En eski okunan ajan: "güncel" sanılıp yanıltmasın.
      final okundu = ajanlar
          .map((a) => kotaOkundu(kotalar[a]))
          .where((z) => z > 0)
          .fold<num?>(null, (t, z) => t == null || z < t ? z : t);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final ajan in ajanlar)
            for (final p in kotalar[ajan]!.whereType<Map>())
              KotaSatiri(ajan: ajan, p: p),
          if (calisma.kotaOkunuyor || okundu != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                calisma.kotaOkunuyor
                    ? tx('Okunuyor…')
                    : tx('Okundu: {z}', {'z': goreliZaman(okundu)}),
                style: t.textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      );
    },
  );
}

class KotaSatiri extends StatelessWidget {
  const KotaSatiri({super.key, required this.ajan, required this.p});
  final String ajan;
  final Map p;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final kullanim = kotaYuzdesi(p);
    final sifir = p['sifirlanma'] as num?;
    String? kalan;
    if (sifir != null) {
      final d = DateTime.fromMillisecondsSinceEpoch(sifir.toInt() * 1000)
          .difference(DateTime.now());
      if (!d.isNegative) {
        kalan = d.inHours >= 24
            ? tx('{g} g {s} sa', {'g': d.inDays, 's': d.inHours % 24})
            : d.inHours >= 1
            ? tx('{s} sa {d} dk', {'s': d.inHours, 'd': d.inMinutes % 60})
            : tx('{d} dk', {'d': d.inMinutes});
      }
    }
    final stil = t.textTheme.labelSmall?.copyWith(color: r.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, right: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '${ajan == 'claude' ? 'Claude' : ajanAdi(ajan)} · ${p['ad']}',
                style: stil,
              ),
              const Spacer(),
              if (kalan != null)
                Text('$kalan · ', style: stil?.copyWith(fontSize: 10)),
              Text(tx('%{n}', {'n': kullanim}), style: stil),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: kullanim / 100,
              minHeight: 4,
              backgroundColor: r.surfaceContainerHighest,
              color: kullanim >= 90
                  ? r.error
                  : kullanim >= 70
                  ? const Color(0xFFF59E0B)
                  : r.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _TemaDugmesi extends StatelessWidget {
  const _TemaDugmesi({required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<ThemeModeSecimi>(
      showSelectedIcon: false,
      style: const ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      segments: [
        ButtonSegment(
          value: ThemeModeSecimi.acik,
          icon: const Icon(Icons.light_mode_outlined, size: 16),
          tooltip: tx('Açık'),
        ),
        ButtonSegment(
          value: ThemeModeSecimi.sistem,
          icon: const Icon(Icons.brightness_auto_outlined, size: 16),
          tooltip: tx('Sistem'),
        ),
        ButtonSegment(
          value: ThemeModeSecimi.koyu,
          icon: const Icon(Icons.dark_mode_outlined, size: 16),
          tooltip: tx('Koyu'),
        ),
      ],
      selected: {calisma.tema},
      onSelectionChanged: (s) => calisma.temaDegistir(s.first),
    );
  }
}

/// "↳ 2 alt ajan çalışıyor · Explore: Folio katman haritası"
String _altAjanSatiri(List altlar) {
  final ilk = (altlar.first as Map).cast<String, dynamic>();
  final ne = [
    if ((ilk['tur'] as String?)?.isNotEmpty == true) ilk['tur'],
    if ((ilk['aciklama'] as String?)?.isNotEmpty == true) ilk['aciklama'],
  ].join(': ');
  final sayi = altlar.length == 1
      ? tx('Alt ajan çalışıyor')
      : tx('{n} alt ajan çalışıyor', {'n': altlar.length});
  return '↳ $sayi${ne.isEmpty ? '' : ' · $ne'}';
}
