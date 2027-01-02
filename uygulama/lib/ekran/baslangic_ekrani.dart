import 'package:flutter/material.dart';

import '../arayuz/tema.dart';
import '../arayuz/huawei_karti.dart';
import '../arayuz/gemini_anahtari.dart';
import '../arayuz/uzak_klasor_secici.dart';
import '../arayuz/ajan_ayarlari.dart';
import '../arayuz/mesaj_kutusu.dart';
import '../arayuz/ortak.dart';
import '../arayuz/yanki/yanki_paneli.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/kopru_istemci.dart';
import '../servis/masaustu_kopru.dart';
import '../servis/pano.dart';
import '../servis/termux.dart';
import 'canli_masaustu.dart';
import 'dosyalar.dart';
import 'terminal_sayfasi.dart';
import 'claude_sohbetleri.dart';
import 'klonla_penceresi.dart';
import 'kurulum_paneli.dart';
import '../model/yol.dart';

/// Oturum seçili değilken açılan ekran: proje ve ajan seçilir, ilk mesaj
/// yazılır, gönderince oturum açılır ve iş başlar. Altında projeler ve
/// son oturumlar.
class BaslangicEkrani extends StatefulWidget {
  const BaslangicEkrani({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<BaslangicEkrani> createState() => _BaslangicEkraniState();
}

class _BaslangicEkraniState extends State<BaslangicEkrani> {
  final _yazi = TextEditingController();

  /// Paylaş menüsünden gelen, ilk mesajla gönderilecek dosyalar.
  final _paylasilan = <({String ad, String yol, int boyut})>[];

  /// Yapıştırılan resim ya da dosyalar da ilk mesajla gider.
  void _yapistirilan(List<PanoDosyasi> dosyalar) => setState(
    () => _paylasilan.addAll(
      dosyalar.where((d) => !_paylasilan.any((v) => v.yol == d.yol)),
    ),
  );

  @override
  void initState() {
    super.initState();
    _yazi.text = widget.calisma.taslaklar['']?.metin ?? '';
    _yazi.addListener(() => widget.calisma.taslakYaz('', _yazi.text));
    widget.calisma.paylasim.addListener(_paylasimiAl);
    WidgetsBinding.instance.addPostFrameCallback((_) => _paylasimiAl());
  }

  @override
  void dispose() {
    widget.calisma.paylasim.removeListener(_paylasimiAl);
    super.dispose();
  }

  void _paylasimiAl() {
    final p = widget.calisma.paylasim.value;
    if (p == null || !mounted || widget.calisma.secili != null) return;
    widget.calisma.paylasim.value = null;
    setState(() {
      if (p.metin.trim().isNotEmpty) _yazi.text = p.metin.trim();
      _paylasilan
        ..clear()
        ..addAll([
          for (final d in p.dosyalar) (ad: d.ad, yol: d.yol, boyut: d.boyut),
        ]);
    });
  }

  String? _proje;
  String? _ajan;
  String _mod = 'otomatik';
  String? _model;
  String? _effort;

  /// Boşsa bu cihaz; değilse kayıtlı SSH sunucusunun adı.
  String? _sunucu;
  String? _uzakKlasor;

  Map<String, dynamic>? get _seciliSunucu =>
      c.sunucular.where((s) => s['ad'] == _sunucu).firstOrNull;
  bool _gonderiliyor = false;

  Calisma get c => widget.calisma;

  /// İzin kipi en son hangi proje için yüklendi ("sunucu:klasör" ya da yol).
  String? _kipProjesi;

  /// Seçili projenin kayıtlı izin kipini yükler (proje değişince bir kez).
  void _projeKipiniYukle() {
    if (!c.yetenek('proje_izni')) return;
    final sunucu = _seciliSunucu;
    final proje = _seciliProje;
    final anahtar = sunucu != null
        ? '${sunucu['ad']}:${_uzakKlasorFor(sunucu)}'
        : proje;
    if (anahtar == null || anahtar == _kipProjesi) return;
    _kipProjesi = anahtar;
    c.istemci
        .iste('proje_izni', {
          if (sunucu != null) 'sunucu': sunucu['ad'],
          if (sunucu != null) 'uzak_klasor': _uzakKlasorFor(sunucu),
          if (sunucu == null) 'cwd': proje,
        })
        .then((r) {
          final mod = r['mod'] as String?;
          if (mod != null && mounted && _kipProjesi == anahtar) {
            setState(() => _mod = mod);
          }
        })
        .catchError((_) {});
  }

  List<String> get _kuruluAjanlar => [
    for (final a in c.ajanlar)
      if (ajanHazir(a)) a['ad'] as String,
  ];

  String? get _seciliProje {
    if (_proje != null && c.projeler.any((p) => p['yol'] == _proje)) {
      return _proje;
    }
    return c.projeler.isNotEmpty ? c.projeler.first['yol'] as String : null;
  }

  String? get _seciliAjan {
    final kurulu = _kuruluAjanlar;
    if (_ajan != null && kurulu.contains(_ajan)) return _ajan;
    return kurulu.isNotEmpty ? kurulu.first : null;
  }

  Future<void> _ajanSec(String v) async {
    final a = c.ajanlar.where((x) => x['ad'] == v).firstOrNull;
    // Gemini seçildi ama anahtarı yok: seçince sorulur, girilince seçilir.
    if (a?['api'] == true && a?['giris'] != true) {
      if (!await geminiAnahtariGir(context, c) || !mounted) return;
    }
    setState(() {
      if (v != _ajan) {
        _model = null;
        _effort = null;
      }
      _ajan = v;
    });
  }

  Future<void> _gonder() async {
    final metin = _yazi.text.trim();
    var proje = _seciliProje;
    final ajan = _seciliAjan;
    final sunucu = _seciliSunucu;
    if (metin.isEmpty && _paylasilan.isEmpty || ajan == null || _gonderiliyor)
      return;
    setState(() => _gonderiliyor = true);
    if (sunucu == null && proje == null) {
      // Hiç proje yok (yeni kurulum): ilk iş için kendiliğinden bir klasör.
      try {
        proje = await c.projeOlustur(tx('ilk-projem'));
      } catch (e) {
        if (!mounted) return;
        setState(() => _gonderiliyor = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Oluşturulamadı: {e}', {'e': e}))),
        );
        return;
      }
      if (!mounted) return;
    }
    final a = c.ayarlar;
    final yanki = _yankiAcik(ajan);
    try {
      await c.hizliBaslat(
        ajan: ajan,
        cwd: proje ?? '',
        metin: metin,
        mod: _mod,
        hatirla: true,
        model: yanki ? YankiSecimi.varsayilan(a).ajanModel : _model,
        effort: yanki ? YankiSecimi.varsayilan(a).ajanEffort : _effort,
        yanki: yanki,
        sunucu: sunucu?['ad'] as String?,
        uzakKlasor: sunucu == null ? null : _uzakKlasorFor(sunucu),
        yerelEkler: List.of(_paylasilan),
      );
      c.taslakYaz('', ''); // gönderildi: başlangıç ekranına geri gelmesin
      _paylasilan.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Başlatılamadı: {e}', {'e': e}))),
        );
      }
    } finally {
      if (mounted) setState(() => _gonderiliyor = false);
    }
  }

