import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../arayuz/ajan_ayarlari.dart' show effortAdi, modelBolumleri;
import '../arayuz/ayar_paneli.dart';
import '../arayuz/ayar_parcalari.dart';
import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/sohbet.dart';
import '../model/uygulama_secimi.dart';

// -------------------------------------------------------------- model seçimi

/// Makine ve ajan çipleri, altında seçilen model. Hem yeni uygulamada hem
/// bağlı olanda aynı görünür.
class ModelSecici extends StatefulWidget {
  const ModelSecici({
    super.key,
    required this.kaynak,
    required this.secim,
    required this.degisti,
    this.makineler = true,
  });
  final ModelKaynagi kaynak;
  final UygulamaSecimi secim;
  final ValueChanged<UygulamaSecimi> degisti;

  /// Öteki makineler de seçilebilsin mi.
  final bool makineler;

  @override
  State<ModelSecici> createState() => _ModelSeciciState();
}

class _ModelSeciciState extends State<ModelSecici> {
  List<({String kimlik, String ad})> _makineler = const [];
  List<String>? _ajanlar;
  AjanModelleri? _modeller;
  String? _hata;
  int _sira = 0;

  UygulamaSecimi get s => widget.secim;

  @override
  void initState() {
    super.initState();
    if (widget.makineler) {
      widget.kaynak.makineler().then((l) {
        if (mounted) setState(() => _makineler = l);
      });
    }
    _yukle(s);
  }

  /// [y]'nin makinesindeki ajanları ve ajanının modellerini getirir; ajanı
  /// orada yoksa ilk ajana geçer.
  Future<void> _yukle(UygulamaSecimi y, {String? onceki}) async {
    final sira = ++_sira;
    setState(() {
      _hata = null;
      _modeller = null;
      if (y.makine != s.makine) _ajanlar = null;
    });
    try {
      final l = await widget.kaynak.ajanlar(y.makine);
      if (!mounted || sira != _sira) return;
      setState(() => _ajanlar = l);
      if (!l.contains(y.ajan)) {
        y = UygulamaSecimi(
          makine: y.makine,
          makineAd: y.makineAd,
          ajan: l.contains(onceki) ? onceki : l.firstOrNull,
        );
        widget.degisti(y);
        if (l.isEmpty) return;
      }
      final m = await widget.kaynak.modeller(y.makine, y.ajan!);
      if (mounted && sira == _sira) setState(() => _modeller = m);
    } catch (e) {
      if (mounted && sira == _sira) setState(() => _hata = '$e');
    }
  }

  void _sec(UygulamaSecimi y) {
    widget.degisti(y);
    _yukle(y);
  }

  /// Makine değişince ajan, oradakiler öğrenilene kadar boştur: hazır ajanı
  /// olmayan makine seçilip kaydedilemesin.
  void _makineSec(String? kimlik, String? ad) {
    if (kimlik == s.makine) return;
    final onceki = s.ajan, y = UygulamaSecimi(makine: kimlik, makineAd: ad);
    _yukle(y, onceki: onceki);
    widget.degisti(y);
  }

  Map<String, dynamic>? _bul(String? model) => _modeller?.modeller
      .where((m) => model == null ? m['varsayilan'] == true : m['id'] == model)
      .firstOrNull;

  List<String> _effortlar(String? model) =>
      ((_bul(model)?['effortlar'] as List?) ?? const []).cast<String>();

  String _effortAdi(String e) =>
      _modeller?.effortlar[e] ?? effortAdi(widget.kaynak.c, e);

