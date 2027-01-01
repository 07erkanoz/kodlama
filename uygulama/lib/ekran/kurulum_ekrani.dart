import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../arayuz/cihaz_adi.dart';
import '../arayuz/huawei_karti.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/bildirim.dart';
import '../servis/kopru_istemci.dart';
import '../servis/termux.dart';
import '../servis/termux_indir.dart';
import '../servis/masaustu_kopru.dart';
import '../servis/yerel_token.dart';
import 'giris_penceresi.dart';
import 'kurulum_paneli.dart';
import 'masaustu_kurulum.dart';
import 'tailscale_ekle.dart';

/// İlk açılış sihirbazı. Hiçbir şey kullanıcıya sorulmadan kurulmaz;
/// her adım ne yapılacağını söyler ve onay bekler. Termux, Claude Code ve
/// Codex kendi resmi kaynaklarından kurulur, giriş her CLI'ın kendi
/// akışıyla yapılır.
class KurulumEkrani extends StatefulWidget {
  const KurulumEkrani({super.key, required this.calisma, required this.bitti});

  final Calisma calisma;
  final VoidCallback bitti;

  @override
  State<KurulumEkrani> createState() => _KurulumEkraniState();
}

class _KurulumEkraniState extends State<KurulumEkrani>
    with WidgetsBindingObserver {
  int _adim = 0;
  final _secili = <String>{'claude'};
  bool? _termuxVar;
  bool _izinVar = false;
  bool _bildirimIzni = false;
  final _indirici = TermuxIndirici();
  String? _apkYolu;
  bool _indiriliyor = false;
  bool _izinBekleniyor = false;
  String? _indirmeHatasi;
  String? _komut;
  bool _paketlerBasladi = false;
  bool _ilerledi = false;
  String? _paketHatasi;

  Timer? _girisBekleme;

  /// Masaüstünde köprüye bağlanıldı: bu bilgisayarın kurulum ekranına geçilir.
  bool _masaustu = false;

  Calisma get c => widget.calisma;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _secili
      ..clear()
      ..addAll(c.ayarlar.ajanlar);
    c.istemci.durum.addListener(_baglantiDegisti);
    c.kurulum.addListener(_kurulumDegisti);
    c.addListener(_ciz);
    if (c.ayarlar.surenGiris?['makine'] == 'yerel') {
      // Hesaba girerken Android uygulamayı kapattı: giriş adımına dönülür.
      _adim = 5;
      c.istemci.baglan();
      _girisBekleme = Timer(const Duration(seconds: 25), () {
        if (!mounted || _adim != 5 || c.baglanti == BaglantiDurumu.bagli)
          return;
        // Köprü de kapanmış olabilir: kurulum baştan. Açılırsa giriş penceresi
        // yine gelir.
        setState(() => _adim = 0);
      });
    }
    _kontrol();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.istemci.durum.removeListener(_baglantiDegisti);
    c.kurulum.removeListener(_kurulumDegisti);
    c.removeListener(_ciz);
    c.kurulumSunucusunuDurdur();
    _girisBekleme?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Termux'tan ya da indirme sayfasından dönünce durumu yeniden oku.
    if (state == AppLifecycleState.resumed) _kontrol();
  }

  Future<void> _kontrol() async {
    final termux = await Termux.kurulu();
    final izin = await Termux.komutIzniVar();
    final marka = await Termux.marka();
    if (!mounted) return;
    setState(() {
      c.cihazMarkasi = marka;
      _termuxVar = termux;
      _izinVar = izin;
    });
    if (_adim == 1 && termux) {
      // Termux az önce kuruldu: sonraki adıma kendiliğinden geç.
      await _kurulumaGec();
      return;
    }
    if (_adim == 1 && _izinBekleniyor && await Termux.kurulumIzniVar()) {
      _izinBekleniyor = false;
      await _termuxuKur();
      return;
    }
    if (_adim == 2) c.istemci.baglan();
    // Girişten dönünce ajanların giriş durumunu tazele
    if (_adim == 5) {
      await c.yenile();
      if (mounted) setState(() {});
    }
  }

  /// Resmi Termux APK'sını indirir, doğrular ve Android'in yükleme ekranını açar.
  Future<void> _termuxuKur() async {
    setState(() {
      _indirmeHatasi = null;
    });
    if (!await Termux.kurulumIzniVar()) {
      if (!mounted) return;
      final tamam = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tx('Kurulum izni')),
          content: Text(
            tx(
              'Atölye\'nin Termux\'u kurdurabilmesi için Android\'in "Bilinmeyen uygulamaları yükle" iznine ihtiyacı var. Açılan ekranda Atölye için izni aç, sonra geri dön; indirme kendiliğinden başlar.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tx('Vazgeç')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tx('İzin ekranını aç')),
            ),
          ],
        ),
      );
      if (tamam == true) {
        _izinBekleniyor = true;
        await Termux.kurulumIzniAc();
      }
      return;
    }
    try {
      if (_apkYolu == null) {
        setState(() => _indiriliyor = true);
        _apkYolu = await _indirici.indir();
      }
      await Termux.apkKur(_apkYolu!);
    } catch (e) {
      _apkYolu = null;
      if (mounted) setState(() => _indirmeHatasi = '$e');
    } finally {
      if (mounted) setState(() => _indiriliyor = false);
    }
  }

  void _ciz() {
    if (mounted) setState(() {});
  }

  void _baglantiDegisti() {
    if (!mounted) return;
    if (c.baglanti == BaglantiDurumu.bagli) _girisBekleme?.cancel();
    if (c.baglanti == BaglantiDurumu.bagli && _adim == 2) {
      _paketlereGec();
    } else {
      setState(() {});
    }
  }

  Future<void> _kurulumaGec() async {
    final sunucu = await c.kurulumSunucusu();
    setState(() {
      _adim = 2;
      _komut = sunucu.komut(token: c.ayarlar.token, ajanlar: _secili.toList());
    });
    c.istemci.baglan();
  }

  /// Köprü ayakta: eksik araçları ve ajanları köprü üzerinden, uygulamanın
  /// içinde kur. Her şey zaten kuruluysa bu adım atlanır.
  Future<void> _paketlereGec() async {
    if (_paketlerBasladi) return;
    _paketlerBasladi = true;
    c.kurulumSunucusunuDurdur();
    setState(() {
      _adim = 3;
      _paketHatasi = null;
    });
    await c.yenile();
    if (!mounted) return;
    try {
      // Eski köprü kurulumu yönetemez: önce yenisini koy.
      if (!c.yetenek('kur')) await c.kopruyuGuncelle();
      if (!mounted) return;
      final eksik = await _eksikAjanlar();
      if (!mounted) return;
      if (eksik == null) {
        c.kurulum.sifirla();
        _izinAdimina();
        return;
      }
      if (!c.yetenek('kur')) {
        setState(
          () => _paketHatasi = tx(
            'Köprü güncellenemedi. Ayarlar → Köprü bölümünden tekrar dene.',
          ),
        );
        return;
      }
      await c.kurulumuBaslat(ajanlar: eksik);
    } catch (e) {
      if (mounted) setState(() => _paketHatasi = '$e');
    }
  }

  /// Kurulması gereken ajanlar; hiçbir şey eksik değilse null.
  Future<List<String>?> _eksikAjanlar() async {
    final eksikAjan = [
      for (final ad in _secili)
        if (!c.ajanlar.any((a) => a['ad'] == ad && a['kurulu'] == true)) ad,
    ];
    var aracEksik = false;
    try {
      final r = await c.istemci.iste('araclar');
      final liste = (r['araclar'] as List).cast<Map>();
      for (final k in const ['node', 'git', 'gh', 'ssh']) {
        if (!liste.any((a) => a['komut'] == k && a['surum'] != null)) {
          aracEksik = true;
        }
      }
    } catch (_) {
      aracEksik = true;
    }
    return eksikAjan.isEmpty && !aracEksik ? null : eksikAjan;
  }

  void _kurulumDegisti() {
    if (!mounted) return;
    if (_adim == 3 &&
        !_ilerledi &&
        c.kurulum.basarili &&
        c.kurulum.asama == 'paketler') {
      _ilerledi = true;
      Future<void>.delayed(const Duration(milliseconds: 1400), () {
        if (mounted && _adim == 3) _izinAdimina();
      });
    }
    setState(() {});
  }

  Future<void> _izinAdimina() async {
    final izin = await Termux.komutIzniVar();
    final bildirim = await Bildirim.izinVar();
    if (!mounted) return;
    setState(() {
      _izinVar = izin;
      _bildirimIzni = bildirim;
      _adim = 4;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (_masaustu) return MasaustuKurulum(calisma: c, bitti: widget.bitti);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
              children: [
                Text('Atölye', style: t.textTheme.headlineMedium),
                const SizedBox(height: 4),
                if (Termux.destekleniyor)
                  Text(
                    tx(
                      'Telefonunda yerel geliştirme ortamı: Claude Code ve Codex, Termux içinde senin hesabınla çalışır.',
                    ),
                    style: t.textTheme.bodyMedium?.copyWith(
                      color: t.colorScheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: 20),
                if (Termux.destekleniyor) ...[
                  _AdimCubugu(adim: _adim),
                  const SizedBox(height: 20),
                ],
                if (!Termux.destekleniyor)
                  _ElleBaglan(
                    calisma: c,
                    bitti: () {
                      if (MasaustuKopru.destekleniyor) {
                        setState(() => _masaustu = true);
                      } else {
                        c.ayarlar.kurulumBitti = true;
                        widget.bitti();
                      }
                    },
                  )
                else
                  switch (_adim) {
                    0 => _hosgeldin(t),
                    1 => _termux(t),
                    2 => _kurulum(t),
                    3 => _paketler(t),
                    4 => _izin(t),
                    _ => _giris(t),
                  },
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _hosgeldin(ThemeData t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tx('Hangi ajanları kullanacaksın?'),
          style: t.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final (ad, baslik, aciklama) in [
          (
            'claude',
            'Claude Code',
            tx('Anthropic · Claude hesabı ya da API anahtarı'),
          ),
          ('codex', 'Codex', tx('OpenAI · ChatGPT hesabı ya da API anahtarı')),
        ])
          CheckboxListTile(
            value: _secili.contains(ad),
            onChanged: (v) => setState(() {
              v == true ? _secili.add(ad) : _secili.remove(ad);
            }),
            title: Text(baslik),
            subtitle: Text(aciklama),
          ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tx('Kurulacaklar'), style: t.textTheme.titleSmall),
                const SizedBox(height: 6),
                Text(
                  tx(
                    '• Termux (F-Droid ya da GitHub, resmi sürüm)\n• Termux içinde: python, nodejs, git\n• Seçtiğin ajanlar, resmi npm paketlerinden\n• Atölye köprüsü (~/.atolye): uygulamanın ajanlarla konuşmasını sağlar, yalnızca bu telefondan (127.0.0.1) erişilir\n\nTermux\'a yalnızca bir kez, kısa bir komut yapıştıracaksın; kurulumun geri kalanı ve giriş Atölye\'nin içinde ilerler.',
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  tx(
                    'Giriş bilgilerini Atölye görmez; her ajan kendi giriş ekranını açar.',
                  ),
                  style: t.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _secili.isEmpty
              ? null
              : () {
                  c.ayarlar.ajanlar = _secili.toList();
                  setState(() => _adim = _termuxVar == true ? 2 : 1);
                  if (_termuxVar == true) _kurulumaGec();
                },
          child: Text(tx('Onaylıyorum, devam et')),
        ),
      ],
    );
  }

  Widget _termux(ThemeData t) {
    final var_ = _termuxVar == true;
    final r = t.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Termux', style: t.textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          var_
              ? tx('Termux bu telefonda kurulu.')
              : tx(
                  'Termux kurulu değil. Atölye resmi sürümü GitHub\'dan indirip doğrular ve Android\'in yükleme ekranını açar; orada "Yükle"ye basman yeterli. Kurulum bitince buraya dön.',
                ),
        ),
        const SizedBox(height: 16),
        if (!var_) ...[
          FilledButton.icon(
            icon: _indiriliyor
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download),
            onPressed: _indiriliyor ? null : _termuxuKur,
            label: Text(
              _apkYolu == null
                  ? tx('Termux\'u indir ve kur')
                  : tx('Yükleme ekranını yeniden aç'),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: _indirici.ilerleme,
            builder: (context, oran, _) => _indiriliyor || oran != null
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LinearProgressIndicator(value: oran),
                        const SizedBox(height: 6),
                        ValueListenableBuilder(
                          valueListenable: _indirici.durum,
                          builder: (context, d, _) => Text(
                            oran != null && oran < 1
                                ? tx('{d} %{p}', {
                                    'd': d,
                                    'p': (oran * 100).round(),
                                  })
                                : d,
                            style: t.textTheme.bodySmall?.copyWith(
                              color: r.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          if (_indirmeHatasi != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_indirmeHatasi!, style: TextStyle(color: r.error)),
            ),
          if (c.cihazMarkasi == 'huawei') ...[
            const SizedBox(height: 12),
            Text(
              tx(
                'Huawei yüklemeyi engellerse: cihazın Ayarlar\'ında "Pure Mode" '
                '(Saf mod) diye ara, gelişmiş korumayı kapat ve yeniden dene. '
                'Kurulumdan sonra geri açabilirsin.',
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse(Termux.fdroidAdresi),
                  mode: LaunchMode.externalApplication,
                ),
                child: Text(tx('F-Droid\'den kur')),
              ),
              const Spacer(),
              TextButton(
                onPressed: _kontrol,
                child: Text(tx('Kurdum, kontrol et')),
              ),
            ],
          ),
          Text(
            tx(
              'GitHub ve F-Droid sürümleri farklı imzalıdır; Termux eklentilerini aynı kaynaktan kur.',
            ),
            style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
          ),
        ] else
          FilledButton(onPressed: _kurulumaGec, child: Text(tx('Devam'))),
      ],
    );
  }

  Widget _kurulum(ThemeData t) {
    final bagli = c.baglanti == BaglantiDurumu.bagli;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tx('Termux içinde kurulum'), style: t.textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          tx(
            '1. Aşağıdaki düğme komutu kopyalar ve Termux\'u açar.\n2. Termux\'u ilk kez açıyorsan "Installing…" yazısı bitene kadar bekle.\n3. Ekrana uzun bas → Paste (Yapıştır) → Enter.\n4. Komut depoları günceller ve köprüyü kurar; 2–4 dakika sürer, soru sormaz. Bitince Atölye\'ye kendiliğinden döner (dönmezse sen dön).\n\nDepo hatası alırsan Termux\'ta "termux-change-repo" yazıp başka bir ayna seç, sonra komutu yeniden yapıştır.',
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: t.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(
            _komut ?? '…',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.terminal),
          onPressed: _komut == null
              ? null
              : () async {
                  await Clipboard.setData(ClipboardData(text: _komut!));
                  await Termux.ac();
                },
          label: Text(tx('Kopyala ve Termux\'u aç')),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            if (!bagli)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                bagli
                    ? tx('Köprüye bağlandı.')
                    : c.baglanti == BaglantiDurumu.yetkisiz
                    ? tx(
                        'Köprü çalışıyor ama anahtar eşleşmedi. Komutu yeniden çalıştır.',
                      )
                    : tx('Termux\'ta kurulum sürüyor; köprü bekleniyor…'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Adım 3: paketler ve ajanlar, köprü üzerinden, canlı ilerlemeyle.
  Widget _paketler(ThemeData t) {
    final r = t.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tx('Araçlar ve ajanlar'), style: t.textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          tx(
            'Node.js, Git, GitHub CLI ve seçtiğin ajanlar kuruluyor. Termux\'u açmana gerek yok; burada izleyebilirsin. İlk kurulumda yüzlerce MB iner, birkaç dakika sürebilir.',
          ),
          style: t.textTheme.bodyMedium?.copyWith(color: r.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        if (c.kopruGuncelleniyor)
          Row(
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12),
              Expanded(child: Text(tx('Köprü güncelleniyor…'))),
            ],
          )
        else if (_paketHatasi != null) ...[
          Text(_paketHatasi!, style: TextStyle(color: r.error)),
          const SizedBox(height: 10),
          FilledButton.tonal(
            onPressed: () {
              _paketlerBasladi = false;
              _paketlereGec();
            },
            child: Text(tx('Yeniden dene')),
          ),
        ] else
          KurulumPaneli(
            calisma: c,
            yenidenDene: () {
              _ilerledi = false;
              _paketlerBasladi = false;
              _paketlereGec();
            },
          ),
        const SizedBox(height: 12),
        if (c.kurulum.basarili)
          FilledButton(onPressed: _izinAdimina, child: Text(tx('Devam')))
        else
          TextButton(onPressed: _izinAdimina, child: Text(tx('Şimdilik geç'))),
      ],
    );
  }

  /// Adım 4: bir kez verilecek izinler.
  Widget _izin(ThemeData t) {
    final r = t.colorScheme;
    Widget kart(IconData simge, String baslik, String aciklama, Widget son) =>
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(simge, color: r.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(baslik, style: t.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        aciklama,
                        style: t.textTheme.bodySmall?.copyWith(
                          color: r.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                son,
              ],
            ),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tx('İzinler'), style: t.textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          tx(
            'Birkaç küçük ayar: Atölye Termux\'u senin yerine yönetsin ve iş bitince haber versin.',
          ),
          style: t.textTheme.bodyMedium?.copyWith(color: r.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        kart(
          Icons.terminal,
          tx('Termux\'a komut gönderme'),
          tx(
            'Köprü kapanırsa (telefon yeniden başlayınca) Atölye onu kendisi açar.',
          ),
          _izinVar
              ? const Icon(Icons.check_circle, color: Color(0xFF22C55E))
              : FilledButton.tonal(
                  onPressed: () async {
                    final ok = await Termux.komutIzniIste();
                    if (!mounted) return;
                    setState(() => _izinVar = ok);
                    if (ok) return;
                    // Bazı cihazlar bu izin için pencere göstermez.
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        duration: const Duration(seconds: 12),
                        content: Text(
                          tx(
                            'İzin penceresi çıkmadıysa: İzinler → Ek izinler\'den '
                            'Termux\'ta komut çalıştırmaya izin ver.',
                          ),
                        ),
                        action: SnackBarAction(
                          label: tx('Aç'),
                          onPressed: Termux.atolyeAyarlari,
                        ),
                      ),
                    );
                  },
                  child: Text(tx('İzin ver')),
                ),
        ),
        const SizedBox(height: 8),
        kart(
          Icons.notifications_outlined,
          tx('Bildirimler'),
          tx(
            'Ajan onay beklediğinde ya da işi bittiğinde haber verir; telefonu cebine koyabilirsin.',
          ),
          _bildirimIzni
              ? const Icon(Icons.check_circle, color: Color(0xFF22C55E))
              : FilledButton.tonal(
                  onPressed: () async {
                    c.ayarlar.bildirimIzniSoruldu = true;
                    final ok = await Bildirim.izinIste();
                    if (mounted) setState(() => _bildirimIzni = ok);
                  },
                  child: Text(tx('İzin ver')),
                ),
        ),
        const SizedBox(height: 8),
        kart(
          Icons.battery_saver_outlined,
          tx('Arka planda kesilmesin'),
          tx(
            'Termux ayarlarında Pil → "Kısıtlama yok" seç; yoksa Android uzun işleri öldürebilir.',
          ),
          OutlinedButton(
            onPressed: Termux.termuxAyarlariniAc,
            child: Text(tx('Aç')),
          ),
        ),
        if (c.cihazMarkasi.isNotEmpty) ...[
          const SizedBox(height: 8),
          kart(
            Icons.rocket_launch_outlined,
            tx('{marka}: uygulama başlatma', {
              'marka': BaslatmaAyari.adi(c.cihazMarkasi),
            }),
            BaslatmaAyari.adimlar(),
            FilledButton.tonal(
              onPressed: () => BaslatmaAyari.ac(context),
              child: Text(tx('Aç')),
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => setState(() => _adim = 5),
          child: Text(tx('Devam')),
        ),
      ],
    );
  }

  /// Adım 5: hesap girişi, uygulamanın içinde.
  Widget _giris(ThemeData t) {
    final ajanlar = {for (final a in c.ajanlar) a['ad']: a};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tx('Giriş'), style: t.textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          tx(
            'Hesabına tarayıcıda giriş yaparsın; Termux açılmaz. Atölye şifreni ya da anahtarlarını görmez. Daha önce giriş yaptıysan bu adımı atlayabilirsin: giriş bilgileri Termux\'ta saklanır, uygulama yeniden kurulsa da kaybolmaz.',
          ),
        ),
        const SizedBox(height: 16),
        Text(tx('Bu cihazın adı'), style: t.textTheme.titleSmall),
        const SizedBox(height: 6),
        CihazAdiAlani(calisma: c),
        const SizedBox(height: 16),
        for (final ad in _secili)
          Card(
            child: ListTile(
              leading: ajanlar[ad]?['giris'] == true
                  ? Icon(Icons.check_circle, color: t.colorScheme.tertiary)
                  : null,
              title: Text(ad == 'claude' ? 'Claude Code' : 'Codex'),
              subtitle: Text(
                ajanlar[ad]?['kurulu'] != true
                    ? tx(
                        'kurulu görünmüyor — bir önceki adımda hata olmuş olabilir',
                      )
                    : ajanlar[ad]?['giris'] == true
                    ? tx('Giriş yapılmış · {v}', {
                        'v': ajanlar[ad]?['surum'] ?? '',
                      })
                    : (ajanlar[ad]?['surum'] as String? ?? tx('kurulu')),
              ),
              trailing: ajanlar[ad]?['giris'] == true
                  ? TextButton(
                      onPressed: () => girisPenceresi(context, c, ad),
                      child: Text(tx('Yeniden')),
                    )
                  : FilledButton.tonal(
                      onPressed: ajanlar[ad]?['kurulu'] == true
                          ? () => girisPenceresi(context, c, ad)
                          : null,
                      child: Text(tx('Giriş yap')),
                    ),
            ),
          ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx('Tailscale (isteğe bağlı)'),
                  style: t.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  tx(
                    'Bilgisayarlarına telefondan, her yerden bağlanmak için. '
                    'Bilgisayarındaki Tailscale hesabıyla gir; ayrı uygulama '
                    'kurman gerekmez.',
                  ),
                  style: t.textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                TailscaleCihazSatiri(calisma: c),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () {
            c.ayarlar.kurulumBitti = true;
            widget.bitti();
          },
          child: Text(tx('Bitti, başla')),
        ),
      ],
    );
  }
}

