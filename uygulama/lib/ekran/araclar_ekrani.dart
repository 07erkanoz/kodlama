import 'package:flutter/material.dart';

import '../arayuz/ayar_parcalari.dart';
import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/arac_magazasi.dart';
import '../model/calisma.dart';

typedef _KendiAraci = ({
  String ad,
  String? url,
  List<String>? komut,
  Map<String, String> ortam,
  Map<String, String> basliklar,
  List<String> ajanlar,
});

/// Ayarlar › Araçlar: ajanlara yeni yetenek veren hazır araçlar (MCP). Bir
/// dokunuşla kurulu bütün ajanlara eklenir; hesap istiyorsa tarayıcı açılır.
class AraclarEkrani extends StatefulWidget {
  const AraclarEkrani({
    super.key,
    required this.calisma,
    @visibleForTesting this.magaza,
  });
  final Calisma calisma;
  final AracMagazasi? magaza;

  @override
  State<AraclarEkrani> createState() => _AraclarEkraniState();
}

class _AraclarEkraniState extends State<AraclarEkrani>
    with WidgetsBindingObserver {
  late final m = widget.magaza ?? AracMagazasi(widget.calisma);
  final _ara = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    m
      ..hazirOldu = _hazir
      ..eklenemedi = _bildir
      ..yukle();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    m.dispose();
    _ara.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Tarayıcıdan dönüldü; arada bağlantı koptuysa son durum köprüden alınır.
    if (state == AppLifecycleState.resumed && m.isler.isNotEmpty) m.yukle();
  }

  /// Türlerin yanındaki "Ücretsiz" süzgeci.
  static const _bedava = 'ucretsiz';

  /// Seçili tür; null ise hepsi, her türden birkaç araçla.
  String? _tur;

  /// Ekli [a] (yoksa süren ekleme) mağazadaki araçsa o; kullanıcının aynı adı
  /// verdiği kendi aracıysa null.
  HazirArac? _hazirArac(String ad, EkliArac? a) {
    final h = _hazirlar[ad];
    if (h == null) return null;
    return (a == null ? m.isler[ad]?.hazir ?? false : h.ayni(a)) ? h : null;
  }

  var _hazirlar = const <String, HazirArac>{};

  void _bildir(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  void _hazir(String ad, {required bool hazir}) => _bildir(
    tx('{ad} hazır. Yeni sohbetlerde kullanılır.', {
      'ad': (hazir ? _hazirlar[ad]?.baslik : null) ?? ad,
    }),
  );

  Future<void> _dene(Future<void> Function() is_) async {
    try {
      await is_();
    } catch (e) {
      _bildir(tx('Olmadı: {e}', {'e': e}));
    }
  }

  Future<void> _kaldir(EkliArac a) async {
    final ad = _hazirArac(a.ad, a)?.baslik ?? a.ad;
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('{ad} kaldırılsın mı?', {'ad': ad})),
        content: Text(
          tx('Ajanlardan kaldırılır; istersen yeniden ekleyebilirsin.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tx('Kaldır')),
          ),
        ],
      ),
    );
    if (evet == true) await _dene(() => m.sil(a));
  }

  Future<void> _kendiAraci() async {
    final y = await showDialog<_KendiAraci>(
      context: context,
      builder: (_) => _EklePenceresi(ajanlar: m.ajanlar),
    );
    if (y == null) return;
    // Sonucu "Araçların"da görünsün.
    _turSec(null);
    await m.ekle(
      y.ad,
      url: y.url,
      komut: y.komut,
      ortam: y.ortam,
      basliklar: y.basliklar,
      ajanlar: y.ajanlar,
    );
  }

  Future<void> _adresYapistir(String ad) async {
    final k = TextEditingController();
    final adres = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Dönüş adresini yapıştır')),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: k,
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: 'http://localhost:…',
              helperText: tx(
                'Hesabını onayladıktan sonra açılmayan sayfanın adres '
                'çubuğundaki yazı.',
              ),
              helperMaxLines: 3,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, k.text),
            child: Text(tx('Tamam')),
          ),
        ],
      ),
    );
    if (adres != null && adres.trim().isNotEmpty) {
      await _dene(() => m.donusVer(ad, adres));
    }
  }

  bool _uyar(String a, [String b = '', String c = '']) {
    String duz(String x) =>
        x.replaceAll('İ', 'i').toLowerCase().replaceAll(RegExp(r'[\s.\-]'), '');
    final s = duz(_ara.text);
    return s.isEmpty || [a, b, c].any((x) => duz(x).contains(s));
  }

  // ---------------------------------------------------------------- satırlar

  Widget _satir({
    required String harf,
    required Color renk,
    required String baslik,
    required String aciklama,
    required Widget sag,
    List<Widget> alt = const [],
    AracUcreti? ucret,
  }) {
    final r = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: renk,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              harf,
              textScaler: TextScaler.noScaling,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                letterSpacing: 0,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      baslik,
                      style: const TextStyle(
                        fontSize: 14.5,
                        letterSpacing: 0,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (ucret != null) _ucretEtiketi(ucret),
                  ],
                ),
                Text(
                  aciklama,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    letterSpacing: 0,
                    color: r.onSurfaceVariant,
                  ),
                ),
                ...alt,
              ],
            ),
          ),
          const SizedBox(width: 8),
          sag,
        ],
      ),
    );
  }

  Widget _ucretEtiketi(AracUcreti u) {
    final r = Theme.of(context).colorScheme;
    final koyu = r.brightness == Brightness.dark;
    final yesil = koyu ? const Color(0xFF6EE7A8) : const Color(0xFF12703F);
    final (yazi, renk) = switch (u) {
      AracUcreti.ucretsiz => (tx('Ücretsiz'), yesil),
      AracUcreti.plan => (tx('Ücretsiz planı var'), yesil),
      AracUcreti.komisyon => (tx('Satıştan komisyon'), r.onSurfaceVariant),
      AracUcreti.ucretli => (tx('Ücretli'), r.onSurfaceVariant),
    };
    // Tam ücretsiz olan dolu, ötekiler yalnız çerçeveli.
    final dolu = u == AracUcreti.ucretsiz;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: dolu ? renk.withValues(alpha: .16) : null,
        border: Border.all(color: renk.withValues(alpha: dolu ? 0 : .4)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        yazi,
        style: TextStyle(
          fontSize: 11,
          letterSpacing: 0,
          fontWeight: FontWeight.w600,
          color: renk,
        ),
      ),
    );
  }

  Widget _hal(IconData simge, String yazi, Color renk, {VoidCallback? yap}) {
    final satir = Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(simge, size: 14, color: renk),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              yazi,
              style: TextStyle(fontSize: 12, letterSpacing: 0, color: renk),
            ),
          ),
        ],
      ),
    );
    return yap == null ? satir : InkWell(onTap: yap, child: satir);
  }

  Widget _dugme(String yazi, VoidCallback? yap, {bool sade = false}) {
    final r = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: yap,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        backgroundColor: sade ? null : r.primaryContainer,
        foregroundColor: sade ? r.onSurfaceVariant : r.onPrimaryContainer,
        textStyle: const TextStyle(
          fontSize: 13,
          letterSpacing: 0,
          fontWeight: FontWeight.w600,
        ),
      ),
      child: Text(yazi),
    );
  }

  String _ajanAdlari(Iterable<String> a) =>
      a.length > 2 && m.ajanlar.every(a.contains)
      ? tx('bütün ajanlar')
      : a.map(ajanKisaAdi).join(', ');

  /// Yeni araçları eski köprü tanımaz.
  bool _eklenir(HazirArac h) =>
      !h.yeniKopru || widget.calisma.yetenek('oyun_araclari');

  Widget _hazirSatiri(HazirArac h) => _satir(
    harf: h.harf,
    renk: Color(h.renk),
    baslik: h.baslik,
    aciklama: h.aciklama,
    ucret: h.ucret,
    alt: [
      if (m.isler[h.ad]?.hata case final e?)
        _hal(
          Icons.error_outline_rounded,
          e,
          Theme.of(context).colorScheme.error,
        )
      else if (!_eklenir(h))
        _hal(
          Icons.system_update_rounded,
          tx('Köprüyü güncelleyince kullanılabilir.'),
          Theme.of(context).colorScheme.onSurfaceVariant,
        ),
    ],
    sag: _dugme(
      tx('Ekle'),
      m.ajanlar.isEmpty || !_eklenir(h)
          ? null
          : () => m.ekle(
              h.ad,
              url: h.url,
              komut: h.komut,
              belge: h.belge,
              hazir: true,
            ),
    ),
  );

  /// Süren ya da başarısız iş bu kaydın mı, aynı adı taşıyan başka aracın mı?
  bool _isiMi(AracIsi i, EkliArac a) => i.ad == a.ad && i.imza == a.imza;

  Widget _ekliSatiri(String ad, EkliArac? a) {
    final r = Theme.of(context).colorScheme;
    final h = _hazirArac(ad, a);
    final is_ = m.isler[ad];
    final i = a == null || (is_ != null && _isiMi(is_, a)) ? is_ : null;
    final alt = <Widget>[];
    Widget? sag;
    if (i != null && i.suruyor) {
      sag = _dugme(tx('Vazgeç'), () => _dene(() => m.vazgec(ad)), sade: true);
      if (i.durum == 'giris') {
        // Antigravity, OpenCode ve Gemini tek girişi paylaşır: "agy,gemini"
        final kacinci = i.toplam > 1 && i.ajan != null
            ? ' (${i.ajan!.split(',').map(ajanKisaAdi).join(', ')} '
                  '${i.adim}/${i.toplam})'
            : '';
        alt.add(
          _hal(
            Icons.open_in_browser_rounded,
            '${tx('Tarayıcıda hesabına gir…')}$kacinci',
            r.primary,
            yap: () => _dene(() => m.girisiAc(ad)),
          ),
        );
        if (m.yapistirilabilir) {
          alt.add(
            _hal(
              Icons.content_paste_rounded,
              tx('Sayfa açılmadı mı? Adresini yapıştır'),
              r.onSurfaceVariant,
              yap: () => _adresYapistir(ad),
            ),
          );
        }
      } else {
        alt.add(
          _hal(
            Icons.hourglass_top_rounded,
            i.durum == 'sirada'
                ? tx('Sırada: önce açık girişi bitir.')
                : tx('Ekleniyor…'),
            r.primary,
          ),
        );
      }
    } else {
      if (a != null) {
        List<String> su(String d) => [
          for (final e in a.ajanlar.entries)
            if (e.value == d) e.key,
        ];
        final hazir = su('hazir'), giris = su('giris'), hata = su('hata');
        if (hazir.isNotEmpty) {
          alt.add(
            _hal(
              Icons.check_rounded,
              tx('Hazır · {ajanlar}', {'ajanlar': _ajanAdlari(hazir)}),
              r.tertiary,
            ),
          );
        }
        if (giris.isNotEmpty) {
          alt.add(
            _hal(
              Icons.account_circle_outlined,
              tx('Hesap istiyor · {ajanlar}', {'ajanlar': _ajanAdlari(giris)}),
              r.primary,
            ),
          );
          sag = _dugme(tx('Gir'), () => m.tamamla(a, giris, h));
        }
        if (hata.isNotEmpty) {
          alt.add(
            _hal(
              Icons.cloud_off_rounded,
              tx('Ulaşılamadı · {ajanlar}', {'ajanlar': _ajanAdlari(hata)}),
              r.error,
            ),
          );
        }
        final kapali = su('kapali');
        if (kapali.isNotEmpty) {
          alt.add(
            _hal(
              Icons.pause_circle_outline_rounded,
              tx('Kapalı · {ajanlar}', {'ajanlar': _ajanAdlari(kapali)}),
              r.onSurfaceVariant,
            ),
          );
        }
        if (su('bilinmiyor').isNotEmpty) {
          alt.add(
            _hal(
              Icons.more_horiz_rounded,
              tx('Denetleniyor…'),
              r.onSurfaceVariant,
            ),
          );
        }
      }
      if (i?.hata case final e?) {
        alt.add(_hal(Icons.error_outline_rounded, e, r.error));
      }
    }
    final eksik = a == null ? const <String>[] : m.eksikAjanlar(a);
    // Yalnız eklenirken seçilmiş ajanlar: ötekiler ⋮ menüsünden eklenir.
    final olmayan = [...?i?.olmayan.where(eksik.contains)];
    if (a != null && olmayan.isNotEmpty) {
      sag ??= _dugme(tx('Yeniden dene'), () => m.tamamla(a, olmayan, h));
    }
    final menu = a == null || (i?.suruyor ?? false)
        ? null
        : PopupMenuButton<String>(
            icon: Icon(
              Icons.more_vert_rounded,
              size: 20,
              color: r.onSurfaceVariant,
            ),
            onSelected: (s) => s == 'sil' ? _kaldir(a) : m.tamamla(a, eksik, h),
            itemBuilder: (_) => [
              if (eksik.isNotEmpty)
                PopupMenuItem(
                  value: 'ekle',
                  child: Text(
                    tx('Şuna da ekle: {ajanlar}', {
                      'ajanlar': _ajanAdlari(eksik),
                    }),
                  ),
                ),
              PopupMenuItem(value: 'sil', child: Text(tx('Kaldır'))),
            ],
          );
    return _satir(
      harf: h?.harf ?? ad[0].toUpperCase(),
      renk: Color(h?.renk ?? 0xFF52525B),
      baslik: h?.baslik ?? ad,
      aciklama: h?.aciklama ?? a?.url ?? a?.komut.join(' ') ?? '',
      alt: alt,
      sag: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?sag,
          ?menu,
          // Kendi aracı eklenemedi: nedeni okunana dek durur.
          if (a == null && !(i?.suruyor ?? false))
            _dugme(tx('Kapat'), () => _dene(() => m.vazgec(ad)), sade: true),
        ],
      ),
    );
  }

  Widget _grup(String baslik, List<Widget> satirlar) {
    final r = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 15, 2, 6),
          child: Text(
            baslik,
            style: TextStyle(
              fontSize: 12.5,
              letterSpacing: 0,
              fontWeight: FontWeight.w600,
              color: r.onSurfaceVariant,
            ),
          ),
        ),
        Material(
          color: r.surfaceContainerLow,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: r.outlineVariant),
          ),
          child: Column(
            children: [
              for (final (i, s) in satirlar.indexed) ...[
                if (i > 0) const Divider(height: 1, thickness: 1),
                s,
              ],
            ],
          ),
        ),
      ],
    );
  }

  void _turSec(String? t) => setState(() {
    _tur = t;
    _ara.clear();
  });

  Widget _dahasi(String tur, int n) => InkWell(
    onTap: () => _turSec(tur),
    child: SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Text(
          tx('{n} araç daha', {'n': n}),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            letterSpacing: 0,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    ),
  );

  Widget _turSecici(List<(String, String)> turler, String? tur, bool genis) {
    final l = [
      for (final (t, ad) in [
        (null, tx('Tümü')),
        (_bedava, tx('Ücretsiz')),
        ...turler,
      ])
        ChoiceChip(
          label: Text(ad),
          labelStyle: const TextStyle(fontSize: 13, letterSpacing: 0),
          showCheckmark: false,
          selectedColor: Theme.of(context).colorScheme.primaryContainer,
          visualDensity: VisualDensity.compact,
          selected: tur == t,
          onSelected: (_) => _turSec(t),
        ),
    ];
    return genis
        ? Wrap(spacing: 8, runSpacing: 4, children: l)
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: 8, children: l),
          );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tx('Araç mağazası'))),
    body: ListenableBuilder(
      listenable: Listenable.merge([m, _ara, widget.calisma]),
      builder: (context, _) => _govde(context),
    ),
  );

  Widget _govde(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final araclar = m.araclar;
    if (araclar == null) {
      return Center(
        child: m.hata == null
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(tx('Liste alınamadı: {e}', {'e': m.hata})),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: m.yukle,
                      child: Text(tx('Yeniden dene')),
                    ),
                  ],
                ),
              ),
      );
    }
    final hazir = hazirAraclar;
    _hazirlar = {for (final h in hazir) h.ad: h};
    final turler = aracTurleri;
    final araniyor = _ara.text.trim().isNotEmpty;
    // Arama bütün türlerde yapılır.
    final tur = araniyor ? null : _tur;
    final ekli = {for (final a in araclar) a.ad};
    // Süren ya da başarısız eklemeler de "Araçların"da görünür; eklenemeyen
    // hazır araç ise (adı başka araçta değilse) kendi grubunda nedeniyle durur.
    final satirlar = <(String, EkliArac?)>[
      for (final a in araclar) (a.ad, a),
      for (final i in m.isler.values)
        if (!araclar.any((a) => _isiMi(i, a)) &&
            (i.suruyor ||
                ekli.contains(i.ad) ||
                _hazirArac(i.ad, null) == null))
          (i.ad, null),
    ];
    final adlar = {for (final (ad, _) in satirlar) ad};
    // Eklenmeden önce ve sonra aynı yazıyla bulunur.
    final turAdi = {for (final (t, ad) in turler) t: ad};
    bool uyar(HazirArac h) =>
        _uyar('${h.baslik} ${h.ad}', h.aciklama, turAdi[h.tur] ?? '');
    final oneri = tur == null && !araniyor;
    final onerilen = [
      if (oneri)
        for (final ad in onerilenler)
          if (!adlar.contains(ad)) _hazirSatiri(_hazirlar[ad]!),
    ];
    List<Widget> kalan((String, String) t) {
      final l = [
        for (final h in hazir)
          if (h.tur == t.$1 &&
              (tur != _bedava || h.bedava) &&
              !adlar.contains(h.ad) &&
              !(oneri && onerilenler.contains(h.ad)) &&
              uyar(h))
            h,
      ];
      // Tek araç için "1 araç daha" yerine kendisi.
      final n = oneri && l.length > 4 ? 3 : l.length;
      return [
        for (final (i, h) in l.indexed)
          // Eklenemeyen, nedeni görünsün diye "N araç daha"nın ardında kalmaz.
          if (i < n || m.isler.containsKey(h.ad)) _hazirSatiri(h),
        if (l.skip(n).where((h) => !m.isler.containsKey(h.ad)).length
            case final k when k > 0)
          _dahasi(t.$1, k),
      ];
    }

    final senin = [
      for (final (ad, a) in satirlar)
        if (_hazirArac(ad, a) case final h
            when (tur == null ||
                    h?.tur == tur ||
                    tur == _bedava && h?.bedava == true) &&
                (h == null ? _uyar(ad, a?.url ?? '') : uyar(h)))
          _ekliSatiri(ad, a),
    ];
    final giriste = m.isler.values.any((i) => i.durum == 'giris');
    final cift = m.isler.values.any((i) => i.toplam > 1);
    final not = TextStyle(
      fontSize: 12.5,
      letterSpacing: 0,
      color: r.onSurfaceVariant,
    );
    return LayoutBuilder(
      builder: (context, k) {
        final genis = k.maxWidth >= 700;
        // Genişte tek kalan öneri sona, yarım sütuna iner.
        final sonda = genis && onerilen.length == 1;
        final gruplar = [
          if (!genis && onerilen.isNotEmpty) _grup(tx('Önerilen'), onerilen),
          for (final t in turler)
            if (tur == null || tur == _bedava || tur == t.$1)
              if (kalan(t) case final l when l.isNotEmpty) _grup(t.$2, l),
          if (sonda) _grup(tx('Önerilen'), onerilen),
        ];
        return RefreshIndicator(
          onRefresh: m.yukle,
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              (k.maxWidth - 1100).clamp(28, double.infinity) / 2,
              14,
              (k.maxWidth - 1100).clamp(28, double.infinity) / 2,
              14 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              SizedBox(
                height: 44,
                child: TextField(
                  controller: _ara,
                  style: const TextStyle(fontSize: 14.5, letterSpacing: 0),
                  decoration: InputDecoration(
                    hintText: tx('Araç ara'),
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    filled: true,
                    fillColor: r.surfaceContainer,
                    contentPadding: EdgeInsets.zero,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _turSecici(turler, tur, genis),
              if (oneri && m.ajanlar.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TanitimKarti(
                    simge: Icons.extension_outlined,
                    acik: araclar.isEmpty,
                    baslik: tx('Ajanlarına yeni beceriler ekle'),
                    metin: tx(
                      'Her araç bir eklentidir (MCP). Ekleyince ajanların onu '
                      'sohbette kendisi kullanır. Eklenen yer: {m}.',
                      {'m': widget.calisma.kopruEtiketi},
                    ),
                    adimlar: [
                      (
                        tx('Ekle\'ye bas'),
                        tx('Araç kurulu bütün ajanlarına birden eklenir.'),
                      ),
                      (
                        tx('Gerekirse hesabına gir'),
                        tx(
                          'Giriş sayfası kendiliğinden açılır; anahtar '
                          'kopyalamazsın.',
                        ),
                      ),
                      (
                        tx('Sohbette iste'),
                        tx(
                          'Örnek: "Poly Haven\'dan ahşap doku bul, projeye '
                          'ekle."',
                        ),
                      ),
                    ],
                  ),
                ),
              if (m.ajanlar.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Text(
                    tx('Araç eklemek için önce bir ajan kur.'),
                    style: not,
                  ),
                ),
              if (m.hata case final e?)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Text(e, style: not.copyWith(color: r.error)),
                ),
              if (senin.isNotEmpty) _grup(tx('Araçların'), senin),
              if (giriste)
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 12, 2, 0),
                  child: Text(
                    [
                      tx(
                        'Giriş sayfası kendiliğinden açılır. Hesabını '
                        'onaylayınca Atölye\'ye dönersin; kod ya da adres '
                        'yapıştırmazsın.',
                      ),
                      if (cift)
                        tx(
                          'Claude ve Codex kendi onayını ister; öteki '
                          'ajanlara tek onay yeter.',
                        ),
                    ].join(' '),
                    style: not,
                  ),
                ),
              if (genis && onerilen.length > 1) _grup(tx('Önerilen'), onerilen),
              if (araniyor && senin.isEmpty && gruplar.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 16, 2, 4),
                  child: Text(
                    tx(
                      'Bu adla araç yok. Kendi aracını aşağıdan ekleyebilirsin.',
                    ),
                    style: not,
                  ),
                ),
              if (!genis || tur != null && tur != _bedava)
                ...gruplar
              else
                for (var i = 0; i < gruplar.length; i += 2)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: gruplar[i]),
                      const SizedBox(width: 18),
                      Expanded(
                        child: i + 1 < gruplar.length
                            ? gruplar[i + 1]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
              const SizedBox(height: 9),
              if (m.ajanlar.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _kendiAraci,
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: Text(tx('Kendi aracını ekle')),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// `npx -y "a b" c` → [npx, -y, a b, c]
List<String> komutuBol(String s) {
  final out = <String>[];
  final b = StringBuffer();
  String? tirnak;
  var var_ = false;
  for (final ch in s.runes.map(String.fromCharCode)) {
    if (tirnak != null) {
      if (ch == tirnak) {
        tirnak = null;
      } else {
        b.write(ch);
      }
    } else if (ch == '"' || ch == "'") {
      tirnak = ch;
      var_ = true;
    } else if (ch.trim().isEmpty) {
      if (var_ || b.isNotEmpty) out.add(b.toString());
      b.clear();
      var_ = false;
    } else {
      b.write(ch);
    }
  }
  if (var_ || b.isNotEmpty) out.add(b.toString());
  return out;
}

/// `ANAHTAR=değer` satırları (ortam) ya da `Ad: değer` (başlık).
Map<String, String> satirlariAyir(String s, String ayirici) => {
  for (final satir in s.split('\n'))
    if (satir.contains(ayirici))
      satir.substring(0, satir.indexOf(ayirici)).trim(): satir
          .substring(satir.indexOf(ayirici) + ayirici.length)
          .trim(),
};

class _EklePenceresi extends StatefulWidget {
  const _EklePenceresi({required this.ajanlar});
  final List<String> ajanlar;

  @override
  State<_EklePenceresi> createState() => _EklePenceresiState();
}

class _EklePenceresiState extends State<_EklePenceresi> {
  final _ad = TextEditingController();
  final _komut = TextEditingController();
  final _url = TextEditingController();
  final _ortam = TextEditingController();
  final _baslik = TextEditingController();
  late final _ajanlar = {...widget.ajanlar};
  bool _uzak = false;

  @override
  void dispose() {
    for (final d in [_ad, _komut, _url, _ortam, _baslik]) {
      d.dispose();
    }
    super.dispose();
  }

  /// Codex'in komutu başlık almaz.
  bool get _baslikAlan => _ajanlar.any((a) => a != 'codex');

  /// Yalnız Codex seçiliyken gizlenen başlıklar gönderilmez.
  Map<String, String> get _basliklar =>
      _uzak && _baslikAlan ? satirlariAyir(_baslik.text, ':') : const {};

  /// Başlık gerektiren aracı Codex'e başlıksız eklemek işe yaramaz.
  List<String> get _secilen => [
    for (final a in widget.ajanlar)
      if (_ajanlar.contains(a) && (_basliklar.isEmpty || a != 'codex')) a,
  ];

  bool get _tamam =>
      RegExp(r'^[A-Za-z0-9_.-]{1,64}$').hasMatch(_ad.text.trim()) &&
      _secilen.isNotEmpty &&
      (_uzak ? _url : _komut).text.trim().isNotEmpty;

  void _kaydet() => Navigator.pop(context, (
    ad: _ad.text.trim(),
    url: _uzak ? _url.text.trim() : null,
    komut: _uzak ? null : komutuBol(_komut.text),
    ortam: _uzak ? const <String, String>{} : satirlariAyir(_ortam.text, '='),
    basliklar: _basliklar,
    ajanlar: _secilen,
  ));

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tx('Kendi aracını ekle')),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tx('MCP sunucusunun komutunu ya da adresini yaz.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _ad,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: tx('Ad'),
                  hintText: tx('ör. dosyalar'),
                  helperMaxLines: 3,
                  helperText: tx('Harf, rakam, - _ . kullan; boşluk olmaz'),
                ),
              ),
              if (widget.ajanlar.length > 1) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final a in widget.ajanlar)
                      FilterChip(
                        label: Text(ajanKisaAdi(a)),
                        selected: _ajanlar.contains(a),
                        onSelected: (v) => setState(
                          () => v ? _ajanlar.add(a) : _ajanlar.remove(a),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: false,
                    icon: const Icon(Icons.terminal),
                    label: Text(tx('Komut')),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: const Icon(Icons.public),
                    label: Text(tx('Adres (HTTP)')),
                  ),
                ],
                selected: {_uzak},
                onSelectionChanged: (v) => setState(() => _uzak = v.first),
              ),
              const SizedBox(height: 12),
              if (!_uzak) ...[
                TextField(
                  controller: _komut,
                  onChanged: (_) => setState(() {}),
                  style: monospace,
                  decoration: InputDecoration(
                    labelText: tx('Komut'),
                    hintText: tx(
                      'npx -y @modelcontextprotocol/server-filesystem ~/projeler',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _ortam,
                  style: monospace,
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: tx('Ortam değişkenleri (isteğe bağlı)'),
                    hintText: 'API_KEY=...',
                    helperMaxLines: 3,
                    helperText: tx('Her satıra bir ANAHTAR=değer'),
                  ),
                ),
              ] else ...[
                TextField(
                  controller: _url,
                  onChanged: (_) => setState(() {}),
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tx('Adres'),
                    hintText: tx('https://ornek.com/mcp'),
                  ),
                ),
                if (_baslikAlan) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _baslik,
                    style: monospace,
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: tx('Başlıklar (isteğe bağlı)'),
                      hintText: 'Authorization: Bearer ...',
                      helperMaxLines: 3,
                      helperText: tx(
                        'Her satıra bir Ad: değer. Codex\'te çalışmaz.',
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Vazgeç')),
        ),
        FilledButton(
          onPressed: _tamam ? _kaydet : null,
          child: Text(tx('Ekle')),
        ),
      ],
    );
  }
}