  void _modelAc() {
    final m = _modeller;
    if (m == null) return;
    var model = s.model, effort = s.effort;
    void yaz() => widget.degisti(
      UygulamaSecimi(
        makine: s.makine,
        makineAd: s.makineAd,
        ajan: s.ajan,
        model: model,
        modelAdi: _bul(model)?['ad'] as String?,
        effort: effort,
      ),
    );
    ayarPaneliAc(
      context,
      baslik: ajanAdi(s.ajan!),
      altBaslik: s.makineAd,
      onde: AjanRozeti(ajan: s.ajan!, boyut: 32),
      bolumler: () => [
        ...modelBolumleri(
          ajan: s.ajan!,
          modeller: m.modeller,
          model: model,
          makine: s.makineAd,
          varsayilan: tx('Ajanın kendi ayarındaki model'),
          sec: (v) {
            model = v;
            if (!_effortlar(model).contains(effort)) effort = null;
            yaz();
          },
        ),
        if (_effortlar(model).isNotEmpty)
          AyarBolumu(
            baslik: tx('Düşünme gücü'),
            bicim: AyarBicimi.seviye,
            secili: effort ?? '',
            secenekler: [
              (
                '',
                tx('Varsayılan'),
                tx('Modelin varsayılanı kullanılır.'),
                true,
              ),
              for (final e in _effortlar(model)) (e, _effortAdi(e), null, true),
            ],
            secildi: (v) {
              effort = v.isEmpty ? null : v;
              yaz();
            },
          ),
      ],
    );
  }

  Widget _cip(String yazi, bool secili, VoidCallback sec) => ChoiceChip(
    label: Text(yazi),
    labelStyle: const TextStyle(fontSize: 13, letterSpacing: 0),
    showCheckmark: false,
    selectedColor: Theme.of(context).colorScheme.primaryContainer,
    backgroundColor: Theme.of(context).colorScheme.surface,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    selected: secili,
    onSelected: (_) => sec(),
  );

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final l = _ajanlar;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.makineler &&
            (_makineler.isNotEmpty || s.makine != null)) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _cip(
                tx('Bu makinede'),
                s.makine == null,
                () => _makineSec(null, null),
              ),
              for (final m in _makineler)
                _cip(
                  m.ad,
                  s.makine == m.kimlik,
                  () => _makineSec(m.kimlik, m.ad),
                ),
              // Kaldırılmış ya da artık bilinmeyen makine: buradan dönülebilsin.
              if (s.makine != null &&
                  !_makineler.any((m) => m.kimlik == s.makine))
                _cip(s.makineAd ?? s.makine!, true, () {}),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(height: 1, thickness: 1),
          ),
        ],
        if (l != null && l.isEmpty)
          Text(
            tx(
              'Bu makinede hazır ajan yok. Ayarlar › Ajanlar\'dan birini kur.',
            ),
            style: ayarGrisi.copyWith(color: r.onSurfaceVariant),
          )
        else if (l != null)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in l)
                _cip(
                  ajanKisaAdi(a),
                  s.ajan == a,
                  // Seçiliye yeniden dokunmak modelini silmez.
                  s.ajan == a
                      ? () {}
                      : () => _sec(
                          UygulamaSecimi(
                            makine: s.makine,
                            makineAd: s.makineAd,
                            ajan: a,
                          ),
                        ),
                ),
            ],
          )
        else if (_hata == null)
          const LinearProgressIndicator(minHeight: 2),
        if (_hata case final e?)
          Row(
            children: [
              Expanded(
                child: Text(e, style: ayarGrisi.copyWith(color: r.error)),
              ),
              TextButton(
                onPressed: () => _yukle(s),
                child: Text(tx('Yeniden dene')),
              ),
            ],
          ),
        if (l != null && l.contains(s.ajan)) ...[
          const SizedBox(height: 10),
          AyarGrubu(null, [
            AyarSatiri(
              simge: HarfSimgesi.ajan(s.ajan!),
              baslik:
                  s.modelAdi ??
                  _bul(s.model)?['ad'] as String? ??
                  s.model ??
                  tx('Varsayılan model'),
              aciklama: tx('Düşünme: {x}', {
                'x': s.effort == null
                    ? tx('modelin varsayılanı')
                    : _effortAdi(s.effort!).toLowerCase(),
              }),
              sag: _modeller == null && _hata == null
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : ayarOku,
              dokun: _modeller == null ? null : _modelAc,
            ),
          ]),
        ],
      ],
    );
  }
}