  /// Yankı modu yalnız Codex seçiliyken ve köprü destekliyorsa.
  bool _yankiAcik(String? ajan) =>
      ajan == 'codex' && c.ayarlar.yanki && c.yetenek('asistan');

  List<Widget> _yankiCipleri(String? ajan) {
    if (ajan != 'codex' || !c.yetenek('asistan')) return const [];
    final a = c.ayarlar;
    return [
      FilterChip(
        avatar: const Icon(Icons.graphic_eq_rounded, size: 16),
        label: const Text('Yankı'),
        tooltip: tx('Sesle konuş; rolleri sen seçersin'),
        selected: a.yanki,
        visualDensity: VisualDensity.compact,
        onSelected: (v) => setState(() => a.yanki = v),
      ),
      if (a.yanki)
        yankiCipi(
          calisma: c,
          altBaslik: tx('Yeni Yankı ve Asistan oturumlarının seçimleri'),
          secim: () => YankiSecimi.varsayilan(a),
          degisti: (yeni) async => setState(() => yeni.kaydet(a)),
        ),
    ];
  }

  Future<void> _klonla() async {
    final yol = await klonlaPenceresi(context, c);
    if (yol != null && mounted) setState(() => _proje = yol);
  }

  /// Seçili sunucuda çalışılacak klasör: bu ekranda seçilen, yoksa o
  /// sunucuda en son seçilen, yoksa sunucunun varsayılanı.
  String _uzakKlasorFor(Map<String, dynamic> s) =>
      _uzakKlasor ??
      c.ayarlar.sonUzakKlasor(s['ad'] as String) ??
      s['klasor'] as String? ??
      '~';

