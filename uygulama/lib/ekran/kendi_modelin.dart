import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../arayuz/ayar_paneli.dart';
import '../arayuz/ayar_parcalari.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';

/// Hesapla bağlanılan bilinen sunucular.
typedef _Saglayici = ({String ad, String adres, String anahtar, Color renk});

const _saglayicilar = <_Saglayici>[
  (
    ad: 'DeepSeek',
    adres: 'https://api.deepseek.com',
    anahtar: 'https://platform.deepseek.com/api_keys',
    renk: Color(0xFF3557C9),
  ),
  (
    ad: 'OpenRouter',
    adres: 'https://openrouter.ai/api/v1',
    anahtar: 'https://openrouter.ai/keys',
    renk: Color(0xFF5B4BB5),
  ),
  (
    ad: 'Mistral',
    adres: 'https://api.mistral.ai/v1',
    anahtar: 'https://console.mistral.ai/api-keys',
    renk: Color(0xFFB9501C),
  ),
  (
    ad: 'Qwen',
    adres: 'https://dashscope-intl.aliyuncs.com/compatible-mode/v1',
    anahtar: 'https://modelstudio.console.alibabacloud.com/',
    renk: Color(0xFF6B38A8),
  ),
];

/// "41 bin jeton", "1 milyon jeton".
String _jeton(int n) => n >= 950000
    ? tx('{n} milyon jeton', {
        'n': (n / 1e6)
            .toStringAsFixed(1)
            .replaceFirst('.0', '')
            .replaceFirst('.', Dil.ingilizce ? '.' : ','),
      })
    : tx('{n} bin jeton', {'n': (n / 1000).round()});

/// Modelin ne yapabildiği: sunucunun söylediği kadarıyla.
String kendiModelOzeti(Map<String, dynamic> m) {
  if (m['sohbet'] == false) return tx('Sohbet modeli değil');
  if (m['arac'] == false) return tx('Araç kullanamıyor, yalnız sohbet eder');
  final e = ((m['effortlar'] as List?) ?? const []).cast<String>();
  final duzey = e.where((x) => x != 'none').length;
  return [
    if (e.contains('on'))
      tx('Düşünmesi açılıp kapanır')
    else if (duzey > 0)
      tx('Düşünme gücü: {n} düzey', {'n': duzey})
    else if (m['belirsiz'] == true)
      tx('Düşünme düzeyi için dokun'),
    if (m['sinir'] case final int n) _jeton(n),
  ].join(' · ');
}

/// Kullanıcının kendi modelleri: bulunanlar, hesaplar ve başka bir sunucu.
class KendiModelinEkrani extends StatefulWidget {
  const KendiModelinEkrani({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<KendiModelinEkrani> createState() => _KendiModelinEkraniState();
}

class _KendiModelinEkraniState extends State<KendiModelinEkrani> {
  Calisma get c => widget.calisma;
  List<Map<String, dynamic>>? _bagli;
  List<Map<String, dynamic>> _bulunan = const [];
  String? _hata, _ekleniyor;

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  static List<Map<String, dynamic>> _liste(Object? l) => [
    for (final x in (l as List?) ?? const [])
      if (x is Map) x.cast<String, dynamic>(),
  ];

  Future<void> _yukle() async {
    try {
      final r = await c.istemci.iste('kendi_liste');
      if (!mounted) return;
      setState(() {
        _bagli = _liste(r['baglantilar']);
        _hata = null;
      });
      final b = await c.istemci.iste('kendi_bul');
      if (mounted) setState(() => _bulunan = _liste(b['bulunan']));
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  Future<void> _degisti() async {
    await Future.wait([
      _yukle(),
      c.modelleriYukle('kendi', tazele: true),
      c.yenile(),
    ]);
  }

  void _soyle(String yazi) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(yazi)));

  /// Bulunan sunucu tek dokunuşla eklenir; modellerini köprü okur.
  Future<void> _bulunaniEkle(Map<String, dynamic> b) async {
    setState(() => _ekleniyor = '${b['adres']}');
    try {
      final d = await c.istemci.iste('kendi_incele', {'adres': b['adres']});
      final modeller = _liste(d['modeller']);
      if (!modeller.any((m) => m['acik'] == true)) {
        if (mounted) await _ac('${b['ad']}', adres: '${b['adres']}');
        return;
      }
      await c.istemci.iste('kendi_kaydet', {
        'ad': b['ad'],
        'adres': d['adres'],
        'tur': d['tur'],
        'modeller': modeller,
      });
      await _degisti();
      if (mounted) _soyle(tx('{ad} bağlandı.', {'ad': b['ad']}));
    } catch (e) {
      if (mounted) _soyle('$e');
    } finally {
      if (mounted) setState(() => _ekleniyor = null);
    }
  }

  Future<void> _ac(
    String? ad, {
    String? adres,
    String? anahtarAdresi,
    Map<String, dynamic>? baglanti,
  }) async {
    final oldu = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ModelSunucusuEkrani(
          calisma: c,
          ad: ad,
          adres: adres,
          anahtarAdresi: anahtarAdresi,
          baglanti: baglanti,
        ),
      ),
    );
    if (oldu == true && mounted) await _degisti();
  }