class _AdimCubugu extends StatelessWidget {
  const _AdimCubugu({required this.adim});
  final int adim;

  @override
  Widget build(BuildContext context) {
    final renk = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var i = 0; i < 6; i++)
          Expanded(
            child: Container(
              height: 4,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: i <= adim ? renk.primary : renk.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
      ],
    );
  }
}

/// Android dışı (masaüstü, web): köprü elle başlatılır, buradan bağlanılır.
class _ElleBaglan extends StatefulWidget {
  const _ElleBaglan({required this.calisma, required this.bitti});
  final Calisma calisma;
  final VoidCallback bitti;

  @override
  State<_ElleBaglan> createState() => _ElleBaglanState();
}

class _ElleBaglanState extends State<_ElleBaglan> {
  late final _port = TextEditingController(
    text: '${widget.calisma.ayarlar.port}',
  );
  late final _token = TextEditingController(text: yerelKopruAnahtari() ?? '');
  String? _hata;
  bool _bekliyor = false;

  @override
  void initState() {
    super.initState();
    // Masaüstünde köprüyü uygulama başlatır ve anahtarı kendisi okur.
    if (MasaustuKopru.destekleniyor) _otomatik();
  }

  Future<void> _otomatik() async {
    setState(() => _bekliyor = true);
    try {
      final anahtar = await MasaustuKopru.baslat(
        port: int.tryParse(_port.text) ?? 8765,
      );
      if (anahtar != null) _token.text = anahtar;
      final p = MasaustuKopru.sonPort;
      if (p != null) _port.text = '$p';
      await _baglan();
    } catch (e) {
      if (mounted) {
        setState(() {
          _bekliyor = false;
          _hata = '$e';
        });
      }
    }
  }

