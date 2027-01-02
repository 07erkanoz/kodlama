import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../arayuz/ortak.dart';
import '../arayuz/kullanim.dart';
import '../arayuz/pencere.dart';
import '../arayuz/profil_secici.dart';
import '../arayuz/tema.dart';
import '../model/calisma.dart';
import '../servis/kopru_istemci.dart';
import 'calisma_alani.dart';
import 'is_panosu.dart';
import 'ayarlar_ekrani.dart';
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
    final ac = !_projeAcik(anahtar, calisiyor);
    // Elle açılan proje, içindeki iş bitince kapanmaz.
    ac ? _elleAcilan.add(anahtar) : _elleAcilan.remove(anahtar);
    ac ? _elleKapatilan.remove(anahtar) : _elleKapatilan.add(anahtar);
    setState(() {});
  }

  Future<void> _yenidenAdlandir(String anahtar, String ad) async {
    final ayarlar = calisma.ayarlar;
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
    if (yeni == null) return;
    final adlar = ayarlar.grupAdlari;
    if (yeni.trim().isEmpty) {
      adlar.remove(anahtar);
    } else {
      adlar[anahtar] = yeni.trim();
    }
    ayarlar.grupAdlari = adlar;
    // Pencere açıkken ekran katlanınca menü kapanmış olabilir.
    if (mounted) setState(() {});
  }

  Future<void> _grubuSil(String ad, List<_Satir> oturumlar) async {
    final c = calisma;
    final calisan = oturumlar.where((s) => _calisiyor(s.o)).length;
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
    await _dene(() async {
      for (final s in oturumlar) {
        await c.oturumSil(s.id, makine: s.makine);
      }
    });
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

  static bool _calisiyor(Map<String, dynamic> o) => o['durum'] == 'calisiyor';

  /// Bağlı olunan bütün makinelerin sohbetleri; ajanın açtığı alt oturumlar
  /// (araştırma vb.) ana sohbetinin içinde.
  List<_Satir> _satirlar() {
    final c = calisma;
    final sonuc = <_Satir>[];
    for (final (id, ad) in c.makineListesi) {
      final etkin = id == c.etkinMakine;
      final m = c.arkaMakineler[id];
      final bagli = (etkin ? c.baglanti : m?.baglanti) == BaglantiDurumu.bagli;
      final onaylar = {
        if (etkin)
          for (final x in c.istemci.acikOnaylar ?? const []) x['oturum'],
        if (!etkin)
          for (final e in (m?.onaylar ?? const {}).entries)
            if (e.value.isNotEmpty) e.key,
      };
      final liste = <_Satir>[
        for (final o in etkin ? c.oturumlar : m?.oturumlar ?? const [])
          if (o['asistan'] != true)
            _Satir(
              o,
              makine: id,
              makineAdi: etkin ? null : ad,
              bagli: bagli,
              onay: onaylar.contains(o['id']),
            ),
      ];
      final kimlik = {for (final s in liste) s.id: s};
      for (final s in liste) {
        final ana = kimlik[s.o['ana_oturum']];
        // Sabitlenen alt oturum üstte kendi satırıyla durur.
        if (ana != null &&
            ana != s &&
            !s.sabit &&
            ana.o['ana_oturum'] == null) {
          ana.alt.add(s);
        } else {
          sonuc.add(s);
        }
      }
    }
    return sonuc
      ..sort((a, b) => _sira(a.calisiyor, b.calisiyor, a.zaman, b.zaman));
  }

  /// Çalışan önce, sonra en son işlem yapılan.
  static int _sira(bool ac, bool bc, num az, num bz) =>
      ac != bc ? (ac ? -1 : 1) : bz.compareTo(az);

  /// Alt oturumu açık ana sohbetler (yalnız bu açılışta; varsayılan kapalı).
  static final _altAcik = <String>{};

  /// Adı değiştirilen sohbet ("makine|kimlik").
  String? _adlandirilan;

  Widget _sohbet(_Satir s, {required bool projede, double girinti = 0}) =>
      _SohbetSatiri(
        key: ValueKey(s.anahtar),
        satir: s,
        projede: projede,
        girinti: girinti,
        secili: (calisma.acilan ?? calisma.secili?.id) == s.id,
        adlandiriliyor: _adlandirilan == s.anahtar,
        duzenlenir: s.bagli && calisma.sohbetDuzenlenir(s.makine),
        ac: () {
          if (s.makine != calisma.etkinMakine || calisma.acilan != null) {
            calisma.makinedeAc(s.makine, s.o);
          } else {
            calisma.sec(s.o);
          }
          secildi?.call();
        },
        adlandir: () => setState(() => _adlandirilan = s.anahtar),
        adi: (ad) {
          setState(() => _adlandirilan = null);
          final yeni = ad?.trim() ?? '';
          if (yeni.isEmpty || yeni == s.o['baslik']) return;
          _dene(() => calisma.sohbetDuzenle(s.makine, s.id, baslik: yeni));
        },
        sabitle: () =>
            _dene(() => calisma.sohbetDuzenle(s.makine, s.id, sabit: !s.sabit)),
        sil: () => _sil(context, s),
      );

  /// Sohbet ve katlanmış alt oturumları.
  List<Widget> _sohbetler(_Satir s, {required bool projede, bool acik = true}) {
    final seciliId = calisma.secili?.id;
    final altAcik = _altAcik.contains(s.anahtar);
    final altSecili = s.alt.any((x) => x.id == seciliId);
    return [
      if (acik || s.id == seciliId || altSecili) _sohbet(s, projede: projede),
      if (s.alt.isNotEmpty && acik)
        _AltOturumSatiri(
          girinti: projede ? 46 : 40,
          sayi: s.alt.length,
          calisiyor: s.alt.any((x) => _calisiyor(x.o)),
          acik: altAcik,
          onTap: () => setState(() {
            if (!_altAcik.remove(s.anahtar)) _altAcik.add(s.anahtar);
          }),
        ),
      for (final x in s.alt)
        if ((acik && altAcik) || x.id == seciliId)
          _sohbet(x, projede: projede, girinti: 24),
    ];
  }

  Future<void> _dene(Future<void> Function() is_) async {
    final m = mounted ? ScaffoldMessenger.maybeOf(context) : null;
    try {
      await is_();
    } catch (e) {
      m?.showSnackBar(SnackBar(content: Text(tx('Yapılamadı: {e}', {'e': e}))));
    }
  }

  /// Projeler: çalışanlar kendiliğinden en üstte ve açık, ötekiler en son
  /// işlem yapılandan eskiye, kapalı.
  List<Widget> _projeler(List<_Satir> satirlar, {bool makinede = false}) {
    final gruplar = <String, _Grup>{};
    for (final s in satirlar) {
      final (klasor, ad) = _proje(s.o);
      // Anahtar makineyle başlar: iki makinede aynı adlı klasör ayrı gruptur.
      final anahtar = '${s.makine}|$klasor';
      (gruplar[anahtar] ??= _Grup(
        anahtar,
        calisma.ayarlar.grupAdlari[anahtar] ?? ad,
        klasor,
      )).satirlar.add(s);
    }
    final sirali = gruplar.values.toList()
      ..sort((a, b) => _sira(a.calisiyor, b.calisiyor, a.zaman, b.zaman));
    final calisan = [
      for (final g in sirali)
        if (g.calisiyor) g,
    ];
    final duran = [
      for (final g in sirali)
        if (!g.calisiyor) g,
    ];
    Iterable<Widget> ciz(_Grup g) {
      final acik = _projeAcik(g.anahtar, g.calisiyor);
      final ilk = g.satirlar.first;
      return [
        _ProjeBasligi(
          key: ValueKey('proje|${g.anahtar}'),
          ad: g.ad,
          ipucu: g.klasor,
          makine: makinede ? null : ilk.makineAdi,
          bagli: ilk.bagli || calisma.geciyor,
          sayi: g.satirlar.length,
          acik: acik,
          onTap: () => _projeAcKapa(g.anahtar, g.calisiyor),
          yeniOturum: () => _yeniOturum(ilk.o, ilk.makine),
          yenidenAdlandir: () => _yenidenAdlandir(g.anahtar, g.ad),
          // Alt oturum kendi projesiyle silinir: ana sohbeti başka projede
          // olsa da, ana sohbetin projesi silinirken o başka projedeyse de.
          sil: () => _grubuSil(g.ad, [
            for (final s in satirlar)
              if (s.makine == ilk.makine)
                for (final x in [...s.alt, s])
                  if (_proje(x.o).$1 == g.klasor) x,
          ]),
        ),
        for (final s in g.satirlar) ..._sohbetler(s, projede: true, acik: acik),
      ];
    }

    // Makinenin başlığı altında: ayrı başlık yok, çalışanlar yine en üstte.
    if (makinede) return [for (final g in sirali) ...ciz(g)];
    return [
      if (calisan.isNotEmpty) _Baslik(tx('Çalışıyor'), canli: true),
      for (final g in calisan) ...ciz(g),
      if (duran.isNotEmpty)
        _Baslik(calisan.isEmpty ? tx('Projeler') : tx('Diğer projeler')),
      for (final g in duran) ...ciz(g),
    ];
  }

  /// Birden çok makine varken: makine › proje › sohbet. Makinelerin sırası
  /// değişmez: öteki makinedeki sohbete dokununca liste yerinden oynamasın.
  List<Widget> _makineler(List<_Satir> satirlar) {
    final c = calisma;
    return [
      for (final (id, ad) in c.makineListesi)
        ...() {
          final etkin = id == c.etkinMakine;
          final m = c.arkaMakineler[id];
          final bunun = [
            for (final s in satirlar)
              if (s.makine == id) s,
          ];
          final bagli =
              c.geciyor ||
              (etkin ? c.baglanti : m?.baglanti) == BaglantiDurumu.bagli;
          final anahtar = 'm-kapali:$id';
          final acik = !c.ayarlar.acikGruplar.contains(anahtar);
          return [
            _MakineBasligi(
              key: ValueKey(anahtar),
              ad: ad,
              yerel: id == 'yerel',
              bagli: bagli,
              hata: etkin ? c.profilHatasi : m?.hata,
              calisiyor: bunun.any((s) => s.calisiyor),
              acik: acik,
              onTap: () {
                final l = c.ayarlar.acikGruplar;
                if (!l.remove(anahtar)) l.add(anahtar);
                c.ayarlar.acikGruplar = l;
                setState(() {});
              },
            ),
            if (acik && bunun.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(31, 0, 8, 6),
                child: Text(
                  bagli ? tx('Sohbet yok') : tx('Bağlanılıyor…'),
                  style: TextStyle(
                    fontSize: 12,
                    letterSpacing: 0,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (acik) ..._projeler(bunun, makinede: true),
          ];
        }(),
    ];
  }

  List<Widget> _tarihe(List<_Satir> satirlar) {
    final bugun = DateTime.now();
    final gunBasi =
        DateTime(bugun.year, bugun.month, bugun.day).millisecondsSinceEpoch /
        1000;
    List<Widget> bolum(
      String ad,
      bool Function(_Satir) al, {
      bool canli = false,
    }) {
      final l = [
        for (final s in satirlar)
          if (al(s)) s,
      ];
      return [
        if (l.isNotEmpty) _Baslik(ad, canli: canli),
        for (final s in l) ..._sohbetler(s, projede: false),
      ];
    }

    return [
      ...bolum(tx('Çalışıyor'), (s) => s.calisiyor, canli: true),
      ...bolum(tx('Bugün'), (s) => !s.calisiyor && s.zaman >= gunBasi),
      ...bolum(tx('Önceki'), (s) => !s.calisiyor && s.zaman < gunBasi),
    ];
  }

  /// Ulaşılamayan makineler: sohbetleri listede yoksa nedeni görünsün.
  List<Widget> _baglanmayanlar(BuildContext context) {
    final t = Theme.of(context);
    final c = calisma;
    return [
      for (final (id, ad) in c.makineListesi)
        if (id != c.etkinMakine &&
            !c.geciyor &&
            c.arkaMakineler[id]?.baglanti != BaglantiDurumu.bagli)
          Tooltip(
            message: c.arkaMakineler[id]?.hata ?? '',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 2),
              child: Row(
                children: [
                  Icon(
                    Icons.cloud_off_outlined,
                    size: 15,
                    color: t.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tx('{ad}: bağlanılıyor', {'ad': ad}),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        letterSpacing: 0,
                        color: t.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
    ];
  }

  void _sayfa(Widget Function() w) {
    final gezgin = Navigator.of(context);
    secildi?.call();
    gezgin.push(MaterialPageRoute(builder: (_) => w()));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return ListenableBuilder(
      listenable: calisma,
      builder: (context, _) {
        final c = calisma;
        final satirlar = _satirlar();
        final sabit = [
          for (final s in satirlar)
            if (s.sabit) s,
        ]..sort((a, b) => b.sabitZamani.compareTo(a.sabitZamani));
        final kalan = [
          for (final s in satirlar)
            if (!s.sabit) s,
        ];
        // Asistan sohbetleri kendi grubunda; projelerle karışmaz.
        final asistan = c.asistanOturumlari;
        final koyu = r.brightness == Brightness.dark;
        final cokMakine = c.makineListesi.length > 1;
        final bagli = c.baglanti == BaglantiDurumu.bagli;
        return Material(
          color: Zemin.of(context).kenar,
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
                    padding: const EdgeInsets.fromLTRB(14, 14, 10, 12),
                    child: Row(
                      children: [
                        Image.asset(
                          'assets/ikon/ikon.png',
                          width: 32,
                          height: 32,
                          filterQuality: FilterQuality.medium,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                uygulamaAdi,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                                        kategori: 'cihazlar',
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        if (bagli)
                          Tooltip(
                            message: tx('Bağlı'),
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: _Nokta(Color(0xFF22C55E)),
                            ),
                          )
                        else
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
                                if (c.ana.yerelVar)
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
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: bagli
                              ? () {
                                  c.baslangica();
                                  secildi?.call();
                                }
                              : null,
                          icon: const Icon(Icons.add_rounded, size: 19),
                          label: Text(
                            tx('Yeni oturum'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (c.yetenek('ara') || c.geciyor) ...[
                        const SizedBox(width: 6),
                        _Karo(
                          simge: Icons.search_rounded,
                          ipucu: tx('Oturumlarda ara'),
                          ac: () => _sayfa(() => OturumArama(calisma: c)),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    spacing: 6,
                    children: [
                      Expanded(
                        child: _Karo(
                          simge: Icons.storefront_outlined,
                          ad: tx('Mağaza'),
                          ipucu: tx('Araç mağazası'),
                          ac: () {
                            final b = Navigator.of(context).context;
                            secildi?.call();
                            magazaAc(b, c);
                          },
                        ),
                      ),
                      Expanded(
                        child: _Karo(
                          simge: Icons.view_kanban_outlined,
                          ad: tx('İş panosu'),
                          ipucu: tx('İş panosu'),
                          ac: () => _sayfa(() => IsPanosu(calisma: c)),
                        ),
                      ),
                      Expanded(
                        child: _Karo(
                          simge: Icons.smart_toy_outlined,
                          ad: tx('Ajanlar'),
                          ipucu: tx('Çalışma alanı: ajanları canlı izle'),
                          ac: () => _sayfa(() => CalismaAlani(calisma: c)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: satirlar.isEmpty && asistan.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              bagli
                                  ? tx('Henüz oturum yok.')
                                  : tx('Köprü bekleniyor…'),
                              style: t.textTheme.bodySmall?.copyWith(
                                color: r.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                          children: [
                            if (sabit.isNotEmpty) ...[
                              _Baslik(
                                tx('Sabitlenenler'),
                                simge: Icons.push_pin_rounded,
                              ),
                              for (final s in sabit)
                                ..._sohbetler(s, projede: false),
                              const SizedBox(height: 8),
                            ],
                            _GruplamaSecici(
                              projeye: c.ayarlar.projeyeGoreGrupla,
                              degisti: (v) => setState(
                                () => c.ayarlar.projeyeGoreGrupla = v,
                              ),
                            ),
                            const SizedBox(height: 4),
                            if (c.ayarlar.projeyeGoreGrupla && cokMakine)
                              ..._makineler(kalan)
                            else if (c.ayarlar.projeyeGoreGrupla)
                              ..._projeler(kalan)
                            else
                              ..._tarihe(kalan),
                            if (asistan.isNotEmpty) ...[
                              _Baslik(tx('Asistan')),
                              for (final o in asistan)
                                _sohbet(
                                  _Satir(o, makine: c.etkinMakine),
                                  projede: false,
                                ),
                            ],
                            if (!cokMakine || !c.ayarlar.projeyeGoreGrupla)
                              ..._baglanmayanlar(context),
                          ],
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: r.onSurface,
                              iconColor: r.onSurfaceVariant,
                            ),
                            onPressed: () =>
                                _sayfa(() => AyarlarEkrani(calisma: c)),
                            icon: const Icon(Icons.settings_outlined, size: 19),
                            label: Text(
                              tx('Ayarlar'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: koyu ? tx('Açık') : tx('Koyu'),
                        onPressed: () => c.temaDegistir(
                          koyu ? ThemeModeSecimi.acik : ThemeModeSecimi.koyu,
                        ),
                        icon: Icon(
                          koyu
                              ? Icons.dark_mode_outlined
                              : Icons.light_mode_outlined,
                          size: 19,
                        ),
                      ),
                      IconButton(
                        tooltip: tx('Yenile'),
                        onPressed: c.yenile,
                        icon: const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    ],
                  ),
                ),
                if (c.guncelKotalar.isNotEmpty)
                  KullanimOzeti(
                    calisma: c,
                    ac: () {
                      final b = Navigator.of(context).context;
                      secildi?.call();
                      kullanimAc(b, c);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _sil(BuildContext context, _Satir s) async {
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Oturum silinsin mi?')),
        content: Text(
          tx(
            '"{baslik}" listeden ve Atölye kaydından silinir. '
            'Klasördeki dosyalara dokunulmaz.',
            {'baslik': s.o['baslik']},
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
    if (evet == true) {
      await _dene(() => calisma.oturumSil(s.id, makine: s.makine));
    }
  }
}

/// Listedeki bir sohbet: kaydı, makinesi ve alt oturumları.
class _Satir {
  _Satir(
    this.o, {
    required this.makine,
    this.makineAdi,
    this.bagli = true,
    this.onay = false,
  });
  final Map<String, dynamic> o;
  final String makine;

  /// Bağlı köprüden başka bir makinedeyse adı.
  final String? makineAdi;
  final bool bagli, onay;
  final alt = <_Satir>[];

  String get id => o['id'] as String;
  String get anahtar => '$makine|$id';
  num get sabitZamani => o['sabit'] as num? ?? 0;
  bool get sabit => sabitZamani > 0;
  bool get calisiyor =>
      o['durum'] == 'calisiyor' || alt.any((x) => x.calisiyor);
  num get zaman => alt.fold(
    o['guncelleme'] as num? ?? 0,
    (t, x) => x.zaman > t ? x.zaman : t,
  );
}

class _Grup {
  _Grup(this.anahtar, this.ad, this.klasor);
  final String anahtar, ad, klasor;
  final satirlar = <_Satir>[];
  bool get calisiyor => satirlar.any((s) => s.calisiyor);
  num get zaman => satirlar.fold(0, (t, s) => s.zaman > t ? s.zaman : t);
}

class _Nokta extends StatelessWidget {
  const _Nokta(this.renk);
  final Color renk;

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      color: renk,
      shape: BoxShape.circle,
      boxShadow: [BoxShadow(color: renk.withValues(alpha: .5), blurRadius: 6)],
    ),
  );
}

/// Menünün üstündeki kutular: Mağaza, İş panosu, Ajanlar ve arama.
class _Karo extends StatelessWidget {
  const _Karo({
    required this.simge,
    required this.ipucu,
    required this.ac,
    this.ad,
  });
  final IconData simge;
  final String ipucu;
  final String? ad;
  final VoidCallback ac;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final koyu = r.brightness == Brightness.dark;
    return Tooltip(
      message: ipucu,
      waitDuration: const Duration(milliseconds: 600),
      child: Material(
        color: Colors.white.withValues(alpha: koyu ? .07 : .62),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: r.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: ac,
          child: ad == null
              ? SizedBox.square(
                  dimension: 42,
                  child: Icon(simge, size: 19, color: r.onSurfaceVariant),
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 2,
                  ),
                  child: Column(
                    children: [
                      Icon(simge, size: 19, color: r.primary),
                      const SizedBox(height: 4),
                      Text(
                        ad!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          letterSpacing: 0,
                          fontWeight: FontWeight.w500,
                          color: r.onSurface,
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

/// Sohbetleri projeye ya da tarihe göre sırala.
class _GruplamaSecici extends StatelessWidget {
  const _GruplamaSecici({required this.projeye, required this.degisti});
  final bool projeye;
  final ValueChanged<bool> degisti;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final koyu = r.brightness == Brightness.dark;
    Widget dugme(bool deger, String ad) {
      final secili = projeye == deger;
      return Expanded(
        child: Semantics(
          selected: secili,
          button: true,
          child: Material(
            color: !secili
                ? Colors.transparent
                : koyu
                ? Colors.white.withValues(alpha: .14)
                : Colors.white,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: secili ? null : () => degisti(deger),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  ad,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    letterSpacing: 0,
                    fontWeight: secili ? FontWeight.w600 : FontWeight.w400,
                    color: secili ? r.onSurface : r.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: r.onSurface.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [dugme(true, tx('Projeler')), dugme(false, tx('Tarih'))],
      ),
    );
  }
}

PopupMenuItem<String> _oge(
  String deger,
  IconData simge,
  String ad, [
  Color? renk,
]) => PopupMenuItem(
  value: deger,
  child: Row(
    children: [
      Icon(simge, size: 19, color: renk),
      const SizedBox(width: 12),
      Flexible(
        child: Text(
          ad,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: renk),
        ),
      ),
    ],
  ),
);

/// Bir sohbet: dokununca açılır; ⋮, uzun basma ya da sağ tık menüsü adını
/// değiştirir, üste sabitler, siler.
class _SohbetSatiri extends StatefulWidget {
  const _SohbetSatiri({
    super.key,
    required this.satir,
    required this.projede,
    required this.girinti,
    required this.secili,
    required this.adlandiriliyor,
    required this.duzenlenir,
    required this.ac,
    required this.adlandir,
    required this.adi,
    required this.sabitle,
    required this.sil,
  });
  final _Satir satir;

  /// Projesinin altında: proje ve makine adı yinelenmez.
  final bool projede;
  final double girinti;
  final bool secili, adlandiriliyor, duzenlenir;
  final VoidCallback ac, adlandir, sabitle, sil;
  final ValueChanged<String?> adi;

  @override
  State<_SohbetSatiri> createState() => _SohbetSatiriState();
}

class _SohbetSatiriState extends State<_SohbetSatiri> {
  final _menu = GlobalKey<PopupMenuButtonState<String>>();

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final s = w.satir;
    final o = s.o;
    final r = Theme.of(context).colorScheme;
    final koyu = r.brightness == Brightness.dark;
    final calisiyor = o['durum'] == 'calisiyor';
    final turuncu = koyu ? const Color(0xFFF59E0B) : const Color(0xFFB45309);
    TextStyle alt(Color renk) =>
        TextStyle(fontSize: 12, letterSpacing: 0, color: renk);
    Widget satir(String metin, Color renk) => Text(
      metin,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: alt(renk),
    );
    final son = o['son_metin'] as String? ?? '';
    final ana = o['ana_oturum'] != null && w.girinti == 0;
    return Padding(
      padding: EdgeInsets.only(
        left: (w.projede ? 6 : 0) + w.girinti,
        bottom: 2,
      ),
      child: Stack(
        children: [
          Material(
            color: w.secili
                ? r.primary.withValues(alpha: koyu ? .20 : .13)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: w.adlandiriliyor ? null : w.ac,
              onLongPress: () => _menu.currentState?.showButtonMenu(),
              onSecondaryTap: () => _menu.currentState?.showButtonMenu(),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 7, 2, 7),
                child: Row(
                  children: [
                    AjanRozeti(ajan: o['ajan'] as String, boyut: 26),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Tooltip(
                        // Farede beklerken ajanın son yanıtı.
                        message: son,
                        triggerMode: TooltipTriggerMode.manual,
                        waitDuration: const Duration(milliseconds: 700),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (w.adlandiriliyor)
                              _AdKutusu(
                                ad: o['baslik'] as String? ?? '',
                                bitti: w.adi,
                              )
                            else
                              Text(
                                o['baslik'] as String? ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  letterSpacing: 0,
                                  fontWeight: w.secili
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: r.onSurface,
                                ),
                              ),
                            // Bir ajanın açtığı, ana sohbeti listede olmayan
                            // yan oturum: nereden açıldığı.
                            if (ana)
                              satir(
                                tx('↳ {baslik} oturumundan', {
                                  'baslik':
                                      o['ana_baslik'] as String? ??
                                      tx('kapanmış bir oturum'),
                                }),
                                r.primary,
                              ),
                            // Ajanın şu an çalışan alt ajanları.
                            if ((o['alt_ajanlar'] as List?)?.isNotEmpty == true)
                              satir(
                                _altAjanSatiri(o['alt_ajanlar'] as List),
                                r.tertiary,
                              ),
                            const SizedBox(height: 1),
                            satir(
                              [
                                if (s.onay)
                                  tx('Onay bekliyor')
                                else if (calisiyor)
                                  tx('Çalışıyor'),
                                if (!w.projede) _proje(o).$2,
                                if (!w.projede) ?s.makineAdi,
                                goreliZaman(o['guncelleme'] as num?),
                              ].join(' · '),
                              s.onay
                                  ? turuncu
                                  : calisiyor
                                  ? r.primary
                                  : r.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (s.sabit)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(
                          Icons.push_pin_rounded,
                          size: 15,
                          color: r.primary,
                        ),
                      ),
                    SizedBox(
                      width: 32,
                      height: 36,
                      child: PopupMenuButton<String>(
                        key: _menu,
                        tooltip: tx('Sohbet menüsü'),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 18,
                          color: r.onSurfaceVariant.withValues(
                            alpha: w.secili ? 1 : .7,
                          ),
                        ),
                        onSelected: (v) => switch (v) {
                          'ad' => w.adlandir(),
                          'sabit' => w.sabitle(),
                          _ => w.sil(),
                        },
                        itemBuilder: (_) => [
                          if (w.duzenlenir) ...[
                            _oge(
                              'ad',
                              Icons.edit_outlined,
                              tx('Yeniden adlandır'),
                            ),
                            _oge(
                              'sabit',
                              Icons.push_pin_outlined,
                              s.sabit
                                  ? tx('Sabitlemeyi kaldır')
                                  : tx('Üste sabitle'),
                            ),
                          ],
                          _oge('sil', Icons.delete_outline, tx('Sil'), r.error),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (w.secili)
            Positioned(
              left: 0,
              top: 12,
              bottom: 12,
              child: Container(
                width: 3,
                decoration: BoxDecoration(
                  color: r.primary,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Satırın içinde ad değiştirme: Enter ya da dışarı dokunmak kaydeder, Esc vazgeçer.
class _AdKutusu extends StatefulWidget {
  const _AdKutusu({required this.ad, required this.bitti});
  final String ad;
  final ValueChanged<String?> bitti;

  @override
  State<_AdKutusu> createState() => _AdKutusuState();
}

class _AdKutusuState extends State<_AdKutusu> {
  late final _kutu = TextEditingController(text: widget.ad)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.ad.length);
  final _odak = FocusNode();
  bool _bitti = false, _odaklandi = false;

  @override
  void initState() {
    super.initState();
    _odak.addListener(() {
      if (_odak.hasFocus) {
        _odaklandi = true;
      } else if (_odaklandi) {
        _bitir(_kutu.text);
      }
    });
    // Menü kapanırken odağı eski yerine verir; kutu ondan sonra odaklanır.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _odak.requestFocus();
    });
  }

  void _bitir(String? ad) {
    if (_bitti || !mounted) return;
    _bitti = true;
    widget.bitti(ad);
  }

  @override
  void dispose() {
    _kutu.dispose();
    _odak.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final kenar = OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: r.primary, width: 1.4),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => _bitir(null),
      },
      child: TextField(
        controller: _kutu,
        focusNode: _odak,
        maxLength: 80,
        textInputAction: TextInputAction.done,
        style: TextStyle(fontSize: 14, letterSpacing: 0, color: r.onSurface),
        decoration: InputDecoration(
          isDense: true,
          counterText: '',
          filled: true,
          fillColor: r.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 6,
            vertical: 6,
          ),
          border: kenar,
          enabledBorder: kenar,
          focusedBorder: kenar,
        ),
        onSubmitted: _bitir,
        onTapOutside: (_) => _bitir(_kutu.text),
      ),
    );
  }
}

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

/// Proje başlığı: dokununca açılır/kapanır; uzun basma ya da sağ tık menüsü
/// projede yeni oturum açar, adını değiştirir, sohbetlerini siler.
class _ProjeBasligi extends StatefulWidget {
  const _ProjeBasligi({
    super.key,
    required this.ad,
    required this.ipucu,
    required this.makine,
    required this.bagli,
    required this.sayi,
    required this.acik,
    required this.onTap,
    required this.yeniOturum,
    required this.yenidenAdlandir,
    required this.sil,
  });
  final String ad, ipucu;
  final String? makine;
  final int sayi;
  final bool bagli, acik;
  final VoidCallback onTap, yeniOturum, yenidenAdlandir, sil;

  @override
  State<_ProjeBasligi> createState() => _ProjeBasligiState();
}

class _ProjeBasligiState extends State<_ProjeBasligi> {
  Future<void> _menu(Offset yer) async {
    final w = widget;
    final ust = Overlay.of(context).context.findRenderObject() as RenderBox;
    final n = ust.globalToLocal(yer);
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        n.dx,
        n.dy,
        ust.size.width - n.dx,
        ust.size.height - n.dy,
      ),
      items: [
        _oge('yeni', Icons.add_rounded, tx('Bu projede yeni oturum')),
        _oge('ad', Icons.edit_outlined, tx('Yeniden adlandır')),
        _oge(
          'sil',
          Icons.delete_outline,
          tx('Sohbetleri sil'),
          Theme.of(context).colorScheme.error,
        ),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'yeni':
        w.yeniOturum();
      case 'ad':
        w.yenidenAdlandir();
      case 'sil':
        w.sil();
    }
  }

  Offset _yer = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final r = Theme.of(context).colorScheme;
    return Opacity(
      opacity: w.bagli ? 1 : .6,
      child: Tooltip(
        message: w.ipucu,
        triggerMode: TooltipTriggerMode.manual,
        waitDuration: const Duration(milliseconds: 600),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: w.onTap,
          onTapDown: (d) => _yer = d.globalPosition,
          onLongPress: () => _menu(_yer),
          onSecondaryTapDown: (d) => _yer = d.globalPosition,
          onSecondaryTap: () => _menu(_yer),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 6, 7),
            child: Row(
              children: [
                Icon(
                  w.acik ? Icons.folder_open_rounded : Icons.folder_rounded,
                  size: 17,
                  color: w.acik ? r.primary : r.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          w.ad,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            letterSpacing: 0,
                            fontWeight: FontWeight.w600,
                            color: r.onSurface,
                          ),
                        ),
                      ),
                      if (w.makine case final m?) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              color: r.onSurface.withValues(alpha: .08),
                            ),
                            child: Text(
                              m,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                letterSpacing: 0,
                                color: r.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${w.sayi}',
                  style: TextStyle(
                    fontSize: 12,
                    letterSpacing: 0,
                    color: r.onSurfaceVariant,
                  ),
                ),
                Icon(
                  w.acik
                      ? Icons.expand_more_rounded
                      : Icons.chevron_right_rounded,
                  size: 18,
                  color: r.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Makine başlığı: dokununca projeleri açılır, kapanır (kalıcı).
class _MakineBasligi extends StatelessWidget {
  const _MakineBasligi({
    super.key,
    required this.ad,
    required this.yerel,
    required this.bagli,
    required this.hata,
    required this.calisiyor,
    required this.acik,
    required this.onTap,
  });
  final String ad;
  final bool yerel, bagli, calisiyor, acik;
  final String? hata;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final renk = bagli ? r.onSurface : r.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Tooltip(
        message: bagli
            ? tx('{ad}: bağlı', {'ad': ad})
            : hata ?? tx('{ad}: bağlanılıyor', {'ad': ad}),
        waitDuration: const Duration(milliseconds: 600),
        child: Material(
          color: r.onSurface.withValues(alpha: .06),
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 7, 6, 7),
              child: Row(
                children: [
                  Icon(
                    !bagli
                        ? Icons.cloud_off_outlined
                        : yerel && Platform.isAndroid
                        ? Icons.smartphone_rounded
                        : Icons.computer_rounded,
                    size: 17,
                    color: renk,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      ad,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        letterSpacing: 0,
                        fontWeight: FontWeight.w700,
                        color: renk,
                      ),
                    ),
                  ),
                  if (calisiyor) ...[
                    const SizedBox(width: 8),
                    _Nokta(r.primary),
                  ],
                  const SizedBox(width: 6),
                  Icon(
                    acik
                        ? Icons.expand_more_rounded
                        : Icons.chevron_right_rounded,
                    size: 18,
                    color: r.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Baslik extends StatelessWidget {
  const _Baslik(this.metin, {this.canli = false, this.simge});
  final String metin;
  final bool canli;
  final IconData? simge;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
      child: Row(
        children: [
          if (canli) ...[_Nokta(r.primary), const SizedBox(width: 7)],
          if (simge != null) ...[
            Icon(simge, size: 13, color: r.onSurfaceVariant),
            const SizedBox(width: 5),
          ],
          Expanded(
            child: Text(
              metin,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 0,
                fontWeight: FontWeight.w600,
                color: canli ? r.primary : r.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class BaglantiIsareti extends StatelessWidget {
  const BaglantiIsareti({required this.durum, this.dar = false});
  final BaglantiDurumu durum;

  /// Yer azsa bağlıyken yalnız yeşil nokta; sorun varsa yazı yine görünür.
  final bool dar;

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
    if (dar) {
      // Yazıya yer kalmayınca nokta; yazısı üstüne gelince okunur.
      return Tooltip(
        message: metin,
        child: LayoutBuilder(
          builder: (context, yer) =>
              durum == BaglantiDurumu.bagli || yer.maxWidth < 90
              ? Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: renk,
                    shape: BoxShape.circle,
                  ),
                )
              : _rozet(t, renk, metin),
        ),
      );
    }
    return _rozet(t, renk, metin);
  }

  Widget _rozet(ThemeData t, Color renk, String metin) {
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
          Flexible(
            child: Text(
              metin,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.textTheme.labelSmall?.copyWith(
                color: renk,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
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