  Widget _ekle(VoidCallback? f, {bool bekle = false}) => FilledButton.tonal(
    style: FilledButton.styleFrom(
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
    onPressed: f,
    child: bekle
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(tx('Ekle')),
  );

  @override
  Widget build(BuildContext context) {
    final bagli = _bagli;
    final r = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tx('Kendi modelin'))),
      body: bagli == null && _hata == null
          ? const Center(child: CircularProgressIndicator())
          : ayarSayfasi(context, [
              if (_hata != null) ayarNotu(context, _hata!, renk: r.error),
              if (bagli != null && bagli.isNotEmpty)
                AyarGrubu(tx('Bağlı'), [
                  for (final b in bagli)
                    AyarSatiri(
                      simge: HarfSimgesi('${b['ad']}', renk: _renk(b)),
                      baslik: '${b['ad']}',
                      aciklama: [
                        // Aynı addaki sunucular adresiyle ayrılır.
                        if (bagli.where((x) => x['ad'] == b['ad']).length > 1)
                          '${b['adres']}'.replaceFirst(
                            RegExp('^https?://'),
                            '',
                          ),
                        for (final m in _liste(b['modeller'])) '${m['ad']}',
                      ].join(', '),
                      sag: ayarOku,
                      dokun: () => _ac(
                        '${b['ad']}',
                        baglanti: b,
                        anahtarAdresi: _hesap(b)?.anahtar,
                      ),
                    ),
                ]),
              if (_bulunan.isNotEmpty)
                AyarGrubu(
                  c.profil == null
                      ? tx('Bilgisayarında bulundu')
                      : tx('{ad} makinesinde bulundu', {'ad': c.profilAdi}),
                  [
                    for (final b in _bulunan)
                      AyarSatiri(
                        simge: HarfSimgesi(
                          '${b['ad']}',
                          renk: const Color(0xFF3F3F46),
                        ),
                        baslik: '${b['ad']}',
                        aciklama: tx(
                          '{n} model hazır · ücretsiz, internetsiz çalışır',
                          {'n': b['modeller']},
                        ),
                        sag: _ekle(
                          _ekleniyor == null ? () => _bulunaniEkle(b) : null,
                          bekle: _ekleniyor == b['adres'],
                        ),
                      ),
                  ],
                ),
              if (_saglayicilar.any(
                (s) => !(bagli ?? const []).any((b) => b['ad'] == s.ad),
              ))
                AyarGrubu(tx('Hesabınla bağlan'), [
                  for (final s in _saglayicilar)
                    if (!(bagli ?? const []).any((b) => b['ad'] == s.ad))
                      AyarSatiri(
                        simge: HarfSimgesi(s.ad, renk: s.renk),
                        baslik: s.ad,
                        aciklama: s.ad == 'OpenRouter'
                            ? tx('Tek anahtarla yüzlerce model')
                            : tx('Kendi API anahtarın'),
                        sag: _ekle(
                          () => _ac(
                            s.ad,
                            adres: s.adres,
                            anahtarAdresi: s.anahtar,
                          ),
                        ),
                      ),
                ]),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: TextButton.icon(
                    onPressed: () => _ac(null),
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: Text(tx('Başka bir sunucu')),
                  ),
                ),
              ),
              ayarNotu(
                context,
                tx(
                  'LM Studio, llama.cpp, vLLM ya da OpenAI API\'siyle uyumlu '
                  'her adres.',
                ),
              ),
            ]),
    );
  }

  /// Bağlantı bilinen hesaplardan biriyse o; aynı adı taşıyan başka bir
  /// sunucu değil. Qwen'in adresi bölgeye göre değişir.
  static _Saglayici? _hesap(Map<String, dynamic> b) => _saglayicilar
      .where(
        (s) =>
            s.ad == b['ad'] &&
            (s.ad == 'Qwen' ||
                Uri.parse(s.adres).host == Uri.tryParse('${b['adres']}')?.host),
      )
      .firstOrNull;

  static Color? _renk(Map<String, dynamic> b) =>
      _saglayicilar.where((s) => s.ad == b['ad']).firstOrNull?.renk ??
      (b['tur'] == 'ollama' ? const Color(0xFF3F3F46) : null);
}