/// [ModelSecici]'yi alttan açılan sayfada gösterir; "Tamam"da seçimi verir.
Future<UygulamaSecimi?> modelSecimiAc(
  BuildContext context, {
  required ModelKaynagi kaynak,
  required UygulamaSecimi secim,
  required String baslik,
  bool makineler = true,
  bool uygulamaSecsin = false,
}) {
  var y = secim;
  return showModalBottomSheet<UygulamaSecimi>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (context) => StatefulBuilder(
      builder: (context, ciz) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              baslik,
              style: const TextStyle(
                fontSize: 17,
                letterSpacing: 0,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 14),
            ModelSecici(
              kaynak: kaynak,
              secim: y,
              makineler: makineler,
              degisti: (s) => ciz(() => y = s),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: y.ajan == null
                  ? null
                  : () => Navigator.pop(context, y),
              child: Text(tx('Tamam')),
            ),
            if (uygulamaSecsin)
              TextButton(
                onPressed: () => Navigator.pop(context, const UygulamaSecimi()),
                child: Text(tx('Uygulama seçsin')),
              ),
          ],
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------ bağlı uygulamalar

/// Ayarlar › Bağlı uygulamalar: izin verilenler ve "Uygulamanı bağla".
class UygulamalarEkrani extends StatefulWidget {
  const UygulamalarEkrani({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<UygulamalarEkrani> createState() => _UygulamalarEkraniState();
}

class _UygulamalarEkraniState extends State<UygulamalarEkrani> {
  late final _kaynak = ModelKaynagi(widget.calisma);
  List<Map<String, dynamic>>? _liste;
  String? _hata;

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  Future<void> _yukle() async {
    try {
      final r = await widget.calisma.istemci.iste('dis_istemciler');
      if (!mounted) return;
      setState(() {
        _hata = null;
        _liste = [
          for (final x in (r['istemciler'] as List?) ?? const [])
            (x as Map).cast<String, dynamic>(),
        ];
      });
      for (final a in {
        for (final x in _liste!)
          if (x['makine'] == null) UygulamaSecimi.oku(x).ajan,
      }) {
        if (a != null) await widget.calisma.modelleriYukle(a);
      }
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  Future<void> _git(Widget sayfa) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => sayfa));
    if (mounted) await _yukle();
  }

  Widget _satir(Map<String, dynamic> x) {
    final c = widget.calisma;
    final ad = (x['etiket'] ?? x['paket']) as String;
    final s = UygulamaSecimi.oku(x);
    final n = x['oturum'] as int? ?? 0;
    return AyarSatiri(
      simge: HarfSimgesi(ad),
      baslik: ad,
      aciklama: [
        if (s.ajan != null) ajanKisaAdi(s.ajan!),
        if (s.model != null) s.modelYazisi(c),
        ?s.makineAd,
        if (n == 1) tx('1 sohbet') else if (n > 1) tx('{n} sohbet', {'n': n}),
      ].join(' · '),
      sag: Tooltip(
        message: x['bagli'] == true ? tx('bağlı') : tx('bağlı değil'),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(
            Icons.circle,
            size: 9,
            color: x['bagli'] == true
                ? const Color(0xFF22A06B)
                : Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      dokun: () => _git(
        UygulamaSayfasi(
          calisma: c,
          kaynak: _kaynak,
          paket: '${x['paket']}',
          ilk: x,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.calisma;
    final l = _liste;
    return Scaffold(
      appBar: AppBar(title: Text(tx('Bağlı uygulamalar'))),
      body: l == null
          ? Center(
              child: _hata == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_hata!),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _yukle,
                            child: Text(tx('Yeniden dene')),
                          ),
                        ],
                      ),
                    ),
            )
          : RefreshIndicator(
              onRefresh: _yukle,
              child: ayarSayfasi(context, [
                const SizedBox(height: 14),
                TanitimKarti(
                  simge: Icons.apps_outlined,
                  acik: l.isEmpty,
                  baslik: tx('Kendi uygulaman da ajanlarını kullansın'),
                  metin: tx(
                    'Yazdığın uygulama soru sorar, ajanların yanıtlar. API '
                    'anahtarı almazsın; kendi hesabın kullanılır.',
                  ),
                  adimlar: [
                    (
                      tx('Projeni seç'),
                      tx(
                        'Ne yapsın istediğini yaz; bağlantı kodunu ajan ekler.',
                      ),
                    ),
                    (
                      tx('İzin ver'),
                      tx('Uygulama ilk bağlandığında Atölye sana sorar.'),
                    ),
                    (
                      tx('Modelini değiştir'),
                      tx('Listede uygulamaya dokun; ajanını ve modelini seç.'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (_hata case final e?)
                  ayarNotu(
                    context,
                    tx('Liste yenilenemedi: {e}', {'e': e}),
                    renk: Theme.of(context).colorScheme.error,
                  ),
                if (l.isNotEmpty)
                  AyarGrubu(null, [for (final x in l) _satir(x)]),
                // Yeni sohbet yalnız uygulamanın açık olduğu makinede başlar.
                if (c.yetenek('dis_ajan') && identical(c, c.ana))
                  AyarGrubu(tx('Kendi uygulaman'), [
                    AyarSatiri(
                      simge: HarfSimgesi(
                        '+',
                        renk: Theme.of(context).colorScheme.primary,
                      ),
                      baslik: tx('Uygulamanı bağla'),
                      aciklama: tx(
                        'Uygulaman ajanlarını ve modellerini kullansın',
                      ),
                      sag: ayarOku,
                      dokun: () => _git(
                        UygulamaBaglaEkrani(calisma: c, kaynak: _kaynak),
                      ),
                    ),
                  ]),
                ayarNotu(
                  context,
                  tx(
                    'Bağladığın uygulama yalnız kendi sohbetlerini görür. İzni '
                    'istediğin an buradan kaldırırsın.',
                  ),
                ),
              ]),
            ),
    );
  }
}

// --------------------------------------------------------------- bir uygulama

/// Bir uygulamanın modeli, ajanlara açtığı araçlar ve yetkisi.
class UygulamaSayfasi extends StatefulWidget {
  const UygulamaSayfasi({
    super.key,
    required this.calisma,
    required this.kaynak,
    required this.paket,
    required this.ilk,
  });
  final Calisma calisma;
  final ModelKaynagi kaynak;
  final String paket;
  final Map<String, dynamic> ilk;

  @override
  State<UygulamaSayfasi> createState() => _UygulamaSayfasiState();
}

class _UygulamaSayfasiState extends State<UygulamaSayfasi> {
  late Map<String, dynamic> x = widget.ilk;

  String get _ad => (x['etiket'] ?? x['paket']) as String;

  Future<void> _yap(String op, Map<String, dynamic> p) async {
    try {
      await widget.calisma.istemci.iste(op, {'paket': widget.paket, ...p});
      final r = await widget.calisma.istemci.iste('dis_istemciler');
      final y = ((r['istemciler'] as List?) ?? const [])
          .cast<Map>()
          .where((e) => e['paket'] == widget.paket)
          .firstOrNull;
      if (mounted && y != null) setState(() => x = y.cast());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tx('Olmadı: {e}', {'e': e}))));
    }
  }

  Future<void> _modelSec() async {
    final y = await modelSecimiAc(
      context,
      kaynak: widget.kaynak,
      secim: UygulamaSecimi.oku(x),
      baslik: tx('Uygulama hangi modeli kullansın?'),
      uygulamaSecsin: (x['ajan'] ?? x['model']) != null,
    );
    if (y == null) return;
    await _yap('dis_istemci_model', y.istek);
    final s = UygulamaSecimi.oku(x);
    if (s.ajan case final a? when s.makine == null) {
      await widget.kaynak.c.modelleriYukle(a); // varsayılan modelin adı için
      if (mounted) setState(() {});
    }
  }

  Future<bool> _sor(String baslik, String metin, String evet) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(baslik),
          content: Text(metin),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tx('Vazgeç')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(evet),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _araclar(bool acik) async {
    if (acik &&
        !await _sor(
          tx('{ad} bilgisayarını kullanabilsin mi?', {'ad': _ad}),
          tx(
            '{ad} ajana komut çalıştırtabilir, bütün dosyalarını okutup değiştirtebilir '
            've ajanın sorduğu onayları kendisi yanıtlar.',
            {'ad': _ad},
          ),
          tx('İzin ver'),
        )) {
      return;
    }
    await _yap('dis_istemci_araclar', {'acik': acik});
  }

  Future<void> _kaldir() async {
    if (!await _sor(
      tx('{ad} bağlantısı kaldırılsın mı?', {'ad': _ad}),
      tx(
        '{ad} köprüye bir daha bağlanamaz, açık sohbetleri silinir. '
        'Yeniden bağlanmak isterse izin yine sorulur.',
        {'ad': _ad},
      ),
      tx('Kaldır'),
    )) {
      return;
    }
    try {
      await widget.calisma.istemci.iste('dis_istemci_kaldir', {
        'paket': widget.paket,
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Kaldırılamadı: {e}', {'e': e}))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.calisma;
    final r = Theme.of(context).colorScheme;
    final s = UygulamaSecimi.oku(x);
    final araclar = [
      for (final a in (x['ajan_araclari'] as List?) ?? const [])
        (a as Map).cast<String, dynamic>(),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(_ad)),
      body: ayarSayfasi(context, [
        if (c.yetenek('dis_ajan') && s.ajan != null)
          AyarGrubu(tx('Uygulamanın modeli'), [
            AyarSatiri(
              simge: HarfSimgesi.ajan(s.ajan!),
              baslik: s.modelYazisi(c),
              aciklama: [
                ajanKisaAdi(s.ajan!),
                ?s.makineAd,
                if (s.effort != null)
                  tx('düşünme: {x}', {
                    'x': effortAdi(c, s.effort!).toLowerCase(),
                  }),
                tx('değiştir'),
              ].join(' · '),
              sag: ayarOku,
              dokun: _modelSec,
            ),
          ]),
        if (araclar.isNotEmpty) ...[
          AyarGrubu(tx('Ajanlar da uygulamayı kullansın'), [
            for (final a in araclar)
              AyarSatiri(
                baslik: '${a['baslik']}',
                aciklama: a['acik'] != true
                    ? tx('Kapalı')
                    : a['siler'] == true
                    ? tx('Sormadan · geri alınamaz')
                    : a['okur'] == true
                    ? tx('Sormadan · yalnız okur')
                    : tx('Sormadan'),
                sag: ayarAnahtari(
                  a['acik'] == true,
                  (v) => _yap('dis_istemci_arac', {'arac': a['ad'], 'acik': v}),
                ),
              ),
          ]),
          ayarNotu(
            context,
            tx(
              'Açtıkların Atölye\'deki yeni sohbetlerinde çalışır; uygulama '
              'açık olmalı.',
            ),
          ),
        ],
        if (c.yetenek('dis_araclar'))
          AyarGrubu(tx('Yetki'), [
            AyarSatiri(
              baslik: tx('Komut çalıştırabilsin, dosyalarıma erişebilsin'),
              aciklama: tx(
                'Kapalıyken yalnız metinle çalışır ve web\'de arar.',
              ),
              sag: ayarAnahtari(x['araclar'] == true, _araclar),
            ),
          ]),
        const SizedBox(height: 18),
        Center(
          child: TextButton(
            onPressed: _kaldir,
            style: TextButton.styleFrom(foregroundColor: r.error),
            child: Text(tx('Bağlantıyı kaldır')),
          ),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ uygulamanı bağla

/// Kullanıcının kendi uygulamasına bağlantıyı bir ajana ekletir.
class UygulamaBaglaEkrani extends StatefulWidget {
  const UygulamaBaglaEkrani({
    super.key,
    required this.calisma,
    required this.kaynak,
  });
  final Calisma calisma;
  final ModelKaynagi kaynak;

  @override
  State<UygulamaBaglaEkrani> createState() => _UygulamaBaglaEkraniState();
}

class _UygulamaBaglaEkraniState extends State<UygulamaBaglaEkrani> {
  final _ne = TextEditingController();
  List<Map<String, dynamic>>? _projeler;
  Map<String, dynamic>? _proje;
  var _hepsi = false, _calisiyor = false;
  String? _hata;
  late var _secim = UygulamaSecimi(ajan: _ilkAjan), _kod = _secim;

  Calisma get c => widget.calisma;
  String? get _ilkAjan =>
      c.ajanlar.where(ajanHazir).map((a) => '${a['ad']}').firstOrNull;

  @override
  void initState() {
    super.initState();
    _yukle();
    _kodunModelleri();
    c.addListener(_ajanlaraBak);
  }

  void _kodunModelleri() {
    if (_kod.ajan case final a?) {
      c.modelleriYukle(a).then((_) => mounted ? setState(() {}) : null);
    }
  }

  /// Sayfa açılırken hazır ajan yoktu; girişi yapılınca ya da köprü
  /// bağlanınca seçilir.
  void _ajanlaraBak() {
    final a = _ilkAjan;
    if (_kod.ajan != null || a == null || !mounted) return;
    setState(() => _kod = UygulamaSecimi(ajan: a));
    _kodunModelleri();
  }

  @override
  void dispose() {
    c.removeListener(_ajanlaraBak);
    _ne.dispose();
    super.dispose();
  }

  Future<void> _yukle() async {
    try {
      final r = await c.istemci.iste('uygulama_projeleri');
      if (!mounted) return;
      final l = [
        for (final p in (r['projeler'] as List?) ?? const [])
          (p as Map).cast<String, dynamic>(),
      ];
      setState(() {
        // Türü tanınanlar önce; her bölümde son çalışılan üstte kalır.
        _projeler = [
          ...l.where((p) => p['tur'] != null),
          ...l.where((p) => p['tur'] == null),
        ];
        _proje = _projeler!.firstOrNull;
        _hata = null;
      });
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  static String _turu(Map<String, dynamic> p) {
    final h = ((p['hedefler'] as List?) ?? const []).cast<String>();
    final masaustu = h.any(const {'linux', 'windows', 'macos'}.contains);
    final yerler = [
      if (h.contains('android')) 'Android',
      if (h.contains('ios')) 'iOS',
      if (masaustu) tx('masaüstü'),
      if (h.contains('web')) 'web',
    ];
    return [
      p['tur'] as String? ?? tx('Klasör'),
      if (yerler.isNotEmpty) yerler.join(', '),
    ].join(' · ');
  }

  /// Açılan ama seçimi ulaşmayan sohbet: yeniden denenince ikincisi açılmaz.
  ((String?, String, String?, String?), Sohbet)? _acilan;

  Future<void> _ekle() async {
    final p = _proje, kod = _kod;
    if (p == null || kod.ajan == null) return;
    setState(() {
      _calisiyor = true;
      _hata = null;
    });
    final gezici = Navigator.of(context);
    try {
      await c.istemci.iste('dis_on_secim', _secim.istek);
      final istenen = (kod.ajan, '${p['yol']}', kod.model, kod.effort);
      if (_acilan?.$1 != istenen) {
        _acilan = (
          istenen,
          await c.yeniOturum(
            ajan: kod.ajan!,
            cwd: '${p['yol']}',
            model: kod.model,
            effort: kod.effort,
          ),
        );
      }
      final s = _acilan!.$2;
      // Yönerge ve izin kartı bu sohbete gider.
      await c.istemci.iste('dis_on_secim', {..._secim.istek, 'sohbet': s.id});
      final ne = _ne.text.trim();
      final istek = ne.isEmpty
          ? tx('Uygulamayı Atölye\'ye bağla')
          : tx('Uygulamayı Atölye\'ye bağla: {ne}', {'ne': ne});
      gezici.popUntil((r) => r.isFirst);
      try {
        await s.gonder(istek);
      } catch (e) {
        s.ulasmadi(istek, e); // yazma kutusunda kalsın
      }
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    } finally {
      if (mounted) setState(() => _calisiyor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final l = _projeler;
    final gorunen = _hepsi || l == null || l.length <= 4
        ? l
        : [
            ...l.take(3),
            if (_proje != null && !l.take(3).contains(_proje)) _proje!,
          ];
    return Scaffold(
      appBar: AppBar(title: Text(tx('Uygulamanı bağla'))),
      body: ayarSayfasi(context, [
        if (gorunen == null) ...[
          AyarBasligi(tx('Hangi proje?')),
          if (_hata == null)
            const LinearProgressIndicator(minHeight: 2)
          else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () {
                  setState(() => _hata = null);
                  _yukle();
                },
                child: Text(tx('Yeniden dene')),
              ),
            ),
        ] else if (gorunen.isEmpty)
          ayarNotu(
            context,
            tx('Bu makinede proje yok. Önce yeni bir proje aç.'),
          )
        else
          AyarGrubu(tx('Hangi proje?'), [
            for (final p in gorunen)
              AyarSatiri(
                simge: HarfSimgesi('${p['ad']}'),
                baslik: '${p['ad']}',
                aciklama: _turu(p),
                sag: identical(p, _proje)
                    ? Icon(Icons.check_rounded, size: 20, color: r.primary)
                    : null,
                dokun: () => setState(() => _proje = p),
              ),
            if (gorunen.length < l!.length)
              InkWell(
                onTap: () => setState(() => _hepsi = true),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  child: Text(
                    tx('{n} proje daha', {'n': l.length - gorunen.length}),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      letterSpacing: 0,
                      fontWeight: FontWeight.w600,
                      color: r.primary,
                    ),
                  ),
                ),
              ),
          ]),
        AyarBasligi(tx('Ne yapsın?')),
        TextField(
          controller: _ne,
          minLines: 1,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(fontSize: 14.5, letterSpacing: 0),
          decoration: InputDecoration(
            hintText: tx('Notu özetlesin, bir de başlık önersin'),
            filled: true,
            fillColor: r.surfaceContainer,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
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
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (ad, istek) in [
              (tx('Özetle'), tx('Seçili metni özetlesin')),
              (tx('Soru sor'), tx('İçerik hakkında soru sorulabilsin')),
              (tx('Metni düzelt'), tx('Yazım ve anlatımı düzeltsin')),
              (tx('Sohbet'), tx('Uygulamanın içinde sohbet sayfası olsun')),
            ])
              ActionChip(
                label: Text(ad),
                labelStyle: const TextStyle(fontSize: 13, letterSpacing: 0),
                backgroundColor: Theme.of(context).colorScheme.surface,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  final t = _ne.text.trim();
                  if (t.contains(istek)) return;
                  _ne.text = t.isEmpty ? istek : '$t, $istek';
                },
              ),
          ],
        ),
        AyarBasligi(tx('Uygulama hangi modeli kullansın?')),
        ModelSecici(
          kaynak: widget.kaynak,
          secim: _secim,
          degisti: (s) => setState(() => _secim = s),
        ),
        if (_kod.ajan != null)
          AyarGrubu(tx('Kodu kim eklesin?'), [
            AyarSatiri(
              simge: HarfSimgesi.ajan(_kod.ajan!),
              baslik: '${ajanKisaAdi(_kod.ajan!)} · ${_kod.modelYazisi(c)}',
              aciklama: tx('Projeyi açıp bağlantıyı yazar'),
              sag: ayarOku,
              dokun: () async {
                final y = await modelSecimiAc(
                  context,
                  kaynak: widget.kaynak,
                  secim: _kod,
                  baslik: tx('Kodu kim eklesin?'),
                  makineler: false,
                );
                if (y == null || !mounted) return;
                setState(() => _kod = y);
                _kodunModelleri();
              },
            ),
          ])
        else
          ayarNotu(
            context,
            tx(
              'Kodu projene yazacak bir ajan gerekiyor: önce Ayarlar › Ajanlar\'dan birine giriş yap.',
            ),
          ),
        if (_hata case final e?) ayarNotu(context, e, renk: r.error),
        const SizedBox(height: 16),
        FilledButton(
          onPressed:
              _calisiyor ||
                  _proje == null ||
                  _kod.ajan == null ||
                  _secim.ajan == null
              ? null
              : _ekle,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(46),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: _calisiyor
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(tx('Projeme ekle')),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: _secim.ajan == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => OrnekKodEkrani(
                      secim: _secim,
                      kaydet: () =>
                          c.istemci.iste('dis_on_secim', _secim.istek),
                    ),
                  ),
                ),
          child: Text(tx('Kendim yazacağım, örnek kodu göster')),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ örnek kod

const _belge = 'https://github.com/07erkanoz/kodlama/blob/main/sdk/BELGE.md';

class OrnekKodEkrani extends StatefulWidget {
  const OrnekKodEkrani({super.key, required this.secim, required this.kaydet});
  final UygulamaSecimi secim;

  /// Seçilen model, bağlanacak ilk uygulamaya yazılsın.
  final Future<void> Function() kaydet;

  @override
  State<OrnekKodEkrani> createState() => _OrnekKodEkraniState();
}

class _OrnekKodEkraniState extends State<OrnekKodEkrani> {
  var _dil = 0;

  String? _hata; // seçilen model kaydedilemedi

  @override
  void initState() {
    super.initState();
    _kaydet();
  }

  Future<void> _kaydet() async {
    String? hata;
    try {
      await widget.kaydet();
    } catch (e) {
      hata = '$e';
    }
    if (mounted) setState(() => _hata = hata);
  }

  List<(String, String)> get _kodlar => [
    (
      'Flutter',
      '''
# pubspec.yaml
dependencies:
  atolye_baglanti:
    git:
      url: https://github.com/07erkanoz/kodlama.git
      path: sdk/atolye_baglanti

// Dart
final atolye = Atolye(
  tanitim: const AtolyeTanitim(
    ad: '${tx('Notlarım')}',
    kimlik: 'com.ornek.notlarim',
    aciklama: '${tx('Notları özetler')}',
  ),
  depo: GizliDepom(), // ${tx('anahtarı güvenli yerde sakla')}
);

if (!await atolye.bagli) await atolye.baglan();
final y = await atolye.sor('${tx('Şu notu özetle')}: \$metin');
print(y.metin);''',
    ),
    (
      'Python',
      '''
# pip install websockets
# ${tx('sdk/python/atolye_baglanti.py dosyasını projene kopyala')}
from atolye_baglanti import Atolye

a = Atolye("${tx('Notlarım')}", "com.ornek.notlarim",
           aciklama="${tx('Notları özetler')}")
if not a.bagli:
    a.baglan()
print(a.sor(f"${tx('Şu notu özetle')}: {metin}"))''',
    ),
    (
      'Node.js',
      '''
import { readFileSync } from "node:fs";
import { homedir } from "node:os";

// ${tx('Köprünün portu; ileti sırası BELGE.md’de')}
const port = readFileSync(homedir() + "/.atolye/kopru.port", "utf8").trim();
const ws = new WebSocket("ws://127.0.0.1:" + port);

ws.onopen = () => ws.send(JSON.stringify({
  no: 1, op: "izin_iste",
  ad: "${tx('Notlarım')}", kimlik: "com.ornek.notlarim",
  aciklama: "${tx('Notları özetler')}",
}));
ws.onmessage = (e) => {
  const y = JSON.parse(e.data);
  if (y.hata) throw new Error(y.kod + ": " + y.hata);
  sakla(y.sonuc.token); // ${tx('sonra bununla bağlan ve tek_tur gönder')}
};''',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final kod = _kodlar[_dil].$2.trim();
    return Scaffold(
      appBar: AppBar(title: Text(tx('Örnek kod'))),
      body: ayarSayfasi(context, [
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (i, (ad, _)) in _kodlar.indexed)
              ChoiceChip(
                label: Text(ad),
                labelStyle: const TextStyle(fontSize: 13, letterSpacing: 0),
                showCheckmark: false,
                selectedColor: r.primaryContainer,
                backgroundColor: Theme.of(context).colorScheme.surface,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                selected: i == _dil,
                onSelected: (_) => setState(() => _dil = i),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: r.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: r.outlineVariant),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(14),
            child: SelectableText(
              kod,
              style: monospace.copyWith(fontSize: 12.5, height: 1.45),
            ),
          ),
        ),
        if (_hata case final e?) ...[
          ayarNotu(
            context,
            tx('Seçtiğin model kaydedilemedi: {e}', {'e': e}),
            renk: r.error,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _kaydet,
              child: Text(tx('Yeniden dene')),
            ),
          ),
        ] else
          ayarNotu(
            context,
            tx(
              'Koda ajan ya da model yazman gerekmez: uygulama bağlanınca '
              'seçtiğin model kullanılır, sonra buradan değiştirirsin.',
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: kod));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(tx('Kopyalandı'))));
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: Text(tx('Kopyala')),
            ),
            OutlinedButton.icon(
              onPressed: () => launchUrl(
                Uri.parse(_belge),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: Text(tx('Bütün belge')),
            ),
          ],
        ),
      ]),
    );
  }
}
