import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../arayuz/ajan_isareti.dart';
import '../arayuz/cihaz_adi.dart';
import '../arayuz/gemini_anahtari.dart';
import '../arayuz/ortak.dart';
import '../arayuz/tema.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/kurulum.dart';
import 'giris_penceresi.dart';
import 'kendi_modelin.dart';

const _yesil = Color(0xFF22C55E);
const _ajanlar = ['claude', 'codex', 'agy', 'opencode'];

/// Düğme yazısı temadan türer ki kullanıcının seçtiği yazı tipi uygulansın.
TextStyle? _dugmeYazisi(BuildContext context, double boyut) =>
    Theme.of(context).textTheme.labelLarge
        ?.copyWith(fontSize: boyut, fontWeight: FontWeight.w600);

/// Bilgisayarda ilk açılış: makineye ad verilir; Windows'ta ajanlar ve
/// geliştirme araçları seçilip tek düğmeyle kurulur. Kurulumu köprü yapar,
/// pencere kapansa da sürer.
class MasaustuKurulum extends StatefulWidget {
  const MasaustuKurulum({
    super.key,
    required this.calisma,
    required this.bitti,
    this.ekle = false,
  });
  final Calisma calisma;
  final VoidCallback bitti;

  /// Ayarlar'dan sonradan ajan ya da araç ekleme: ad sorulmaz, hazır seçim yok.
  final bool ekle;

  @override
  State<MasaustuKurulum> createState() => _MasaustuKurulumState();
}

class _MasaustuKurulumState extends State<MasaustuKurulum> {
  late final _secili = widget.ekle ? <String>{} : {'claude', 'codex'};
  final _alanlar = <String>{};
  late bool _tailscale = !widget.ekle;
  bool _kurulumda = false;
  bool _gonderiliyor = false;
  Map<String, dynamic>? _ts;
  String? _acilanAdres;
  bool _tsBitti = false;

  /// Ad alanı ekranda: kullanıcı yazarken ekran kendiliğinden kapanmasın.
  bool _adSoruluyor = false;

  Calisma get c => widget.calisma;

  /// "Ne geliştireceksin?" seçimi → kurulacak araçlar.
  List<(String, String, List<String>)> get _alanListesi => [
    ('web', tx('Web sitesi'), const ['node']),
    ('python', 'Python', const ['python']),
    (
      'mobil',
      tx('Android ve Flutter'),
      const ['java', 'flutter', 'androidstudio'],
    ),
    ('oyun', tx('Oyun (Godot)'), const ['godot']),
    ('medya', tx('Ses, video, resim'), const ['ffmpeg', 'imagemagick']),
    ('veri', tx('Veritabanı'), const ['sqlite', 'postgresql']),
  ];

  @override
  void initState() {
    super.initState();
    c.addListener(_degisti);
    c.kurulum.addListener(_degisti);
    _yukle();
  }

  @override
  void dispose() {
    c.removeListener(_degisti);
    c.kurulum.removeListener(_degisti);
    super.dispose();
  }