/// Bir sunucuya bağlanma: adres, anahtar ve listede görünecek modeller.
/// [baglanti] verilirse kayıtlı bağlantı düzenlenir. Kaydedilirse true döner.
class ModelSunucusuEkrani extends StatefulWidget {
  const ModelSunucusuEkrani({
    super.key,
    required this.calisma,
    this.ad,
    this.adres,
    this.anahtarAdresi,
    this.baglanti,
  });
  final Calisma calisma;
  final String? ad, adres, anahtarAdresi;
  final Map<String, dynamic>? baglanti;

  @override
  State<ModelSunucusuEkrani> createState() => _ModelSunucusuEkraniState();
}

class _ModelSunucusuEkraniState extends State<ModelSunucusuEkrani> {
  late final _adres = TextEditingController(
    text: widget.baglanti?['adres'] as String? ?? widget.adres,
  );
  final _anahtar = TextEditingController(), _ara = TextEditingController();
  List<Map<String, dynamic>>? _modeller;
  String? _tur, _hata, _denenen;

  /// Listesi okunan adres; yazılan adres değişince yeniden okunur.
  String? _okunan;
  bool _deniyor = false, _kaydediyor = false, _listeYok = false;

  /// Uzun listede yalnız ilk bu kadarı çizilir, gerisi aranır.
  static const _gorunen = 40;

  bool get _duzenle => widget.baglanti != null;

  /// Bilinen hesapta adres gösterilmez; Qwen'inki bölgeye göre değişir.
  bool get _adresGorunur => widget.anahtarAdresi == null || widget.ad == 'Qwen';

  String get _girdi => '${_adres.text.trim()}\n${_anahtar.text.trim()}';

  @override
  void initState() {
    super.initState();
    if (_duzenle || widget.adres != null && widget.anahtarAdresi == null) {
      _incele();
    }
  }

  @override
  void dispose() {
    _adres.dispose();
    _anahtar.dispose();
    _ara.dispose();
    super.dispose();
  }