  Future<void> _baglan() async {
    final c = widget.calisma;
    setState(() {
      _bekliyor = true;
      _hata = null;
    });
    c.ayarlar
      ..port = int.tryParse(_port.text) ?? 8765
      ..token = _token.text.trim();
    await c.yenidenKur();
    for (var i = 0; i < 20 && c.baglanti == BaglantiDurumu.baglaniyor; i++) {
      await Future.delayed(const Duration(milliseconds: 200));
    }
    if (!mounted) return;
    if (c.baglanti == BaglantiDurumu.bagli) {
      widget.bitti();
    } else {
      setState(() {
        _bekliyor = false;
        _hata = c.baglanti == BaglantiDurumu.yetkisiz
            ? tx('Anahtar yanlış.')
            : tx('Köprüye ulaşılamadı.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Masaüstünde her şey kendiliğinden: adres ve anahtar yalnız olmazsa çıkar.
    if (MasaustuKopru.destekleniyor && _bekliyor && _hata == null) {
      return Column(
        children: [
          const SizedBox(height: 40),
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(tx('Atölye bu bilgisayarda başlatılıyor…')),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          MasaustuKopru.destekleniyor
              ? tx(
                  'Köprü bu bilgisayarda kendiliğinden başlatılır ve anahtarı okunur. Olmazsa elle başlatabilirsin:\n  python3 kopru/atolye_kopru.py\nAnahtarı görmek için:\n  python3 kopru/atolye_kopru.py --token-goster',
                )
              : tx(
                  'Bu cihazda Termux yok. Köprüyü kendin başlat:\n  python3 kopru/atolye_kopru.py\nAnahtarı görmek için:\n  python3 kopru/atolye_kopru.py --token-goster',
                ),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _port,
          decoration: const InputDecoration(labelText: 'Port'),
          keyboardType: TextInputType.number,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _token,
          decoration: InputDecoration(labelText: tx('Anahtar')),
          onSubmitted: (_) => _baglan(),
        ),
        if (_hata != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _hata!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _bekliyor ? null : _baglan,
          child: Text(tx('Bağlan')),
        ),
      ],
    );
  }
}