  static String _klasorAdi(String yol) {
    final parca = yol.yolParcalari.toList();
    return parca.isEmpty ? '/' : parca.last;
  }

  /// Yer (cihaz + klasör) ve ajan seçici sığarsa tek satırda.
  /// Yan yana sığmazlarsa (Fold'un açık ekranı, beş ajan, büyük yazı) ajanlar
  /// alt satıra iner: makine ve proje adları ezilmez.
  Widget _yerVeAjan({required List<Widget> yer, required Widget ajan}) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 10,
    runSpacing: 8,
    children: [
      Row(mainAxisSize: MainAxisSize.min, children: yer),
      ajan,
    ],
  );

  Future<void> _uzakKlasorSec() async {
    final s = _seciliSunucu;
    if (s == null) return;
    final v = await uzakKlasorSec(context, c, s, _uzakKlasorFor(s));
    if (v != null && mounted) {
      c.ayarlar.sonUzakKlasorYaz(s['ad'] as String, v);
      setState(() => _uzakKlasor = v);
    }
  }

  Future<void> _ajanKur(String ajan) => ajanKur(context, c, ajan);

  Future<void> _yeniProje() async {
    final ad = TextEditingController();
    final sonuc = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Yeni proje')),
        content: TextField(
          controller: ad,
          autofocus: true,
          decoration: InputDecoration(hintText: tx('proje-adi')),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, ad.text),
            child: Text(tx('Oluştur')),
          ),
        ],
      ),
    );
    if (sonuc == null || sonuc.trim().isEmpty) return;
    try {
      final yol = await c.projeOlustur(sonuc.trim());
      if (mounted) setState(() => _proje = yol);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Oluşturulamadı: {e}', {'e': e}))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final bagli = c.baglanti == BaglantiDurumu.bagli;
        // Kenar çubuğundaki bir grubun "Bu projede yeni oturum"u: o proje seçili gelir.
        final istenen = c.istenenProje;
        if (istenen != null) {
          c.istenenProje = null;
          _sunucu = istenen.sunucu;
          _uzakKlasor = istenen.uzakKlasor;
          if (istenen.cwd != null) _proje = istenen.cwd;
        }
        final proje = _seciliProje;
        final ajan = _seciliAjan;
        final projeAdi = proje?.yolAdi ?? tx('Proje seç');
        final sunucu = _seciliSunucu;
        if (bagli) _projeKipiniYukle();
        return LayoutBuilder(
          builder: (context, kisit) {
            final dar = kisit.maxWidth < 600;
            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                16,
                dar ? 24 : kisit.maxHeight * .12,
                16,
                32,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (c.kopruEski) ...[
                        _KopruUyarisi(calisma: c),
                        const SizedBox(height: 20),
                      ],
                      Text(
                        tx('Ne üzerinde çalışalım?'),
                        textAlign: dar ? TextAlign.start : TextAlign.center,
                        style:
                            (dar
                                    ? t.textTheme.headlineSmall
                                    : t.textTheme.headlineMedium)
                                ?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -.5,
                                ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        // Köprü bu telefonun Termux'unda mı, bu bilgisayarda mı,
                        // başka bir makinede mi: yazı ona göre.
                        bagli
                            ? (c.profil != null
                                  ? tx(
                                      'Bir proje seç, ne istediğini yaz. Ajan {makine} makinesindeki dosyalarda çalışır; Otomatik biçimde yalnız riskli işler için onayın istenir.',
                                      {'makine': c.profilAdi},
                                    )
                                  : Termux.destekleniyor
                                  ? tx(
                                      'Bir proje seç, ne istediğini yaz. Ajan telefonundaki dosyalarda çalışır; Otomatik biçimde yalnız riskli işler için onayın istenir.',
                                    )
                                  : tx(
                                      'Bir proje seç, ne istediğini yaz. Ajan bu bilgisayardaki dosyalarda çalışır; Otomatik biçimde yalnız riskli işler için onayın istenir.',
                                    ))
                            : c.termuxKoprusu
                            ? tx(
                                'Köprüye bağlanılıyor… Termux\'ta "atolye-kopru" çalışıyor olmalı.',
                              )
                            : tx('Köprüye bağlanılıyor…'),
                        textAlign: dar ? TextAlign.start : TextAlign.center,
                        style: t.textTheme.bodyMedium?.copyWith(
                          color: r.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 22),
                      if (!bagli && c.kopruUyanmadi) ...[
                        KopruUyanmadiKarti(calisma: c),
                        const SizedBox(height: 16),
                      ],
                      if (bagli && c.yetenek('asistan')) ...[
                        _AsistanKarti(calisma: c),
                        const SizedBox(height: 16),
                      ],
                      _yerVeAjan(
                        yer: [
                          // Birden çok köprü: hangi makinenin Atölye'sinde.
                          if (c.makineListesi.length > 1) ...[
                            Flexible(
                              child: SecimCipi<String>(
                                simge: Icon(
                                  c.etkinMakine == 'yerel'
                                      ? Icons.smartphone_outlined
                                      : Icons.hub_outlined,
                                ),
                                etiket: c.makineAdi(c.etkinMakine),
                                ipucu: tx('Hangi makinede'),
                                secili: c.etkinMakine,
                                secenekler: [
                                  for (final (id, ad) in c.makineListesi)
                                    (
                                      id,
                                      ad,
                                      id == 'yerel'
                                          ? tx('Bu cihazın köprüsü')
                                          : tx('Atölye köprüsü (SSH tüneli)'),
                                      true,
                                    ),
                                ],
                                secildi: (v) {
                                  setState(() {
                                    _sunucu = null;
                                    _uzakKlasor = null;
                                    _proje = null;
                                  });
                                  c.profilSec(v == 'yerel' ? null : v);
                                },
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (c.sunucular.isNotEmpty) ...[
                            Flexible(
                              child: SecimCipi<String>(
                                simge: Icon(
                                  sunucu == null
                                      ? Icons.smartphone
                                      : Icons.dns_outlined,
                                ),
                                etiket: sunucu == null
                                    ? (c.makineListesi.length > 1
                                          ? tx('Köprünün makinesi')
                                          : c.buCihazAdi)
                                    : sunucu['ad'] as String,
                                ipucu: tx('Nerede çalışsın'),
                                secili: _sunucu ?? '',
                                secenekler: [
                                  (
                                    '',
                                    c.makineListesi.length > 1
                                        ? tx('Köprünün makinesi')
                                        : c.buCihazAdi,
                                    c.termuxKoprusu
                                        ? tx('Termux içinde')
                                        : c.kopruBuTelefonda
                                        ? tx('Bu cihazda')
                                        : tx('Bu bilgisayarda'),
                                    true,
                                  ),
                                  for (final s in c.sunucular)
                                    (
                                      s['ad'] as String,
                                      s['ad'] as String,
                                      'SSH · ${s['host']}',
                                      true,
                                    ),
                                ],
                                secildi: (v) => setState(() {
                                  _sunucu = v.isEmpty ? null : v;
                                  _uzakKlasor = null;
                                }),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: sunucu != null
                                ? ActionChip(
                                    avatar: const Icon(
                                      Icons.folder_outlined,
                                      size: 15,
                                    ),
                                    tooltip: _uzakKlasorFor(sunucu),
                                    label: Text(
                                      _klasorAdi(_uzakKlasorFor(sunucu)),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onPressed: _uzakKlasorSec,
                                  )
                                : SecimCipi<String>(
                                    simge: const Icon(Icons.folder_outlined),
                                    etiket: projeAdi,
                                    ipucu: tx('Proje'),
                                    secili: proje,
                                    secenekler: [
                                      for (final p in c.projeler)
                                        (
                                          p['yol'] as String,
                                          p['ad'] as String,
                                          goreliZaman(p['degisme'] as num?),
                                          true,
                                        ),
                                      ('+', tx('+ Yeni proje…'), null, true),
                                      (
                                        'klon',
                                        tx('⇣ GitHub\'dan klonla…'),
                                        null,
                                        true,
                                      ),
                                    ],
                                    secildi: (v) => v == '+'
                                        ? _yeniProje()
                                        : v == 'klon'
                                        ? _klonla()
                                        : setState(() => _proje = v),
                                  ),
                          ),
                        ],
                        ajan: _AjanSecici(
                          ajanlar: c.ajanlar,
                          termux: c.termuxKoprusu,
                          secili: ajan,
                          sec: _ajanSec,
                          kur: Termux.destekleniyor || c.kopruWindows
                              ? _ajanKur
                              : null,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Builder(
                        builder: (context) {
                          final araclar = ajan == null
                              ? null
                              : ajanAraclari(
                                  calisma: c,
                                  altBaslik: tx('Yeni oturumun ayarları'),
                                  ayar: () => (
                                    ajan: _seciliAjan ?? ajan,
                                    model: _model,
                                    effort: _effort,
                                    mod: _mod,
                                  ),
                                  modelSec: (v) => setState(() {
                                    _model = v;
                                    _effort = uygunEffort(
                                      c,
                                      _seciliAjan ?? ajan,
                                      v,
                                      _effort,
                                    );
                                  }),
                                  effortSec: (v) => setState(() => _effort = v),
                                  modSec: (v) => setState(() => _mod = v),
                                );
                          return MesajKutusu(
                            istemler: widget.calisma.ayarlar.istemler,
                            denetleyici: _yazi,
                            gonder: _gonder,
                            ekler: [for (final d in _paylasilan) d.yol],
                            ekKaldir: (yol) => setState(
                              () =>
                                  _paylasilan.removeWhere((d) => d.yol == yol),
                            ),
                            dosyaYapistir: _yapistirilan,
                            otomatikOdak: !dar,
                            enAzSatir: 4,
                            gonderilebilir:
                                bagli && ajan != null && !_gonderiliyor,
                            ipucu: ajan == null
                                ? tx('Kurulu ajan bulunamadı')
                                : tx('{ajan} için bir görev yaz…', {
                                    'ajan': ajanAdi(ajan),
                                  }),
                            cipler: [
                              ..._yankiCipleri(ajan),
                              if (!_yankiAcik(ajan)) ?araclar?.model,
                            ],
                            sagda: [?araclar?.bicim],
                          );
                        },
                      ),
                      if (uzakMasaustuVar(c) ||
                          dosyalarVar(c) ||
                          terminalMakineleri(c).isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              if (uzakMasaustuVar(c))
                                ListTile(
                                  leading: Icon(
                                    Icons.desktop_windows_outlined,
                                    color: r.primary,
                                  ),
                                  title: Text(
                                    uzakMasaustleri(c).length > 1
                                        ? tx('Bilgisayarı kullan')
                                        : tx('{m} masaüstünü kullan', {
                                            'm': uzakMasaustleri(c).first.$2,
                                          }),
                                  ),
                                  subtitle: Text(
                                    tx(
                                      'Ekranı canlı gör; dokun, sürükle, yaz.',
                                    ),
                                  ),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () => uzakMasaustunuAc(context, c),
                                ),
                              if (uzakMasaustuVar(c) && dosyalarVar(c))
                                const Divider(height: 1),
                              if (dosyalarVar(c))
                                ListTile(
                                  leading: Icon(
                                    Icons.drive_folder_upload_outlined,
                                    color: r.primary,
                                  ),
                                  title: Text(tx('Bilgisayarın dosyaları')),
                                  subtitle: Text(
                                    tx('Dosya gönder, al, aç ve düzenle.'),
                                  ),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () => dosyalariAc(context, c),
                                ),
                              if ((uzakMasaustuVar(c) || dosyalarVar(c)) &&
                                  terminalMakineleri(c).isNotEmpty)
                                const Divider(height: 1),
                              if (terminalMakineleri(c).isNotEmpty)
                                ListTile(
                                  leading: Icon(
                                    Icons.terminal_rounded,
                                    color: r.primary,
                                  ),
                                  title: Text(
                                    terminalMakineleri(c).length > 1
                                        ? tx('Terminali aç')
                                        : tx('{m} terminalini aç', {
                                            'm': terminalMakineleri(c).first.$2,
                                          }),
                                  ),
                                  subtitle: Text(
                                    tx('Komut yaz; çıkınca açık kalır.'),
                                  ),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () => makineTerminaliniAc(context, c),
                                ),
                            ],
                          ),
                        ),
                      ],
                      if (c.projeler.isNotEmpty) ...[
                        const SizedBox(height: 36),
                        _BolumBasligi(
                          tx('Projeler'),
                          sag: Wrap(
                            spacing: 4,
                            children: [
                              TextButton.icon(
                                onPressed: bagli ? _klonla : null,
                                icon: const Icon(
                                  Icons.download_outlined,
                                  size: 16,
                                ),
                                label: Text(tx('Klonla')),
                              ),
                              TextButton.icon(
                                onPressed: bagli ? _yeniProje : null,
                                icon: const Icon(Icons.add, size: 16),
                                label: Text(tx('Yeni')),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        GridView.count(
                          crossAxisCount: dar ? 2 : 3,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: dar ? 2.1 : 2.6,
                          children: [
                            for (final p in c.projeler.take(dar ? 6 : 9))
                              _ProjeKarti(
                                ad: p['ad'] as String,
                                zaman: goreliZaman(p['degisme'] as num?),
                                secili: p['yol'] == proje,
                                oturum: c.oturumlar
                                    .where((o) => o['cwd'] == p['yol'])
                                    .length,
                                bas: () =>
                                    setState(() => _proje = p['yol'] as String),
                              ),
                          ],
                        ),
                      ],
                      if (c.oturumlar.any((o) => o['asistan'] != true)) ...[
                        const SizedBox(height: 32),
                        _BolumBasligi(tx('Son oturumlar')),
                        const SizedBox(height: 8),
                        Card(
                          child: Column(
                            children: [
                              for (final (i, o)
                                  in c.oturumlar
                                      .where((o) => o['asistan'] != true)
                                      .take(5)
                                      .indexed) ...[
                                if (i > 0)
                                  Divider(height: 1, color: r.outlineVariant),
                                ListTile(
                                  leading: AjanRozeti(
                                    ajan: o['ajan'] as String,
                                    calisiyor: o['durum'] == 'calisiyor',
                                  ),
                                  title: Text(
                                    o['baslik'] as String? ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    '${(o['cwd'] as String? ?? '').yolAdi} · ${goreliZaman(o['guncelleme'] as num?)}',
                                    style: TextStyle(color: r.onSurfaceVariant),
                                  ),
                                  trailing: Icon(
                                    Icons.chevron_right,
                                    color: r.onSurfaceVariant,
                                  ),
                                  onTap: () => c.sec(o),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (c.yetenek('claude_oturumlari')) ...[
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => claudeSohbetleriniAc(context, c),
                            icon: const Icon(
                              Icons.desktop_windows_outlined,
                              size: 18,
                            ),
                            label: Text(
                              tx('Bilgisayardaki Claude sohbetlerini sürdür'),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _BolumBasligi extends StatelessWidget {
  const _BolumBasligi(this.metin, {this.sag});
  final String metin;
  final Widget? sag;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    // Dar ekranda ya da büyük yazıda düğmeler alta iner, taşmaz.
    return OverflowBar(
      alignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          metin,
          style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        ?sag,
      ],
    );
  }
}

class _ProjeKarti extends StatelessWidget {
  const _ProjeKarti({
    required this.ad,
    required this.zaman,
    required this.secili,
    required this.oturum,
    required this.bas,
  });

  final String ad;
  final String zaman;
  final bool secili;
  final int oturum;
  final VoidCallback bas;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Material(
      color: secili
          ? r.primaryContainer.withValues(alpha: .5)
          : r.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: secili ? r.primary : r.outlineVariant,
          width: secili ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: bas,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: r.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.folder_rounded,
                  size: 18,
                  color: secili ? r.primary : r.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ad,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      oturum == 0
                          ? zaman
                          : oturum == 1
                          ? tx('{z} · 1 oturum', {'z': zaman})
                          : tx('{z} · {n} oturum', {'z': zaman, 'n': oturum}),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.bodySmall?.copyWith(
                        color: r.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Telefondaki köprü bu uygulamadan eskiyse: tek dokunuşla güncelle.
class _KopruUyarisi extends StatelessWidget {
  const _KopruUyarisi({required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF59E0B).withValues(alpha: .12),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: .5),
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.system_update, color: Color(0xFFF59E0B)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              calisma.profil != null
                  ? tx(
                      '{makine} makinesindeki köprü eski ({v}). Bu cihazdaki sürümle güncelle.',
                      {'makine': calisma.profilAdi, 'v': calisma.kopruSurumu},
                    )
                  : MasaustuKopru.destekleniyor
                  ? tx(
                      'Bu bilgisayardaki köprü eski ({v}); uygulama güncellendi ama eski köprü hâlâ çalışıyor. Güncelle deyince yeni sürümle yeniden başlar, oturumlar kaldığı yerden sürer.',
                      {'v': calisma.kopruSurumu},
                    )
                  : calisma.linuxta
                  ? tx('Bu cihazdaki köprü eski ({v}). Güncelle.', {
                      'v': calisma.kopruSurumu,
                    })
                  : tx(
                      'Termux\'taki köprü eski ({v}). Model ve düşünme seçimi, araç listesi gibi yeni özellikler için güncelle.',
                      {'v': calisma.kopruSurumu},
                    ),
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurface),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed:
                calisma.kopruGuncelleniyor ||
                    (!Termux.destekleniyor &&
                        !MasaustuKopru.destekleniyor &&
                        calisma.profil == null)
                ? null
                : () async {
                    if (calisma.profil != null) {
                      try {
                        await calisma.uzakKopruyuGuncelle();
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                tx('Güncellenemedi: {e}', {'e': e}),
                              ),
                            ),
                          );
                        }
                      }
                      return;
                    }
                    final tamam = await calisma.kopruyuGuncelle();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            tamam
                                ? tx('Köprü güncellendi.')
                                : tx(
                                    'Güncellenemedi; Ayarlar → Köprü → "Kurulumu yeniden çalıştır".',
                                  ),
                          ),
                        ),
                      );
                    }
                  },
            child: calisma.kopruGuncelleniyor
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(tx('Güncelle')),
          ),
        ],
      ),
    );
  }
}

/// Kutunun üstündeki küçük ajan anahtarı: `[C Claude | X Codex]`. Kurulu
/// olmayan ajan soluk görünür; dokununca kurulumu önerir.
class _AjanSecici extends StatelessWidget {
  const _AjanSecici({
    required this.ajanlar,
    required this.secili,
    required this.sec,
    required this.termux,
    this.kur,
  });

  final List<Map<String, dynamic>> ajanlar;
  final bool termux;
  final String? secili;
  final void Function(String) sec;
  final Future<void> Function(String)? kur;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    if (ajanlar.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: r.surfaceContainer,
        border: Border.all(color: r.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      // Dar ekranda (kapak, büyük yazı) alt satıra geçer.
      child: Wrap(
        runSpacing: 2,
        children: [
          for (final a in ajanlar)
            Builder(
              builder: (context) {
                final ad = a['ad'] as String;
                final kurulu = a['kurulu'] == true;
                final on = ad == secili;
                return Tooltip(
                  message: kurulu && !ajanHazir(a)
                      ? tx('Gemini API anahtarı gerekli')
                      : kurulu
                      ? '${ajanAdi(ad)} ${a['surum'] ?? ''}'.trim()
                      : tx('{ajan} kurulu değil', {'ajan': ajanAdi(ad)}),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: kurulu
                        ? () => sec(ad)
                        : kur == null
                        ? null
                        : () => _kurSor(context, ad),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      height: 30,
                      padding: const EdgeInsets.fromLTRB(5, 0, 10, 0),
                      decoration: BoxDecoration(
                        color: !on
                            ? null
                            : Tema.saydam == 0
                            ? r.surface
                            : r.secondaryContainer,
                        borderRadius: BorderRadius.circular(8),
                        // Saydam zeminde gölge düğmenin içinden görünür.
                        boxShadow: on && Tema.saydam == 0
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: .08),
                                  blurRadius: 2,
                                  offset: const Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: Opacity(
                        opacity: ajanHazir(a) ? 1 : .45,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AjanRozeti(ajan: ad, boyut: 20),
                            const SizedBox(width: 6),
                            Text(
                              ajanKisaAdi(ad),
                              style: t.textTheme.labelLarge?.copyWith(
                                fontSize: 13,
                                color: on ? r.onSurface : r.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Future<void> _kurSor(BuildContext context, String ad) async {
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('{ajan} kurulu değil', {'ajan': ajanAdi(ad)})),
        content: Text(
          termux
              ? tx('Termux\'ta kurulumu başlatayım mı?')
              : tx('Kurulumu başlatayım mı?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tx('Kur')),
          ),
        ],
      ),
    );
    if (evet == true) await kur!(ad);
  }
}

/// Projeden bağımsız Asistan: Codex sesli ya da yazılı konuşur, basit işleri
/// kendisi yapar, ağır işleri Claude'a verir; seçilen cihazın LifeOS
/// araçlarını kullanır.
class _AsistanKarti extends StatefulWidget {
  const _AsistanKarti({required this.calisma});
  final Calisma calisma;

  @override
  State<_AsistanKarti> createState() => _AsistanKartiState();
}

class _AsistanKartiState extends State<_AsistanKarti> {
  bool _aciliyor = false;

  Future<void> _ac() async {
    setState(() => _aciliyor = true);
    try {
      await widget.calisma.asistanAc();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Asistan açılamadı: {e}', {'e': e}))),
        );
      }
    } finally {
      if (mounted) setState(() => _aciliyor = false);
    }
  }

  bool _hepsi = false;

  static String _zaman(num? sn) {
    if (sn == null) return '';
    final d = DateTime.fromMillisecondsSinceEpoch((sn * 1000).toInt());
    final simdi = DateTime.now();
    String iki(int x) => x.toString().padLeft(2, '0');
    final saat = '${iki(d.hour)}:${iki(d.minute)}';
    if (d.year == simdi.year && d.month == simdi.month && d.day == simdi.day) {
      return saat;
    }
    final dun = simdi.subtract(const Duration(days: 1));
    if (d.year == dun.year && d.month == dun.month && d.day == dun.day) {
      return tx('Dün {saat}', {'saat': saat});
    }
    return '${iki(d.day)}.${iki(d.month)} $saat';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final c = widget.calisma;
    final gecmis = c.asistanOturumlari;
    final gorunen = _hepsi ? gecmis : gecmis.take(3).toList();
    return Material(
      color: r.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: r.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _aciliyor ? null : _ac,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                children: [
                  Icon(Icons.graphic_eq_rounded, color: r.onSecondaryContainer),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx('Asistan · yeni sohbet'),
                          style: t.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          c.kopruWindows
                              ? tx(
                                  'Projeden bağımsız. Codex konuşur, ağır işleri Claude yapar.',
                                )
                              : tx(
                                  'Projeden bağımsız. Codex konuşur, ağır işleri Claude yapar; seçtiğin cihazın LifeOS araçlarını kullanır.',
                                ),
                          style: t.textTheme.bodySmall?.copyWith(
                            color: r.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _aciliyor
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : Icon(Icons.add_rounded, color: r.onSecondaryContainer),
                ],
              ),
            ),
          ),
          if (gecmis.isNotEmpty) ...[
            Divider(height: 1, color: r.outlineVariant),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
              child: Text(
                tx('Asistan geçmişi'),
                style: t.textTheme.labelSmall?.copyWith(
                  color: r.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final o in gorunen)
              InkWell(
                onTap: () => c.sec(o),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 16,
                        color: r.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          o['baslik'] as String? ?? tx('Asistan'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodyMedium,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _zaman(o['guncelleme'] as num?),
                        style: t.textTheme.labelSmall?.copyWith(
                          color: r.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (gecmis.length > 3)
              TextButton(
                onPressed: () => setState(() => _hepsi = !_hepsi),
                child: Text(
                  _hepsi
                      ? tx('Daha az göster')
                      : tx('Tümü ({n})', {'n': gecmis.length}),
                ),
              )
            else
              const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}