  Future<void> _incele() async {
    final girdi = _girdi;
    if (_deniyor || _adres.text.trim().isEmpty) return;
    setState(() {
      _deniyor = true;
      _denenen = girdi;
      _hata = null;
    });
    try {
      final r = await widget.calisma.istemci.iste('kendi_incele', {
        'adres': _adres.text.trim(),
        if (_anahtar.text.trim().isNotEmpty) 'anahtar': _anahtar.text.trim(),
        if (_duzenle) 'id': widget.baglanti!['id'],
      });
      if (!mounted) return;
      _ara.clear();
      setState(() {
        _modeller = _KendiModelinEkraniState._liste(r['modeller'])
          ..sort((a, b) => _sira(a) - _sira(b));
        _tur = '${r['tur']}';
        _okunan = '${r['adres']}';
        _listeYok = r['liste_yok'] == true;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _hata = '$e';
          _modeller = null;
        });
      }
    } finally {
      if (mounted) setState(() => _deniyor = false);
    }
  }

  /// Seçililer başta, sohbet edemeyenler sonda.
  static int _sira(Map<String, dynamic> m) => m['acik'] == true
      ? 0
      : m['sohbet'] == false
      ? 2
      : 1;

  Future<void> _kaydet() async {
    setState(() => _kaydediyor = true);
    try {
      await widget.calisma.istemci.iste('kendi_kaydet', {
        if (_duzenle) 'id': widget.baglanti!['id'],
        if (widget.ad != null) 'ad': widget.ad,
        'adres': _okunan,
        'tur': _tur,
        if (_anahtar.text.trim().isNotEmpty) 'anahtar': _anahtar.text.trim(),
        'modeller': _modeller,
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    } finally {
      if (mounted) setState(() => _kaydediyor = false);
    }
  }

  Future<void> _kaldir() async {
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('{ad} kaldırılsın mı?', {'ad': widget.ad})),
        content: Text(
          tx(
            'Modelleri listelerden çıkar, anahtarı silinir. Sohbetlerin kalır.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tx('Kaldır')),
          ),
        ],
      ),
    );
    if (evet != true) return;
    try {
      await widget.calisma.istemci.iste('kendi_kaldir', {
        'id': widget.baglanti!['id'],
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  /// Sunucunun bildirmediği düşünme düzeyini kullanıcı seçer.
  void _duzeySec(Map<String, dynamic> m) => ayarPaneliAc(
    context,
    baslik: '${m['ad']}',
    altBaslik: tx('Sunucu bu modelin düşünme düzeyini bildirmedi'),
    bolumler: () => [
      AyarBolumu(
        baslik: tx('Düşünme gücü'),
        secili: ((m['effortlar'] as List?) ?? const []).join(','),
        secenekler: [
          ('', tx('Yok'), tx('Model kendi bildiği gibi çalışır.'), true),
          (
            'none,on',
            tx('Açılıp kapanır'),
            tx('Qwen, GLM gibi modeller.'),
            true,
          ),
          (
            'low,medium,high',
            tx('Düşük, orta, yüksek'),
            tx('GPT-OSS gibi modeller.'),
            true,
          ),
        ],
        secildi: (v) => setState(
          () => m['effortlar'] = v.isEmpty ? <String>[] : v.split(','),
        ),
      ),
    ],
  );

  Future<void> _adYaz() async {
    final alan = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Model adı')),
        content: TextField(
          controller: alan,
          autofocus: true,
          autocorrect: false,
          decoration: InputDecoration(
            hintText: tx('sunucunun belgesindeki kimlik'),
          ),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, alan.text.trim()),
            child: Text(tx('Ekle')),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(seconds: 1), alan.dispose);
    if (v == null || v.isEmpty || !mounted) return;
    // Köprünün kabul ettiği adlar; uymayan sessizce kaydedilmezdi.
    if (!RegExp(r'^[\p{L}\p{N}_.:@+\-/]{1,95}$', unicode: true).hasMatch(v)) {
      setState(
        () => _hata = tx(
          'Model adında boşluk olmaz; harf, rakam ve . _ : @ + - / kullan.',
        ),
      );
      return;
    }
    setState(() {
      _hata = null;
      _modeller = [
        {
          'id': v,
          'ad': v,
          'acik': true,
          'belirsiz': true,
          'effortlar': <String>[],
        },
        ...?_modeller?.where((m) => m['id'] != v),
      ];
    });
  }

  Widget _alan(
    TextEditingController alan,
    String ad, {
    String? ipucu,
    bool gizli = false,
  }) {
    final r = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
      decoration: BoxDecoration(
        color: r.surfaceContainer,
        border: Border.all(color: r.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(ad, style: ayarGrisi.copyWith(color: r.onSurfaceVariant)),
          TextField(
            controller: alan,
            obscureText: gizli,
            enableSuggestions: false,
            autocorrect: false,
            keyboardType: gizli ? null : TextInputType.url,
            textInputAction: TextInputAction.done,
            style: const TextStyle(fontSize: 15, letterSpacing: 0),
            decoration: InputDecoration(
              hintText: ipucu,
              isCollapsed: true,
              filled: false,
              contentPadding: const EdgeInsets.symmetric(vertical: 3),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _incele(),
          ),
        ],
      ),
    );
  }

  Widget _modelSatiri(Map<String, dynamic> m) => AyarSatiri(
    baslik: '${m['ad']}',
    aciklama: kendiModelOzeti(m),
    dokun: m['belirsiz'] == true && m['sohbet'] != false
        ? () => _duzeySec(m)
        : null,
    sag: ayarAnahtari(
      m['acik'] == true,
      // Gömme, ses gibi modeller seçilemez; eskiden açıksa kapatılabilir.
      m['sohbet'] == false && m['acik'] != true
          ? null
          : (v) => setState(() => m['acik'] = v),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final yesil = r.brightness == Brightness.dark
        ? const Color(0xFF34D399)
        : const Color(0xFF0F766E);
    // Adres ya da anahtar değiştiyse eldeki liste o sunucunun değildir.
    final liste = _denenen == _girdi ? _modeller : null;
    final q = (liste?.length ?? 0) > 15 ? _ara.text.trim().toLowerCase() : '';
    final uygun = [
      for (final m in liste ?? const <Map<String, dynamic>>[])
        if (q.isEmpty || '${m['ad']} ${m['id']}'.toLowerCase().contains(q)) m,
    ];
    final secili = (liste ?? const [])
        .where((m) => m['acik'] == true && m['sohbet'] != false)
        .length;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.ad ?? tx('Başka bir sunucu')),
        actions: [
          if (_duzenle)
            IconButton(
              tooltip: tx('Kaldır'),
              onPressed: _kaldir,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
      body: ayarSayfasi(context, [
        if (_adresGorunur)
          _alan(_adres, tx('Adres'), ipucu: 'http://192.168.1.20:1234'),
        _alan(
          _anahtar,
          widget.anahtarAdresi == null
              ? tx('API anahtarı (varsa)')
              : tx('API anahtarı'),
          ipucu: widget.baglanti?['anahtar_var'] == true
              ? tx('kayıtlı; değiştirmek için yaz')
              : widget.anahtarAdresi == null
              ? tx('boş bırakılabilir')
              : null,
          gizli: true,
        ),
        if (widget.anahtarAdresi case final a?)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () =>
                  launchUrl(Uri.parse(a), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: Text(tx('Anahtarını buradan al')),
            ),
          ),
        if (_hata != null) ayarNotu(context, _hata!, renk: r.error),
        if (liste != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 12, 2, 0),
            child: Text.rich(
              TextSpan(
                children: [
                  if (!_listeYok)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(
                          Icons.check_rounded,
                          size: 17,
                          color: yesil,
                        ),
                      ),
                    ),
                  TextSpan(
                    text: _listeYok
                        ? tx(
                            'Bu adres model listesi vermedi. Adres doğruysa '
                            'modelin adını kendin yaz.',
                          )
                        : tx('Bağlandı · {n} model bulundu', {
                            'n': liste.length,
                          }),
                  ),
                ],
              ),
              style: TextStyle(
                fontSize: 13.5,
                letterSpacing: 0,
                color: _listeYok ? r.onSurfaceVariant : yesil,
              ),
            ),
          ),
          if (liste.length > 15)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: TextField(
                controller: _ara,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  hintText: tx('Model ara'),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          if (uygun.isNotEmpty)
            AyarGrubu(tx('Listende görünecekler'), [
              for (final m in uygun.take(_gorunen)) _modelSatiri(m),
            ]),
          if (uygun.length > _gorunen)
            ayarNotu(
              context,
              tx('{n} model daha var; adıyla ara.', {
                'n': uygun.length - _gorunen,
              }),
            ),
          if (_listeYok)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _adYaz,
                icon: const Icon(Icons.add_rounded, size: 20),
                label: Text(tx('Model adı yaz')),
              ),
            )
          else
            ayarNotu(
              context,
              tx(
                'Adlar ve özellikler sunucudan okunur. Düşünme düzeyini '
                'bildirmeyen modelde, modele dokunup sen seçersin.',
              ),
            ),
        ],
        const SizedBox(height: 18),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: _deniyor || _kaydediyor
              ? null
              : liste == null
              ? (_adres.text.trim().isEmpty ? null : _incele)
              : (secili == 0 ? null : _kaydet),
          child: _deniyor || _kaydediyor
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  liste == null
                      ? tx('Bağlan')
                      : _duzenle
                      ? tx('Kaydet')
                      : tx('Ekle'),
                ),
        ),
      ]),
    );
  }
}