  Future<void> _yukle() async {
    if (widget.ekle || c.kopruSurumu == null) await c.yenile();
    // Köprü ilk soruda yanıt vermediyse kurulum atlanmaz, yeniden sorulur.
    while (mounted && c.kopruSurumu == null) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (mounted && c.kopruSurumu == null) await c.yenile();
    }
    if (!mounted) return;
    // Ad daha önce verildiyse ya da köprü ad bilmiyorsa sorulacak bir şey yok.
    if (!widget.ekle &&
        !c.kopruWindows &&
        (!c.yetenek('cihaz_adi') ||
            c.ayarlar.cihazAdi != null && !_adSoruluyor)) {
      _bitir();
      return;
    }
    if (!c.kopruWindows) return;
    await c.kurulumDurumunuYukle();
    await _tsBak();
    // Kurulum sürerken pencere kapatılıp açıldıysa kaldığı yerden.
    if (mounted && c.kurulum.calisiyor) setState(() => _kurulumda = true);
  }

  Future<void> _tsBak() async {
    try {
      final r = await c.istemci.iste('tailscale_durum');
      if (mounted) setState(() => _ts = r);
    } catch (_) {}
  }

  void _degisti() {
    if (!mounted) return;
    final k = c.sunucuKurulum[''];
    if (k != null && k.tur == 'tailscale') {
      if (k.calisiyor) _tsBitti = false;
      if (k.url case final url? when k.calisiyor && url != _acilanAdres) {
        _acilanAdres = url;
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      }
      if (k.bitti && !_tsBitti) {
        _tsBitti = true;
        _tsBak();
      }
    }
    setState(() {});
  }

  void _bitir() {
    if (!widget.ekle) c.ayarlar.kurulumBitti = true;
    widget.bitti();
  }

  Map<String, dynamic>? _ajan(String ad) =>
      c.ajanlar.where((a) => a['ad'] == ad).firstOrNull;

  bool _kurulu(String ad) => _ajan(ad)?['kurulu'] == true;
  bool get _tsBagli => _ts?['bagli'] == true;

  Future<void> _kur(List<String> ajanlar, List<String> araclar) async {
    setState(() => _gonderiliyor = true);
    try {
      await c.kurulumuBaslat(ajanlar: ajanlar, araclar: araclar);
      if (mounted) setState(() => _kurulumda = true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _gonderiliyor = false);
    }
  }

  void _hepsiniKur() => _kur(
    [
      for (final a in _ajanlar)
        if (_secili.contains(a)) a,
    ],
    [
      for (final (id, _, araclar) in _alanListesi)
        if (_alanlar.contains(id)) ...araclar,
      if (_tailscale && !_tsBagli) 'tailscale',
    ],
  );

  void _yenidenDene(String id) => _ajanlar.contains(id)
      ? _kur([id], const [])
      : _kur(const [], id == 'git' || id == 'gh' ? const [] : [id]);

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: widget.ekle ? AppBar(title: Text(tx('Ajan ve araç ekle'))) : null,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, k) {
            final olcek = MediaQuery.textScalerOf(context).scale(1);
            final iki = k.maxWidth >= 860 * olcek;
            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: iki ? 40 : 20,
                vertical: iki ? 30 : 20,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: !c.kopruWindows
                        ? 460
                        : iki
                        ? 1120
                        : 620,
                  ),
                  child: c.kopruSurumu == null
                      ? Padding(
                          padding: const EdgeInsets.all(60),
                          child: Column(
                            children: [
                              const CircularProgressIndicator(),
                              if (c.hata != null) ...[
                                const SizedBox(height: 20),
                                Text(c.hata!, textAlign: TextAlign.center),
                                const SizedBox(height: 10),
                                TextButton(
                                  onPressed: _bitir,
                                  child: Text(tx('Şimdi değil')),
                                ),
                              ],
                            ],
                          ),
                        )
                      : !c.kopruWindows
                      ? _yalnizAd(r)
                      : _kurulumda
                      ? _ilerleme(r, iki)
                      : _secim(r, iki),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _baslik(ColorScheme r, String baslik, String alt) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        baslik,
        style: const TextStyle(
          fontSize: 29,
          fontWeight: FontWeight.w700,
          letterSpacing: -.5,
          height: 1.2,
        ),
      ),
      const SizedBox(height: 6),
      Text(alt, style: TextStyle(fontSize: 17, color: r.onSurfaceVariant)),
    ],
  );

  Widget _altBaslik(ColorScheme r, String metin, {bool istege = false}) =>
      Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 10),
        child: Text.rich(
          TextSpan(
            text: metin,
            children: [
              if (istege)
                TextSpan(
                  text: '  ${tx('isteğe bağlı')}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    color: r.onSurfaceVariant.withValues(alpha: .8),
                  ),
                ),
            ],
          ),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: r.onSurfaceVariant,
          ),
        ),
      );

  Widget _kolonlar(bool iki, List<Widget> sol, List<Widget> sag) {
    Widget kolon(List<Widget> x) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: x);
    return iki
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: kolon(sol)),
              const SizedBox(width: 40),
              Expanded(child: kolon(sag)),
            ],
          )
        : kolon([...sol, ...sag]);
  }

  Widget _adBolumu(ColorScheme r) {
    if (c.ayarlar.cihazAdi == null) _adSoruluyor = true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _altBaslik(r, tx('Bu bilgisayarın adı')),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: CihazAdiAlani(calisma: c),
        ),
      ],
    );
  }

  ButtonStyle get _buyuk => FilledButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 20),
    textStyle: _dugmeYazisi(context, 18),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
  );

  /// Linux ve macOS: ajanları kullanıcı Ayarlar'dan kurar, burada yalnız ad.
  Widget _yalnizAd(ColorScheme r) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _baslik(r, tx('Atölye hazır'), tx('İstersen bu bilgisayara bir ad ver.')),
      _adBolumu(r),
      const SizedBox(height: 26),
      FilledButton(
        style: _buyuk,
        onPressed: _bitir,
        child: Text(tx('Atölye\'ye başla')),
      ),
    ],
  );

  // --- 1: seçim

  Widget _secim(ColorScheme r, bool iki) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (!widget.ekle) ...[
        _baslik(
          r,
          tx('Bu bilgisayarı hazırlayalım'),
          tx('Seç, tek düğmeye bas. Gerisini Atölye kurar; terminal açmazsın.'),
        ),
        _adBolumu(r),
      ],
      _kolonlar(
        iki,
        [
          _altBaslik(r, tx('Ajanlar')),
          for (final (ad, alt) in [
            ('claude', tx('Claude hesabın')),
            ('codex', tx('ChatGPT hesabın')),
            ('agy', tx('Google hesabın')),
            ('opencode', tx('Ücretsiz modelleri girişsiz çalışır')),
          ])
            _kurulu(ad)
                ? _Satir(
                    simge: _ajanSimgesi(r, ad),
                    baslik: ajanAdi(ad),
                    alt: alt,
                    son: _Tamam(tx('Kurulu')),
                  )
                : _Satir(
                    simge: _ajanSimgesi(r, ad),
                    baslik: ajanAdi(ad),
                    alt: alt,
                    secili: _secili.contains(ad),
                    dokun: () =>
                        setState(() => _secili.remove(ad) || _secili.add(ad)),
                  ),
          _altBaslik(r, tx('Program kurmadan bağlananlar')),
          _baglanan(
            r,
            'gemini',
            tx('API anahtarınla'),
            () => geminiAnahtariGir(context, c),
          ),
          _baglanan(
            r,
            'kendi',
            'OpenAI, DeepSeek, OpenRouter, Ollama…',
            () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => KendiModelinEkrani(calisma: c),
              ),
            ),
          ),
        ],
        [
          _altBaslik(r, tx('Ne geliştireceksin?'), istege: true),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (id, ad, _) in _alanListesi)
                _Cip(
                  metin: ad,
                  secili: _alanlar.contains(id),
                  dokun: () =>
                      setState(() => _alanlar.remove(id) || _alanlar.add(id)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            [
              if (widget.ekle)
                tx(
                  'Git, GitHub CLI ve Node.js gerekiyorsa kendiliğinden kurulur.',
                )
              else
                tx(
                  'Git, GitHub CLI ve Node.js gerekiyorsa kendiliğinden kurulur. Ötekileri sonra Ayarlar › Geliştirme araçları\'ndan ekleyebilirsin.',
                ),
              if (_alanlar.contains('mobil'))
                tx('Android Studio ve Flutter birkaç GB yer kaplar.'),
            ].join(' '),
            style: TextStyle(
              fontSize: 14.5,
              height: 1.5,
              color: r.onSurfaceVariant,
            ),
          ),
          _altBaslik(r, tx('Uzaktan kullanım'), istege: true),
          _Satir(
            simge: _TailscaleSimgesi(renk: r.onSurfaceVariant),
            baslik: 'Tailscale',
            alt: tx('Telefonundan bu bilgisayara her yerden bağlan'),
            secili: _tsBagli ? null : _tailscale,
            son: _tsBagli ? _Tamam(tx('Bağlı')) : null,
            dokun: _tsBagli
                ? null
                : () => setState(() => _tailscale = !_tailscale),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                style: _buyuk,
                onPressed:
                    _gonderiliyor ||
                        (widget.ekle &&
                            _secili.isEmpty &&
                            _alanlar.isEmpty &&
                            !_tailscale)
                    ? null
                    : _hepsiniKur,
                child: Text(tx('Kur')),
              ),
              if (!widget.ekle)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: r.onSurfaceVariant,
                    textStyle: _dugmeYazisi(context, 16),
                  ),
                  onPressed: _bitir,
                  child: Text(tx('Şimdi değil')),
                ),
            ],
          ),
        ],
      ),
    ],
  );

  Widget _baglanan(
    ColorScheme r,
    String ad,
    String alt,
    Future<void> Function() bagla,
  ) {
    final hazir = _ajan(ad)?['giris'] == true;
    return _Satir(
      simge: _ajanSimgesi(r, ad),
      baslik: ajanAdi(ad),
      alt: alt,
      son: hazir
          ? _Tamam(tx('Hazır'))
          : _Dugme(
              metin: tx('Bağla'),
              bas: () async {
                await bagla();
                if (mounted) await c.yenile();
              },
            ),
    );
  }

  Widget _ajanSimgesi(ColorScheme r, String ad) => AjanIsareti(
    ajan: ad,
    boyut: 26,
    renk: switch (ad) {
      'codex' => r.onSurface,
      'opencode' => r.tertiary,
      'kendi' => r.primary,
      _ => Tema.ajanRengi(ad),
    },
  );

  // --- 2: ilerleme

  static String _aracAdi(String id) => switch (id) {
    'git' => 'Git',
    'gh' => 'GitHub CLI',
    'node' => 'Node.js',
    'python' => 'Python',
    'java' => 'Java',
    'flutter' => 'Flutter',
    'androidstudio' => 'Android Studio',
    'godot' => 'Godot',
    'ffmpeg' => 'FFmpeg',
    'imagemagick' => 'ImageMagick',
    'sqlite' => 'SQLite',
    'postgresql' => 'PostgreSQL',
    _ => id,
  };

  Widget _ilerleme(ColorScheme r, bool iki) {
    final k = c.kurulum;
    final isler = {for (final x in k.isler) x.kimlik: x};
    final ts = isler['tailscale'];
    final araclar = [
      for (final x in k.isler)
        if (x.kimlik != 'tailscale' && !_ajanlar.contains(x.kimlik)) x,
    ];
    final eksik = k.isler.any((x) => x.durum == 'hata');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _baslik(
          r,
          k.calisiyor || !k.bitti
              ? tx('Kuruluyor')
              : eksik || k.basarisiz
              ? tx('Bazıları kurulamadı')
              : tx('Kuruldu'),
          k.calisiyor || !k.bitti
              ? tx(
                  'Çalışırken bu pencereyi kapatabilirsin; kurulum arkada sürer.',
                )
              : eksik || k.basarisiz
              ? tx('Kurulanları kullanabilirsin; kalanı yeniden dene.')
              : widget.ekle
              ? tx('Yeni kurulan ajan varsa hesabına giriş yap.')
              : tx('Hesaplarına giriş yap ve başla.'),
        ),
        _kolonlar(
          iki,
          [
            _altBaslik(r, tx('Ajanlar')),
            for (final ad in _ajanlar)
              if (isler[ad] != null || _kurulu(ad))
                _ajanDurumu(r, ad, isler[ad]),
            if (ts != null || _tsBagli) ...[
              _altBaslik(r, tx('Uzaktan kullanım')),
              _tailscaleDurumu(r, ts),
            ],
          ],
          [
            _altBaslik(r, tx('Araçlar')),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: BoxDecoration(
                color: r.surfaceContainer,
                border: Border.all(color: r.outlineVariant, width: 1.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  for (final (i, x) in araclar.indexed)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      constraints: const BoxConstraints(minHeight: 42),
                      decoration: BoxDecoration(
                        border: i == araclar.length - 1
                            ? null
                            : Border(
                                bottom: BorderSide(color: r.outlineVariant),
                              ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _aracAdi(x.kimlik),
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (x.durum == 'hata')
                                  _neden(r, x)
                                else if (x.kimlik == 'androidstudio' && x.hazir)
                                  Text(
                                    tx(
                                      'Android SDK\'yı indirmesi için bir kez aç.',
                                    ),
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: r.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          _isSonu(r, x),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: r.surfaceContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                tx(
                  'Windows yönetici izni sorarsa Evet de. Bir şey kurulamazsa nedeni burada yazar, yalnız o satır yeniden denenir.',
                ),
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.5,
                  color: r.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 26),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                style: _buyuk,
                onPressed: _bitir,
                child: Text(widget.ekle ? tx('Tamam') : tx('Atölye\'ye başla')),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _neden(ColorScheme r, KurulumIsi x) => Text(
    x.neden ?? tx('Kurulamadı.'),
    maxLines: 3,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(fontSize: 14, color: r.error),
  );

  /// Satırın sağı: sırada, kuruluyor, kuruldu ya da yeniden dene.
  Widget _isSonu(ColorScheme r, KurulumIsi x) => switch (x.durum) {
    'tamam' => _Tamam(tx('Kuruldu')),
    'vardi' => _Tamam(tx('Zaten vardı')),
    'suruyor' => _Suruyor(_yuzde),
    'hata' => _Dugme(
      metin: tx('Yeniden dene'),
      bas: c.kurulum.calisiyor || _gonderiliyor
          ? null
          : () => _yenidenDene(x.kimlik),
    ),
    _ => Text(
      tx('Sırada'),
      style: TextStyle(fontSize: 15, color: r.onSurfaceVariant),
    ),
  };

  /// İndirici yüzde yazıyorsa (Flutter, npm) o; yoksa yalnız "Kuruluyor".
  String get _yuzde {
    final m = RegExp(r'(\d{1,3})%')
        .firstMatch(c.kurulum.satirlar.lastOrNull?.metin ?? '');
    return m == null
        ? tx('Kuruluyor')
        : '${tx('Kuruluyor')} · ${tx('%{n}', {'n': m.group(1)})}';
  }

  Widget _ajanDurumu(ColorScheme r, String ad, KurulumIsi? x) {
    final a = _ajan(ad);
    final kuruldu = x == null || x.hazir;
    final girisli = a?['giris'] == true || ad == 'opencode';
    return _Satir(
      simge: _ajanSimgesi(r, ad),
      baslik: ajanAdi(ad),
      alt: x?.durum == 'hata'
          ? null
          : !kuruldu
          ? x.durum == 'suruyor'
                ? tx('Kuruluyor')
                : tx('Sırada')
          : ad == 'opencode'
          ? tx('Ücretsiz modelleri girişsiz çalışır')
          : girisli
          ? tx('Giriş yapıldı')
          : tx('Kuruldu'),
      altWidget: x?.durum == 'hata' ? _neden(r, x!) : null,
      son: !kuruldu
          ? _isSonu(r, x)
          : girisli
          ? _Tamam(tx('Hazır'))
          : _Dugme(
              metin: tx('Giriş yap'),
              vurgulu: true,
              // Kuruldu ama köprünün listesi henüz tazelenmedi.
              bas: a?['kurulu'] != true
                  ? null
                  : () async {
                      await girisPenceresi(context, c, ad);
                      if (mounted) await c.yenile();
                    },
            ),
    );
  }

  Widget _tailscaleDurumu(ColorScheme r, KurulumIsi? x) {
    final g = c.sunucuKurulum[''];
    final giriyor = g?.tur == 'tailscale' && g!.calisiyor;
    final kuruldu = x == null || x.hazir;
    final hata = g?.tur == 'tailscale' && g!.basarisiz && !_tsBagli
        ? g.hata ?? tx('Giriş yapılamadı.')
        : null;
    return _Satir(
      simge: _TailscaleSimgesi(renk: r.onSurfaceVariant),
      baslik: 'Tailscale',
      alt: _tsBagli
          ? tx('Telefonundan bu bilgisayara her yerden bağlan')
          : !kuruldu
          ? x.durum == 'suruyor'
                ? tx('Kuruluyor')
                : tx('Sırada')
          : giriyor
          ? tx('Tarayıcıda giriş yapman bekleniyor')
          : tx('Kuruldu'),
      altWidget: x?.durum == 'hata'
          ? _neden(r, x!)
          : hata != null && !giriyor
          ? Text(hata, style: TextStyle(fontSize: 14, color: r.error))
          : null,
      son: _tsBagli
          ? _Tamam(tx('Bağlı'))
          : !kuruldu
          ? _isSonu(r, x)
          : giriyor && g.url == null
          ? _Suruyor(tx('Açılıyor'))
          : _Dugme(
              metin: tx('Giriş yap'),
              vurgulu: true,
              bas: () => giriyor
                  ? launchUrl(
                      Uri.parse(g.url!),
                      mode: LaunchMode.externalApplication,
                    )
                  : c.sunucuyaTailscale(''),
            ),
    );
  }
}

/// Ajan ya da Tailscale satırı: solda simge, sağda seçim kutusu, durum ya da
/// düğme.
class _Satir extends StatelessWidget {
  const _Satir({
    required this.simge,
    required this.baslik,
    this.alt,
    this.altWidget,
    this.secili,
    this.son,
    this.dokun,
  });
  final Widget simge;
  final String baslik;
  final String? alt;
  final Widget? altWidget;

  /// null: seçilen bir satır değil.
  final bool? secili;
  final Widget? son;
  final VoidCallback? dokun;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final acik = secili == true;
    final sekil = BorderRadius.circular(12);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        checked: secili,
        child: Material(
          color: acik
              ? Color.alphaBlend(
                  r.primary.withValues(alpha: .08),
                  r.surfaceContainer,
                )
              : r.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: sekil,
            side: BorderSide(
              color: acik ? r.primary : r.outlineVariant,
              width: 1.5,
            ),
          ),
          child: InkWell(
            borderRadius: sekil,
            onTap: dokun,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  SizedBox(width: 26, height: 26, child: simge),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          baslik,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        altWidget ??
                            Text(
                              alt ?? '',
                              style: TextStyle(
                                fontSize: 14,
                                color: r.onSurfaceVariant,
                              ),
                            ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (secili != null) _Kutu(acik: acik) else ?son,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Kutu extends StatelessWidget {
  const _Kutu({required this.acik});
  final bool acik;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: acik ? r.primary : null,
        border: Border.all(color: acik ? r.primary : r.outline, width: 2),
        borderRadius: BorderRadius.circular(7),
      ),
      child: acik ? Icon(Icons.check, size: 17, color: r.onPrimary) : null,
    );
  }
}

class _Cip extends StatelessWidget {
  const _Cip({required this.metin, required this.secili, required this.dokun});
  final String metin;
  final bool secili;
  final VoidCallback dokun;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final renk = secili ? r.onPrimaryContainer : r.onSurface;
    return Semantics(
      selected: secili,
      button: true,
      child: Material(
        color: secili ? r.primaryContainer : r.surfaceContainer,
        shape: StadiumBorder(
          side: BorderSide(
            color: secili ? r.primary : r.outlineVariant,
            width: 1.5,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: dokun,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (secili) ...[
                  Icon(Icons.check, size: 16, color: renk),
                  const SizedBox(width: 6),
                ],
                Text(metin, style: TextStyle(fontSize: 15.5, color: renk)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tamam extends StatelessWidget {
  const _Tamam(this.metin);
  final String metin;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.check, size: 17, color: _yesil),
      const SizedBox(width: 5),
      Text(
        metin,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: _yesil,
        ),
      ),
    ],
  );
}

class _Suruyor extends StatelessWidget {
  const _Suruyor(this.metin);
  final String metin;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(
          width: 15,
          height: 15,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
        const SizedBox(width: 9),
        Text(metin, style: TextStyle(fontSize: 15, color: r.primary)),
      ],
    );
  }
}

class _Dugme extends StatelessWidget {
  const _Dugme({required this.metin, required this.bas, this.vurgulu = false});
  final String metin;
  final VoidCallback? bas;
  final bool vurgulu;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: vurgulu
            ? r.primaryContainer
            : r.surfaceContainerHighest,
        foregroundColor: vurgulu ? r.onPrimaryContainer : r.onSurface,
        textStyle: _dugmeYazisi(context, 15),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      ),
      onPressed: bas,
      child: Text(metin),
    );
  }
}

class _TailscaleSimgesi extends StatelessWidget {
  const _TailscaleSimgesi({required this.renk});
  final Color renk;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(26), painter: _Noktalar(renk));
}

class _Noktalar extends CustomPainter {
  _Noktalar(this.renk);
  final Color renk;

  @override
  void paint(Canvas canvas, Size size) {
    final b = size.width / 24;
    final boya = Paint()..color = renk;
    for (final (x, y) in const [
      (5, 5),
      (12, 5),
      (19, 5),
      (5, 12),
      (12, 12),
      (19, 12),
      (12, 19),
    ]) {
      canvas.drawCircle(Offset(x * b, y * b), 2.3 * b, boya);
    }
  }

  @override
  bool shouldRepaint(_Noktalar eski) => eski.renk != renk;
}
