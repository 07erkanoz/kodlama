import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../arayuz/yazi_boyutu.dart';
import '../arayuz/ajan_ayarlari.dart';
import '../arayuz/inceleme_kartlari.dart' show ajanaYonelme;
import '../arayuz/tam_ekran.dart';
import '../arayuz/mesaj_kutusu.dart' show bicim;
import '../arayuz/ortak.dart';
import '../arayuz/pencere.dart';
import '../arayuz/sahne/sahne_secimi.dart';
import '../arayuz/ssh_hatasi.dart';
import '../arayuz/yanki/yanki_paneli.dart';
import '../model/calisma.dart';
import '../model/kurulum.dart';
import '../model/telefon_adb.dart';
import '../model/istemler.dart';
import '../servis/bildirim.dart';
import '../servis/guncelleme.dart';
import '../servis/indirme.dart';
import '../servis/masaustu_kopru.dart';
import '../servis/tailscale.dart';
import '../servis/termux.dart';
import 'giris_penceresi.dart';
import 'gorev_kuyrugu.dart';
import 'hafiza_sayfasi.dart';
import 'kurulum_paneli.dart';
import 'mcp_ekrani.dart';
import 'terminal_sayfasi.dart';
import 'widget_ayarlari.dart';
import 'zamanlanmis_isler.dart';
import '../dil/dil.dart';
import '../servis/ekran_hizmeti.dart';
import '../servis/kilit.dart';
import '../servis/kopru_istemci.dart' show BaglantiDurumu;
import '../model/yol.dart';

/// Ayarlar: GitHub hesabı, SSH anahtarı, uzak sunucular, görünüm ve bağlantı.
/// Giriş işlemleri her aracın kendi akışıyla Termux'ta yapılır.
class AyarlarEkrani extends StatefulWidget {
  const AyarlarEkrani({
    super.key,
    required this.calisma,
    this.kategori,
    this.sunucuDene,
  });

  /// Açılınca bu sunucu denensin (ajanlarının durumu görünsün).
  final String? sunucuDene;
  final Calisma calisma;

  /// Gösterilecek kategori ([ayarKategorileri]'ndeki kimlik); null ise
  /// kategorilerin listesi.
  final String? kategori;

  @override
  State<AyarlarEkrani> createState() => _AyarlarEkraniState();
}

/// Ayarların hangi makineyi düzenlediği üstteki düğmelerle seçilir; sohbetlerin
/// makinesi değişmez. Seçim ayarlardan çıkana dek bütün sayfalarda geçerlidir.
class _AyarlarEkraniState extends State<AyarlarEkrani> {
  Calisma get ana => widget.calisma.ana;

  /// Ayarların ilk açılan sayfası mı (kapanınca öteki makinelere açılan
  /// bağlantılar bırakılır).
  late final bool _ilk;

  /// Uygulamanın kendi ayarları: makineyle ilgisi yok.
  bool get _makinesiz =>
      const ['gorunum', 'ses', 'kilit'].contains(widget.kategori) ||
      ana.makineListesi.length < 2;

  static final _acik = Expando<int>();

  @override
  void initState() {
    super.initState();
    final n = _acik[ana] ?? 0;
    _ilk = n == 0;
    _acik[ana] = n + 1;
  }

  @override
  void dispose() {
    final a = ana;
    _acik[a] = (_acik[a] ?? 1) - 1;
    // Çerçeve bitsin: alttaki sayfalar dinlemeyi bırakmadan bağlantı kapanmasın.
    if (_ilk) Future.microtask(a.hedefleriKapat);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ana,
    builder: (context, _) {
      final c = _makinesiz ? ana : ana.hedefCalismasi(ana.ayarHedefi);
      return _AyarSayfasi(
        key: ObjectKey(c),
        calisma: c,
        kategori: widget.kategori,
        sunucuDene: widget.sunucuDene,
        secici: _makinesiz ? null : _MakineSecici(ana: ana),
      );
    },
  );
}

class _MakineSecici extends StatelessWidget implements PreferredSizeWidget {
  const _MakineSecici({required this.ana});
  final Calisma ana;

  @override
  Size get preferredSize => const Size.fromHeight(52);

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 52,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      children: [
        for (final (id, ad) in ana.makineListesi)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              avatar: Icon(
                id != 'yerel'
                    ? Icons.computer
                    : Termux.destekleniyor
                    ? Icons.smartphone
                    : Icons.home_outlined,
                size: 18,
              ),
              showCheckmark: false,
              label: Text(ad),
              tooltip: tx('{m} için ayarlar; sohbetlerin yerinde kalır', {
                'm': ad,
              }),
              selected: id == ana.ayarHedefi,
              onSelected: (_) => ana.ayarHedefi = id,
            ),
          ),
      ],
    ),
  );
}

class _AyarSayfasi extends StatefulWidget {
  const _AyarSayfasi({
    super.key,
    required this.calisma,
    this.kategori,
    this.sunucuDene,
    this.secici,
  });
  final Calisma calisma;
  final String? kategori;
  final String? sunucuDene;
  final PreferredSizeWidget? secici;

  @override
  State<_AyarSayfasi> createState() => _AyarSayfasiState();
}

class _AyarSayfasiState extends State<_AyarSayfasi> {
  Map<String, dynamic>? _gh;
  Map<String, dynamic>? _ssh;
  Map<String, dynamic>? _araclar;
  final _sinanan = <String, String>{}; // sunucu → test sonucu
  final _sinananSsh =
      <String, Map<String, dynamic>>{}; // sunucu → SSH hata ayrıntısı
  final _hatalar = <String, String>{}; // işlem → yüklenemediyse neden
  final _sunucuAjan =
      <String, List<Map<String, dynamic>>>{}; // sunucu → ajanların durumu
  final _sunucuGh =
      <String, Map<String, dynamic>>{}; // sunucu → kendi GitHub girişi
  final _sunucuKimlik = <String, bool>{}; // sunucu → kimlik kanalı açık mı
  Map<String, dynamic>? _kimlik; // köprüde taşınan kimlikler (değerler değil)
  final _kurIzlenen = <String>{}; // kurulumu süren sunucular (bitince denenir)
  final _sunucuTs =
      <String, Map<String, dynamic>>{}; // sunucu → Tailscale durumu
  final _tsAcilan = <String>{}; // tarayıcıda açılmış Tailscale giriş adresleri
  Map<String, dynamic>? _kopruTs; // köprünün kendi makinesindeki Tailscale
  Map<String, dynamic>? _tsDinle; // köprü Tailscale adresinde dinliyor mu
  bool _tsDinleYaziliyor = false;
  final _kurDurumuSorulan =
      <String>{}; // köprüde kurulum durumu sorulan sunucular
  String? _calisan;

  /// Ayarları düzenlenen makinenin çalışması.
  Calisma get c => widget.calisma;

  /// Bu sayfa [kategori]'yi gösteriyor mu?
  bool _k(String kategori) => widget.kategori == kategori;

  /// Kategori sayfasını açar; dönünce özetler tazelenir (orada ne değiştiyse).
  Future<void> _kategoriAc(String kimlik) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AyarlarEkrani(calisma: c.ana, kategori: kimlik),
      ),
    );
    if (mounted) await _yukle();
  }

  /// Kategorinin altında görünen kısa durum (ne kurulu, ne bekliyor).
  String _ozet(String kimlik) {
    final sunucular = ((_ssh?['sunucular'] as List?) ?? const []).length;
    switch (kimlik) {
      case 'ajanlar':
        final kurulu = [
          for (final a in c.ajanlar)
            if (a['kurulu'] == true && (a['api'] != true || a['giris'] == true))
              ajanAdi(a['ad'] as String),
        ];
        return kurulu.isEmpty ? tx('Ajan kurulu değil') : kurulu.join(', ');
      case 'baglanti':
        if (_gh == null || _ssh == null) {
          return c.baglanti == BaglantiDurumu.bagli
              ? tx('Yükleniyor…')
              : tx('Köprüye bağlı değil');
        }
        final gh = _gh?['giris'] == true
            ? tx('GitHub bağlı')
            : tx('GitHub bağlı değil');
        return sunucular == 1
            ? tx('{gh} · 1 sunucu', {'gh': gh})
            : tx('{gh} · {n} sunucu', {'gh': gh, 'n': sunucular});
      case 'kilit':
        final k = Kilit.ornek;
        if (k == null || !k.acik) return tx('Kapalı');
        return k.ayarlar.kilitParmakIzi
            ? tx('Açık · parmak izi, yüz ya da PIN')
            : tx('Açık · yalnız PIN');
      case 'termux':
        final l = ((_araclar?['araclar'] as List?) ?? const []).cast<Map>();
        if (l.isEmpty) return tx('Paketler, depolama, Ubuntu');
        final n = l.where((a) => a['surum'] != null).length;
        return tx('{n} / {m} araç kurulu', {'n': n, 'm': l.length});
      case 'uygulama':
        if (c.kopruEski) return tx('Köprü güncel değil');
        if (yeniSurum.value != null) return tx('Yeni sürüm var');
        return tx('Köprü {s}', {'s': c.kopruSurumu ?? '?'});
    }
    return ayarKategorileri.firstWhere((k) => k.kimlik == kimlik).aciklama;
  }

  Widget _kategoriListesi(ThemeData t) {
    final r = t.colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tx('Ayarlar')), bottom: widget.secici),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (i, k) in ayarKategorileri.indexed) ...[
                      if (i > 0) const Divider(height: 1, indent: 64),
                      ListTile(
                        leading: Icon(k.simge, color: r.primary),
                        title: Text(k.ad),
                        subtitle: Text(
                          _ozet(k.kimlik),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color:
                                (k.kimlik == 'uygulama' &&
                                    (c.kopruEski || yeniSurum.value != null))
                                ? r.primary
                                : null,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _kategoriAc(k.kimlik),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Termux'tan ya da tarayıcıdan (paket kurulumu, GitHub girişi) dönünce
  /// sayfa kendiliğinden tazelenir.
  late final _yasam = AppLifecycleListener(onResume: _yukle);

  @override
  void initState() {
    super.initState();
    c.addListener(_ciz);
    _yasam;
    _yuklenen = c.istemci;
    _bagliydi = c.baglanti == BaglantiDurumu.bagli;
    _yukle();
    final dene = widget.sunucuDene;
    if (dene != null && dene.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sunucuDene(dene));
    }
  }

  /// Bilgileri yüklenen köprü: makine değişince (ofis ↔ bu cihaz) ya da köprü
  /// yeniden bağlanınca sayfa yeni köprünün bilgilerini yükler (sunucular,
  /// GitHub, araçlar…); eski makinenin bilgisi ekranda kalmaz.
  Object? _yuklenen;
  bool _bagliydi = false;

  void _kopruDegistiMi() {
    final bagli = c.baglanti == BaglantiDurumu.bagli;
    final yeni = !identical(c.istemci, _yuklenen);
    if (yeni) {
      _yuklenen = c.istemci;
      _gh = _ssh = _araclar = _kimlik = _kopruTs = null;
      _hatalar.clear();
      // Sunucuya özgü durumlar da öbür makinenin: aynı adlı sunucu orada başka olabilir.
      _sinanan.clear();
      _sinananSsh.clear();
      _sunucuAjan.clear();
      _sunucuGh.clear();
      _sunucuKimlik.clear();
      _sunucuTs.clear();
      _kurIzlenen.clear();
      _kurDurumuSorulan.clear();
      _secilenPaketler.clear();
    }
    if (bagli && (yeni || !_bagliydi)) {
      Future.microtask(_yukle);
    }
    _bagliydi = bagli;
  }

  void _ciz() {
    _kopruDegistiMi();
    // Sunucu kurulumu bittiyse ajanların yeni durumunu oku.
    for (final ad in _kurIzlenen.toList()) {
      final k = c.sunucuKurulum[ad];
      // Tailscale girişinin adresi gelince tarayıcıda bir kez kendiliğinden açılır.
      final url = k?.url;
      if (k != null && k.tur == 'tailscale' && url != null) {
        if (_tsAcilan.add(url)) Future.microtask(() => _adresAc(url));
      }
      if (k?.bitti == true) {
        _kurIzlenen.remove(ad);
        Future.microtask(() async {
          if (ad.isEmpty) {
            if (k!.tur == 'tailscale') {
              await _kopruTsYenile();
            } else {
              await c.yenile(); // ajanların yeni sürümü
            }
          } else {
            // _yap kullanılmaz: o an süren başka bir işin _calisan'ını ezmesin.
            await _sunucuyuSina(ad);
            if (mounted) setState(() {});
          }
          if (!mounted || !k!.parola) return;
          final yanlis = k.kod != 5;
          if (k.tur == 'tailscale') {
            await _tailscaleKur(ad, parolaSor: true, yanlis: yanlis);
          } else {
            await _ajanlariParolaylaKur(ad, k.ajanlar, yanlis: yanlis);
          }
        });
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _adresAc(String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok) {
      await Clipboard.setData(ClipboardData(text: url));
      _bildir(tx('Tarayıcı açılamadı; adres panoya kopyalandı.'));
    }
  }

  @override
  void dispose() {
    c.removeListener(_ciz);
    _yasam.dispose();
    super.dispose();
  }

  /// Her bölüm ayrı yüklenir: biri yüklenemezse (ör. eski köprü bir işlemi
  /// tanımıyor) ötekiler yine görünür ve neden yüklenemediği yazılır.
  Future<void> _yukle() async {
    Future<Map<String, dynamic>?> al(String op) async {
      try {
        final r = await c.istemci.iste(op);
        _hatalar.remove(op);
        return r;
      } catch (e) {
        final m = '$e';
        // Metin gösterilirken çevrilir (dil değişebilir).
        _hatalar[op] = m.contains('bilinmeyen işlem') ? _eskiKopru : m;
        return null;
      }
    }

    // Yalnız bu sayfanın gösterdiği bilgi yüklenir ve her biri geldiği an
    // ekrana yansır: araç listesi (her aracın sürümü sorulur, telefonda
    // uzun sürer) sunucu ya da GitHub bilgisini bekletmez.
    final k = widget.kategori;
    Future<void> yukle(
      String op,
      void Function(Map<String, dynamic>) yaz,
    ) async {
      final r = await al(op);
      if (r != null && mounted) setState(() => yaz(r));
      if (r == null && mounted) setState(() {});
    }

    final baglanti = k == null || k == 'baglanti';
    await Future.wait([
      if (baglanti) yukle('gh_durum', (r) => _gh = r),
      if (baglanti) yukle('ssh_durum', _sshYazildi),
      if (k == null || k == 'termux') yukle('araclar', (r) => _araclar = r),
      // Yetenekler köprünün "durum" yanıtıyla gelir: onlara bağlı bilgiler
      // ancak ondan sonra istenir (makine değişince yetenekler boş başlar).
      c.yenile().then((_) async {
        if (!mounted) return;
        await Future.wait([
          if (baglanti && c.yetenek('kimlik_kanali'))
            yukle('kimlik_durum', (r) => _kimlik = r),
          if (baglanti && c.yetenek('tailscale_yerel'))
            yukle('tailscale_durum', (r) => _kopruTs = r),
          if (baglanti && c.yetenek('ts_dogrudan'))
            yukle('ts_dinle_durum', (r) => _tsDinle = r),
        ]);
        if (baglanti) _kurulumDurumlariniYukle();
      }),
    ]);
  }

  void _sshYazildi(Map<String, dynamic> r) {
    _ssh = r;
    if (c.kopruYetenekleri.isNotEmpty) _kurulumDurumlariniYukle();
  }

  /// Sayfa açıldığında sunucularda (ve köprünün makinesinde) süren ya da biten
  /// kurulumların köprüdeki durumu: her sunucu için bir kez sorulur.
  void _kurulumDurumlariniYukle() {
    final adlar = [
      for (final s in ((_ssh?['sunucular'] as List?) ?? const []))
        if (s is Map && s['ad'] is String && c.yetenek('sunucu_ajan'))
          s['ad'] as String,
      if (c.yetenek('tailscale_yerel')) '',
    ];
    for (final ad in adlar) {
      if (c.sunucuKurulum.containsKey(ad) || !_kurDurumuSorulan.add(ad)) {
        continue;
      }
      final istemci = c.istemci;
      unawaited(
        c.sunucuKurulumDurumunuYukle(ad).then((_) {
          if (!mounted || !identical(istemci, c.istemci)) return;
          // Sürüyorsa bitince ajanların durumu okunsun.
          if (c.sunucuKurulum[ad]?.calisiyor == true) _kurIzlenen.add(ad);
        }),
      );
    }
  }

  static const _eskiKopru = '__eski_kopru';

  /// Yüklenirken ilerleme, yüklenemediyse nedeni.
  Widget _bekle(String op) {
    final hata = _hatalar[op];
    // Bağlantı yokken sonsuz ilerleme yerine nedeni (profilin tüneli açılamadı gibi).
    if (c.baglanti == BaglantiDurumu.kapali ||
        c.baglanti == BaglantiDurumu.yetkisiz) {
      final neden = c.profilHatasi;
      return Text(
        neden == null
            ? tx('Köprüye bağlı değil.')
            : tx('Köprüye bağlı değil: {e}', {'e': neden}),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    if (hata == null) return const LinearProgressIndicator();
    return Text(
      hata == _eskiKopru
          ? tx(
              'Telefondaki köprü bu özelliği bilmiyor; aşağıdaki Köprü bölümünden güncelle.',
            )
          : hata,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    );
  }

  void _bildir(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<void> _yap(String ad, Future<void> Function() is_) async {
    setState(() => _calisan = ad);
    try {
      await is_();
    } catch (e) {
      _bildir('$e');
    } finally {
      if (mounted) setState(() => _calisan = null);
      await _yukle();
    }
  }

  /// Termux'ta bir komutu terminal açarak çalıştır; Android dışında komutu kopyala.
  Future<void> _terminalde(String komut, String aciklama) async {
    bool acildi;
    try {
      acildi = await Termux.terminaldeAc(komut);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: komut));
      acildi = false;
    }
    _bildir(
      acildi
          ? tx(
              '{x} Termux\'ta açılıyor. Açılmadıysa komut panoda: uzun bas → Paste → Enter.',
              {'x': aciklama},
            )
          : Termux.destekleniyor
          ? tx(
              '{x} komutu kopyalandı: {k} · Termux\'ta uzun bas → Paste → Enter.',
              {'x': aciklama, 'k': komut},
            )
          : tx('{x} komutu kopyalandı: {k}', {'x': aciklama, 'k': komut}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final gh = _gh;
    final ssh = _ssh;
    final anahtar = ssh?['anahtar'] as String?;
    final sunucular = ((ssh?['sunucular'] as List?) ?? const []).cast<Map>();
    final kategori = ayarKategorileri
        .where((k) => k.kimlik == widget.kategori)
        .firstOrNull;
    if (kategori == null) return _kategoriListesi(t);
    return Scaffold(
      appBar: AppBar(title: Text(kategori.ad), bottom: widget.secici),
      body: ListView(
        // Köprü değişince (makine seçimi) ya da bağlantı kurulunca kendi verisini
        // yükleyen bölümler (bilgisayar kontrolü, bağlı uygulamalar…) baştan
        // kurulur: eski makinenin bilgisi kalmaz, yeni bağlantıda yeniden yüklenir.
        key: ValueKey((
          identityHashCode(c.istemci),
          c.baglanti == BaglantiDurumu.bagli,
        )),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_k('ajanlar')) _ajanlarBolumu(t),
                  if (_k('ajanlar') && c.yetenek('genel_hafiza'))
                    _Bolum(
                      simge: Icons.psychology_outlined,
                      baslik: tx('Genel hafıza'),
                      aciklama: tx(
                        'Her projede geçerli tercihlerin. Bütün sohbetlerin ajanı '
                        'okur; sohbette "bunu genel hafızaya yaz" da diyebilirsin.',
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FilledButton.tonalIcon(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => HafizaSayfasi(calisma: c),
                            ),
                          ),
                          icon: const Icon(Icons.edit_note_rounded),
                          label: Text(tx('Gör ve düzenle')),
                        ),
                      ),
                    ),
                  if (_k('ajanlar') && c.yetenek('plan_akisi'))
                    _PlanBolumu(calisma: c),
                  if (_k('ses')) _sesBolumu(t),
                  if (_k('gorunum') && Bildirim.destekleniyor)
                    _ArkaPlanBolumu(calisma: c),
                  if (_k('termux')) _termuxBolumu(t),
                  if (_k('baglanti'))
                    _Bolum(
                      simge: Icons.hub_outlined,
                      baslik: 'GitHub',
                      aciklama: tx(
                        'Depoları klonlamak, push etmek ve PR açmak için GitHub CLI (gh).',
                      ),
                      child: gh == null
                          ? _bekle('gh_durum')
                          : gh['kurulu'] != true
                          ? _Satir(
                              metin: tx('gh kurulu değil.'),
                              dugme: FilledButton.tonal(
                                onPressed: _ghKur,
                                child: Text(tx('Kur')),
                              ),
                            )
                          : gh['giris'] != true
                          ? _Satir(
                              metin: tx('GitHub hesabına giriş yapılmamış.'),
                              dugme: FilledButton(
                                onPressed: () async {
                                  await girisPenceresi(context, c, 'gh');
                                  if (mounted) await _yukle();
                                },
                                child: Text(tx('Giriş yap')),
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _Satir(
                                  simge: Icon(
                                    Icons.check_circle,
                                    color: const Color(0xFF22C55E),
                                    size: 18,
                                  ),
                                  metin: tx('@{k} olarak bağlı', {
                                    'k': gh['kullanici'],
                                  }),
                                ),
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: OutlinedButton.icon(
                                    onPressed:
                                        anahtar == null || _calisan != null
                                        ? null
                                        : () => _yap('ghAnahtar', () async {
                                            await c.istemci.iste(
                                              'gh_anahtar_ekle',
                                            );
                                            _bildir(
                                              tx(
                                                'SSH anahtarı GitHub hesabına eklendi.',
                                              ),
                                            );
                                          }),
                                    icon: const Icon(Icons.key, size: 16),
                                    label: Text(
                                      tx('SSH anahtarını GitHub\'a ekle'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  if (_k('baglanti'))
                    _Bolum(
                      simge: Icons.key_outlined,
                      baslik: tx('SSH anahtarı'),
                      aciklama: tx(
                        'Sunuculara ve GitHub\'a şifresiz bağlanmak için. Gizli anahtar telefondan çıkmaz.',
                      ),
                      child: ssh == null
                          ? _bekle('ssh_durum')
                          : anahtar == null
                          ? _Satir(
                              metin: tx('Henüz anahtar yok.'),
                              dugme: FilledButton(
                                onPressed: _calisan != null
                                    ? null
                                    : () => _yap(
                                        'anahtar',
                                        () => c.istemci.iste(
                                          'ssh_anahtar_olustur',
                                        ),
                                      ),
                                child: Text(tx('Anahtar oluştur')),
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                KodKutusu(metin: anahtar, enFazla: 90),
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: anahtar),
                                      );
                                      _bildir(
                                        tx(
                                          'Açık anahtar kopyalandı. Sunucunun ~/.ssh/authorized_keys dosyasına ekle.',
                                        ),
                                      );
                                    },
                                    icon: const Icon(Icons.copy, size: 16),
                                    label: Text(tx('Açık anahtarı kopyala')),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  if (_k('kilit') && Kilit.destekleniyor) const _KilitBolumu(),
                  if (_k('baglanti') && c.yetenek('cihaz_anahtari'))
                    _CihazlarBolumu(key: ObjectKey(c.istemci), calisma: c),
                  if (_k('baglanti')) _KopruProfilleriBolumu(calisma: c.ana),
                  if (_k('baglanti') &&
                      c.profil == null &&
                      c.yetenek('kimlik_kanali'))
                    _Bolum(
                      simge: Icons.key_outlined,
                      baslik: tx('Sunuculara taşınan kimlikler'),
                      aciklama: tx(
                        'Bu cihazın köprüsünde durur, sunuculara yazılmaz. Atölye bir sunucuda '
                        'komut ya da ajan çalıştırırken SSH bağlantısı üzerinden yalnız o işe '
                        'verilir; sunucunun kendi girişi varsa önce o kullanılır.',
                      ),
                      child: _kimlik == null
                          ? _bekle('kimlik_durum')
                          : _kimlikBolumu(t),
                    ),
                  if (_k('baglanti'))
                    _Bolum(
                      simge: Icons.dns_outlined,
                      baslik: tx('Sunucular'),
                      aciklama: c.profil == null
                          ? tx(
                              'Ajanı SSH ile uzak bir makinede çalıştır. Kurulu değilse ajan buradan kurulur, girişi buradan yapılır.',
                            )
                          : tx(
                              'Bunlar {ad} köprüsünün sunucuları (oturumları {ad} çalıştırır). '
                              'Bu cihaza kayıtlı sunucular için yukarıda "Bu cihaz"ı seç.',
                              {'ad': c.profilAdi},
                            ),
                      sag: TextButton.icon(
                        onPressed: () => _sunucuDuzenle(),
                        icon: const Icon(Icons.add, size: 16),
                        label: Text(tx('Ekle')),
                      ),
                      child: ssh == null
                          ? _bekle('ssh_durum')
                          : sunucular.isEmpty
                          ? Text(
                              tx('Kayıtlı sunucu yok.'),
                              style: TextStyle(color: r.onSurfaceVariant),
                            )
                          : Column(
                              children: [
                                for (final s in sunucular)
                                  _sunucuSatiri(t, s.cast<String, dynamic>()),
                              ],
                            ),
                    ),
                  if (_k('baglanti') && _kopruTs?['destek'] == true)
                    _kopruTailscaleBolumu(t),
                  if (_k('baglanti') && TailscaleUygulama.destekleniyor)
                    const _TailscaleTelefonBolumu(),
                  if (_k('otomasyon')) _IstemlerBolumu(calisma: c),
                  if (_k('ajanlar') && c.yetenek('proje_izni'))
                    _ProjeIzinleriBolumu(calisma: c),
                  // Telefonda önce telefonun kendi uygulamaları (hangi makine
                  // seçili olursa olsun), sonra seçili makineninkiler.
                  if (_k('ajanlar'))
                    for (final m in {
                      if (Termux.destekleniyor) 'yerel',
                      c.profil?['id'] as String? ?? 'yerel',
                    })
                      ListenableBuilder(
                        listenable: c.ana.hedefCalismasi(m),
                        builder: (context, _) {
                          final y = c.ana.hedefCalismasi(m);
                          return y.yetenek('dis_istemci')
                              ? _BagliUygulamalarBolumu(
                                  key: ObjectKey(y.istemci),
                                  calisma: y,
                                )
                              : const SizedBox.shrink();
                        },
                      ),
                  if (_k('ajanlar') && c.yetenek('ekran'))
                    _BilgisayarKontroluBolumu(calisma: c),
                  if (_k('ajanlar') && Termux.destekleniyor)
                    _TelefonAdbBolumu(calisma: c.ana),
                  if (_k('otomasyon'))
                    _Bolum(
                      simge: Icons.schedule_outlined,
                      baslik: tx('Zamanlanmış işler'),
                      aciklama: tx(
                        'Belirlenen saatte yeni bir oturum açılır ve istem gönderilir. '
                        'Köprü açık olmalı; telefon uyurken en çok 30 dakika gecikebilir.',
                      ),
                      child: ZamanlanmisIsler(calisma: c),
                    ),
                  if (_k('otomasyon'))
                    _Bolum(
                      simge: Icons.playlist_play_rounded,
                      baslik: tx('Görev kuyruğu'),
                      aciklama: tx(
                        'Görevler sırayla yeni oturumlarda çalışır; telefonu kapatabilirsin '
                        '(köprü sunucuda çalışıyorsa sürer). Kota dolarsa seçtiğin ajana geçer.',
                      ),
                      child: GorevKuyrugu(calisma: c),
                    ),
                  if (_k('otomasyon'))
                    _Bolum(
                      simge: Icons.notifications_outlined,
                      baslik: tx('Bildirimler'),
                      child: BildirimAyarlari(calisma: c),
                    ),
                  if (_k('gorunum'))
                    _Bolum(
                      simge: Icons.palette_outlined,
                      baslik: tx('Görünüm'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ListenableBuilder(
                            listenable: c,
                            builder: (context, _) =>
                                SegmentedButton<ThemeModeSecimi>(
                                  segments: [
                                    ButtonSegment(
                                      value: ThemeModeSecimi.acik,
                                      label: Text(tx('Açık')),
                                      icon: const Icon(
                                        Icons.light_mode_outlined,
                                      ),
                                    ),
                                    ButtonSegment(
                                      value: ThemeModeSecimi.sistem,
                                      label: Text(tx('Sistem')),
                                      icon: const Icon(
                                        Icons.brightness_auto_outlined,
                                      ),
                                    ),
                                    ButtonSegment(
                                      value: ThemeModeSecimi.koyu,
                                      label: Text(tx('Koyu')),
                                      icon: const Icon(
                                        Icons.dark_mode_outlined,
                                      ),
                                    ),
                                  ],
                                  selected: {c.tema},
                                  onSelectionChanged: (s) =>
                                      c.temaDegistir(s.first),
                                ),
                          ),
                          const SizedBox(height: 16),
                          YaziBoyutuAyari(calisma: c),
                          const SizedBox(height: 16),
                          SahneAyari(calisma: c),
                          const SizedBox(height: 12),
                          ListenableBuilder(
                            listenable: c,
                            builder: (context, _) =>
                                DropdownButtonFormField<String>(
                                  initialValue: c.ayarlar.dil,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    labelText: tx('Dil'),
                                    prefixIcon: const Icon(Icons.translate),
                                    helperText: tx(
                                      'Arayüz ve ajanlara giden Atölye notları bu dilde olur.',
                                    ),
                                  ),
                                  items: [
                                    DropdownMenuItem(
                                      value: 'sistem',
                                      child: Text(
                                        tx('Sistem dili ({dil})', {
                                          'dil': Dil.sistemDili == 'tr'
                                              ? 'Türkçe'
                                              : 'English',
                                        }),
                                      ),
                                    ),
                                    const DropdownMenuItem(
                                      value: 'tr',
                                      child: Text('Türkçe'),
                                    ),
                                    const DropdownMenuItem(
                                      value: 'en',
                                      child: Text('English'),
                                    ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) c.dilDegistir(v);
                                  },
                                ),
                          ),
                          if (tepsiVar)
                            StatefulBuilder(
                              builder: (context, yenile) => SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(tx('Sistem tepsisinde kal')),
                                subtitle: Text(
                                  tx(
                                    'Pencereyi kapatınca Atölye tepside çalışmaya devam eder: ajanlar, '
                                    'onay ve bitiş bildirimleri sürer. Tepsiden "Çık" ile kapanır.',
                                  ),
                                ),
                                value: c.ayarlar.tepsideKal,
                                onChanged: (v) {
                                  c.ayarlar.tepsideKal = v;
                                  tepsiAyarla(v);
                                  yenile(() {});
                                },
                              ),
                            ),
                          if (Termux.destekleniyor)
                            ValueListenableBuilder<bool>(
                              valueListenable: tamEkran,
                              builder: (context, acik, _) => SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(tx('Tam ekran')),
                                subtitle: Text(
                                  tx(
                                    'Saat, bildirim ve gezinme çubukları gizlenir; '
                                    'kenardan kaydırınca bir an görünür.',
                                  ),
                                ),
                                value: acik,
                                onChanged: (v) {
                                  c.ayarlar.tamEkran = v;
                                  tamEkran.value = v;
                                  sistemCubuklariniUygula();
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (_k('gorunum') && Bildirim.destekleniyor)
                    _Bolum(
                      simge: Icons.widgets_outlined,
                      baslik: tx('Ana ekran widget\'ı'),
                      aciklama: tx(
                        'Çalışan ajanlar, onaylar, sohbetler, kullanım ve kısayollar ana ekranda. '
                        'Her widget ayrı ayarlanır: bölümler, düğmeler, renkler, yazı boyu.',
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonalIcon(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => WidgetAyarlari(calisma: c),
                            ),
                          ),
                          icon: const Icon(Icons.tune),
                          label: Text(tx('Widget\'ı ayarla')),
                        ),
                      ),
                    ),
                  if (_k('uygulama') && Termux.destekleniyor)
                    _GuncellemeBolumu(calisma: c.ana),
                  if (_k('uygulama') && !kIsWeb) const InenlerBolumu(),
                  if (_k('uygulama')) _kopruBolumu(t),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _ajanlarBolumu(ThemeData t) {
    final r = t.colorScheme;
    // Kurulum betiği bu cihazın Termux'una özgü: başka makinenin köprüsünde gösterilmez.
    final termux = Termux.destekleniyor && c.profil == null;
    // Köprüden ajan listesi gelmedi (bağlı değil ya da yükleniyor): durum
    // bilinmiyor; "kurulu değil" ve Kur gösterilmez.
    final bilinmiyor = c.ajanlar.isEmpty;
    final ajanlar = c.ajanlar.isNotEmpty
        ? c.ajanlar
        : const [
            {'ad': 'claude', 'kurulu': false},
            {'ad': 'codex', 'kurulu': false},
          ];
    final uzak = c.profil != null;
    return _Bolum(
      simge: Icons.smart_toy_outlined,
      baslik: tx('Ajanlar'),
      aciklama: uzak
          ? tx(
              'Bu ajanlar {ad} makinesinde çalışır; kurulum ve giriş orada yapılır. '
              'Bu cihazın ajanları için yukarıda "Bu cihaz"ı seç.',
              {'ad': c.profilAdi},
            )
          : tx(
              'Bu cihazdaki ajanlar: kurulu olmayanı buradan kurabilir, kurulu olanı güncelleyebilir ya da hesabına giriş yapabilirsin.',
            ),
      child: Column(
        children: [
          // hangi makine: girişin nerede yapılacağı belli olsun
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: r.secondaryContainer.withValues(alpha: .5),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  uzak ? Icons.dns_outlined : Icons.smartphone_rounded,
                  size: 16,
                  color: r.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    c.kopruEtiketi,
                    style: t.textTheme.labelLarge?.copyWith(
                      color: r.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (final a in ajanlar) ...[
            _ajanSatiri(t, a, termux: termux, bilinmiyor: bilinmiyor),
            // Başka bir ajan bu ajana iş verdiğinde ("bunu agy'ye yaptır")
            // kullanılacak model ve effort.
            if (a['kurulu'] == true && c.yetenek('gorev_varsayilani'))
              _gorevSatiri(t, a['ad'] as String),
          ],
          if (c.sunucuKurulum[''] case final k?
              when k.basladi && k.tur != 'tailscale')
            _sunucuKurulumDurumu(t, '', k),
          if (c.yetenek('mcp'))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => McpEkrani(calisma: c)),
                  ),
                  icon: const Icon(Icons.extension_outlined, size: 18),
                  label: Text(tx('MCP sunucuları')),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Bir ajanın adı, durumu ve düğmeleri. Dar ekranda (telefon, büyük yazı)
  /// düğmeler alta iner; ad ve durum harf harf bölünmez.
  Widget _ajanSatiri(
    ThemeData t,
    Map<String, dynamic> a, {
    required bool termux,
    required bool bilinmiyor,
  }) {
    final r = t.colorScheme;
    final bagli = c.baglanti == BaglantiDurumu.bagli;
    final bilgi = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(ajanAdi(a['ad'] as String), style: t.textTheme.titleSmall),
        Text(
          bilinmiyor
              ? (bagli ? tx('yükleniyor…') : tx('köprüye bağlı değil'))
              : a['api'] == true
              ? tx('Kurulum istemez; işi kendi API anahtarınla yapar')
              : a['kurulu'] == true
              ? [
                  a['surum'] as String? ?? tx('kurulu'),
                  if (a['yeni_surum'] != null)
                    tx('yeni sürüm: {v}', {'v': a['yeni_surum']}),
                ].join(' · ')
              : tx('kurulu değil'),
          style: t.textTheme.bodySmall?.copyWith(
            color: bilinmiyor || a['kurulu'] == true
                ? r.onSurfaceVariant
                : r.error,
          ),
        ),
        if (a['kurulu'] == true) _girisDurumu(t, a),
      ],
    );
    final dugmeler = <Widget>[
      // Giriş köprünün çalıştığı her yerde anlamlı; kurulum betiği yalnız Termux'a özgü.
      if (a['kurulu'] == true)
        (a['giris'] != true || a['giris_sorunu'] != null
            ? FilledButton.tonal
            : TextButton.new)(
          onPressed: () async {
            await girisPenceresi(context, c, a['ad'] as String);
            await c.yenile();
          },
          child: Text(
            a['api'] == true
                ? (a['giris'] == true
                      ? tx('Anahtarı değiştir')
                      : tx('Anahtar gir'))
                : a['giris'] == true && a['giris_sorunu'] == null
                ? tx('Yeniden giriş')
                : tx('Giriş yap'),
          ),
        ),
      if (termux && !bilinmiyor && a['api'] != true) ...[
        // Kurulum sürerken ikincisi başlatılmaz (köprü reddeder).
        ListenableBuilder(
          listenable: c.kurulum,
          builder: (context, _) =>
              (a['kurulu'] == true && a['yeni_surum'] == null
              ? OutlinedButton.new
              : FilledButton.new)(
                onPressed: c.kurulum.calisiyor
                    ? null
                    : () => ajanKur(context, c, a['ad'] as String),
                child: Text(a['kurulu'] == true ? tx('Güncelle') : tx('Kur')),
              ),
        ),
      ],
      // Termux dışında (masaüstü, başka makinenin köprüsü) köprü
      // o makinede kurar; paketle kuruluysa sudo parolasını sorar.
      if (!termux &&
          !bilinmiyor &&
          a['api'] != true &&
          c.yetenek('ajan_guncelle')) ...[
        (a['kurulu'] == true && a['yeni_surum'] == null
            ? OutlinedButton.new
            : FilledButton.new)(
          onPressed: c.sunucuKurulum['']?.calisiyor == true
              ? null
              : () => _sunucuyaKur('', [a['ad'] as String]),
          child: Text(a['kurulu'] == true ? tx('Güncelle') : tx('Kur')),
        ),
      ] else if (!termux &&
          !bilinmiyor &&
          a['ad'] == 'opencode' &&
          a['kurulu'] != true) ...[
        FilledButton(
          onPressed: () => opencodeKur(context, c),
          child: Text(tx('Kur')),
        ),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, k) {
          final dar =
              k.maxWidth < MediaQuery.textScalerOf(context).scale(1) * 460;
          final ust = Row(
            children: [
              AjanRozeti(ajan: a['ad'] as String, boyut: 30),
              const SizedBox(width: 12),
              Expanded(child: bilgi),
              if (!dar)
                for (final d in dugmeler) ...[const SizedBox(width: 4), d],
            ],
          );
          if (!dar || dugmeler.isEmpty) return ust;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ust,
              Padding(
                padding: const EdgeInsets.only(left: 42, top: 4),
                child: Wrap(spacing: 8, runSpacing: 4, children: dugmeler),
              ),
            ],
          );
        },
      ),
    );
  }

  /// "İş verilince" satırı: ana ajan bu ajana yan oturum açtığında model
  /// söylenmemişse bu model ve effort kullanılır.
  Widget _gorevSatiri(ThemeData t, String ajan) {
    final v = c.gorevVarsayilanlari[ajan];
    return Padding(
      padding: const EdgeInsets.only(left: 42, bottom: 6),
      child: Row(
        children: [
          Text(
            tx('İş verilince'),
            style: t.textTheme.bodySmall?.copyWith(
              color: t.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: modelCipi(
              calisma: c,
              ajan: ajan,
              model: v?['model'] as String?,
              effort: v?['effort'] as String?,
              rozet: false,
              altBaslik: tx('Başka bir ajan {x} iş verdiğinde', {
                'x': ajanaYonelme(ajan),
                'ajan': ajanAdi(ajan),
              }),
              sec: (m, e) async {
                try {
                  await c.gorevVarsayilaniSec(ajan, m, e);
                } catch (h) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(tx('Kaydedilemedi: {e}', {'e': h})),
                      ),
                    );
                  }
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Ajanın giriş durumu: hangi hesap, giriş yok ya da geçersiz (bir oturum
  /// giriş hatasıyla düştü: anahtar iptal edilmiş, süresi dolmuş…).
  Widget _girisDurumu(ThemeData t, Map a) {
    final r = t.colorScheme;
    final ham = a['giris_sorunu'] as String?;
    final k = ham?.toLowerCase() ?? '';
    final sorun = ham == null
        ? null
        : k.contains('refresh token') || k.contains('revoked')
        ? tx('giriş anahtarı iptal edilmiş; yeniden giriş yap')
        : k.contains('expired') || k.contains('süresi')
        ? tx('girişin süresi dolmuş; yeniden giriş yap')
        : k.contains('401') || k.contains('unauthori')
        ? tx('hesap yetkisi reddedildi; yeniden giriş yap')
        : tx('son oturum giriş hatasıyla düştü; yeniden giriş yap');
    final hesap = a['hesap'] as String?;
    final (simge, renk, metin) = sorun != null
        ? (
            Icons.error_outline_rounded,
            r.error,
            tx('Giriş geçersiz: {x}', {'x': sorun}),
          )
        : a['giris'] == true
        ? (
            Icons.check_circle_outline_rounded,
            const Color(0xFF16A34A),
            a['api'] == true
                ? tx('Anahtar kayıtlı')
                : hesap == null
                ? tx('Giriş var')
                : tx('Giriş var · {h}', {'h': hesap}),
          )
        : (
            Icons.cancel_outlined,
            r.error,
            a['api'] == true ? tx('Anahtar yok') : tx('Giriş yok'),
          );
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(simge, size: 13, color: renk),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              metin,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.textTheme.bodySmall?.copyWith(color: renk),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sesBolumu(ThemeData t) => _Bolum(
    simge: Icons.graphic_eq_rounded,
    baslik: tx('Yankı ve sesli konuşma'),
    aciklama: tx(
      'Yeni Yankı ve Asistan oturumlarının seçimleri. Bir sohbette '
      'değiştirdiğin seçim de buraya kaydedilir.',
    ),
    child: YankiAyarlari(
      calisma: c,
      secim: () => YankiSecimi.varsayilan(c.ayarlar),
      degisti: (y) async => setState(() => y.kaydet(c.ayarlar)),
    ),
  );

  Widget _kopruBolumu(ThemeData t) {
    final r = t.colorScheme;
    final surum = c.kopruSurumu;
    final eski = c.kopruEski;
    // Termux'a özgü düğmeler ve yerel port yalnız bu telefonun köprüsündeyken.
    final termux = Termux.destekleniyor && c.profil == null;
    // Güncelleme masaüstünde de, başka makinenin köprüsünde de yapılabilir.
    final guncellenir =
        Termux.destekleniyor || MasaustuKopru.destekleniyor || c.profil != null;
    return _Bolum(
      simge: Icons.cable_outlined,
      baslik: tx('Köprü'),
      aciklama: termux
          ? tx('Termux\'ta çalışan ve ajanları süren küçük servis.')
          : tx('Ajanları çalıştıran küçük servis.'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            eski
                ? (termux
                      ? tx(
                          'Sürüm {s} · güncel değil (en az {g} gerekiyor) · 127.0.0.1:{p}',
                          {
                            's': surum ?? '?',
                            'g': Calisma.gerekenKopruSurumu,
                            'p': c.ayarlar.port,
                          },
                        )
                      : tx('Sürüm {s} · güncel değil (en az {g} gerekiyor)', {
                          's': surum ?? '?',
                          'g': Calisma.gerekenKopruSurumu,
                        }))
                : termux
                ? tx('Sürüm {s} · 127.0.0.1:{p}', {
                    's': surum ?? '?',
                    'p': c.ayarlar.port,
                  })
                : tx('Sürüm {s}', {'s': surum ?? '?'}),
            style: t.textTheme.bodyMedium?.copyWith(
              color: eski ? r.error : null,
            ),
          ),
          if (c.kok != null)
            Text(
              c.kok!,
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            ),
          if (guncellenir) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                (eski ? FilledButton.icon : OutlinedButton.icon)(
                  onPressed: c.kopruGuncelleniyor
                      ? null
                      : () async {
                          final tamam = await c.kopruyuGuncelle();
                          _bildir(
                            tamam
                                ? tx('Köprü güncellendi.')
                                : termux
                                ? tx(
                                    'Köprü güncellenemedi; "Araçları yeniden kur"u dene.',
                                  )
                                : tx('Köprü güncellenemedi: {e}', {
                                    'e': c.hata ?? '?',
                                  }),
                          );
                          await _yukle();
                        },
                  icon: c.kopruGuncelleniyor
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.system_update, size: 18),
                  label: Text(tx('Köprüyü güncelle')),
                ),
                if (termux) ...[
                  OutlinedButton.icon(
                    onPressed: () =>
                        kurulumuCalistir(context, c, c.ayarlar.ajanlar),
                    icon: const Icon(Icons.restart_alt, size: 18),
                    label: Text(tx('Araçları yeniden kur')),
                  ),
                  TextButton(
                    onPressed: Termux.kopruyuBaslat,
                    child: Text(tx('Yeniden başlat')),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _termuxBolumu(ThemeData t) {
    final r = t.colorScheme;
    final d = _araclar;
    final araclar = ((d?['araclar'] as List?) ?? const []).cast<Map>();
    // Köprü bu telefonun Termux'unda mı: kurulum düğmeleri yalnız o zaman
    // (başka makineye bağlıyken paketler o makineye değil telefona kurulurdu).
    final termux = Termux.destekleniyor && (d == null || d['termux'] == true);
    // Termux dışında köprünün makinesindeki paket yöneticisi (pacman, apt, dnf):
    // kurulum komutu köprünün terminalinde hazır yazılır.
    final kurabilir = termux || d?['paket_yoneticisi'] != null;
    String gb(num? b) => b == null ? '?' : '${(b / 1e9).toStringAsFixed(1)} GB';
    return _Bolum(
      simge: Icons.terminal,
      baslik: termux
          ? tx('Termux ve geliştirme araçları')
          : tx('Geliştirme araçları'),
      aciklama: termux
          ? tx(
              'Kurulu olmayanlara dokunup işaretle, "Seçilenleri kur" ile topluca kur. '
              'Yıldızlılar projelerine göre önerilir. Ajanlar eksik araçları kendileri de kurabilir.',
            )
          : kurabilir
          ? tx(
              'Kurulu olmayanlara dokunup işaretle, "Seçilenleri kur" ile kur: komut köprünün '
              'makinesinde bir terminalde hazır yazılır, Enter\'a basıp gerekirse parolanı girersin. '
              'Yıldızlılar projelerine göre önerilir.',
            )
          : tx(
              'Köprünün makinesinde kurulu diller ve araçlar. Eksik olanları ajanlar '
              'kendileri kurabilir ya da sistemin paket yöneticisiyle kurabilirsin. '
              'Yıldızlılar projelerine göre önerilir.',
            ),
      sag: IconButton(
        tooltip: tx('Yenile'),
        onPressed: _yukle,
        icon: const Icon(Icons.refresh, size: 18),
      ),
      child: d == null
          ? _bekle('araclar')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ..._paketGruplari(t, araclar, kurabilir),
                const SizedBox(height: 10),
                Text(
                  tx('Boş alan: {b} / {t}', {
                        'b': gb(d['disk_bos'] as num?),
                        't': gb(d['disk_toplam'] as num?),
                      }) +
                      (termux
                          ? (d['depolama'] == true
                                ? tx(' · paylaşılan depolama bağlı')
                                : tx(' · paylaşılan depolama bağlı değil'))
                          : ''),
                  style: t.textTheme.bodySmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
                if (kurabilir) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _secilenPaketler.isEmpty
                            ? null
                            : () async {
                                final p = _secilenPaketler.join(' ');
                                setState(_secilenPaketler.clear);
                                await _paketIslemi(
                                  _paketKomutu(p),
                                  tx('Kurulum'),
                                );
                              },
                        icon: const Icon(Icons.download_outlined, size: 18),
                        label: Text(
                          _secilenPaketler.isEmpty
                              ? tx('Seçilenleri kur')
                              : tx('Seçilenleri kur ({n})', {
                                  'n': _secilenPaketler.length,
                                }),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _paketKur,
                        icon: const Icon(Icons.add_box_outlined, size: 18),
                        label: Text(tx('Adla kur')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            _paketIslemi(_paketKomutu(null), tx('Güncelleme')),
                        icon: const Icon(Icons.system_update_alt, size: 18),
                        label: Text(tx('Tümünü güncelle')),
                      ),
                      if (termux && d['depolama'] != true)
                        OutlinedButton.icon(
                          onPressed: () => _terminalde(
                            'termux-setup-storage',
                            tx('Depolama izni'),
                          ),
                          icon: const Icon(Icons.sd_storage_outlined, size: 18),
                          label: Text(tx('Depolama erişimi ver')),
                        ),
                      if (termux)
                        OutlinedButton.icon(
                          onPressed: () => _terminalde(
                            'pkg install -y proot-distro && proot-distro install ubuntu',
                            tx('Ubuntu kurulumu'),
                          ),
                          icon: const Icon(Icons.layers_outlined, size: 18),
                          label: Text(tx('Ubuntu (proot) kur')),
                        ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }

  /// Sunucudaki Atölye köprüsünü hazırlar (yoksa kurar), tünel anahtarını
  /// kısıtlı ekler ve o köprüye geçer.
  Future<void> _profilOlustur(String ad) async {
    setState(() => _calisan = 'profil:$ad');
    try {
      final r = await c.profilOlustur(ad);
      final durum = r['durum'] == 'servis'
          ? tx(
              'Köprü orada servis olarak kuruldu; bilgisayar açılınca kendiliğinden başlar.',
            )
          : r['durum'] == 'nohup'
          ? tx(
              'Köprü orada başlatıldı (servis kurulamadı; makine yeniden başlayınca yeniden bağlanman gerekebilir).',
            )
          : tx('Oradaki köprü zaten çalışıyordu.');
      _bildir(
        tx('{ad} bağlandı ({m}). {d}', {'ad': ad, 'm': r['ad'], 'd': durum}),
      );
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      _bildir('$ad: $e');
    } finally {
      if (mounted) setState(() => _calisan = null);
    }
  }

  /// Kurulmak üzere işaretlenen Termux paketleri.
  final _secilenPaketler = <String>{};

  /// Araçlar gruplara ayrılır; kurulu olmayanlar işaretlenip topluca kurulur.
  /// Projelerine göre önerilenler yıldızla gösterilir.
  List<Widget> _paketGruplari(ThemeData t, List<Map> araclar, bool termux) {
    final r = t.colorScheme;
    final gruplar = <String, List<Map>>{};
    for (final a in araclar) {
      (gruplar[a['grup'] as String? ?? tx('Araçlar')] ??= []).add(a);
    }
    final oneriler = [
      for (final a in araclar)
        if (a['oneri'] != null && a['paket'] != null) a['paket'] as String,
    ];
    return [
      if (termux && oneriler.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Icon(Icons.auto_awesome, size: 16, color: r.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  oneriler.length == 1
                      ? tx(
                          '1 paket öneriliyor (projelerine ve temel ihtiyaca göre).',
                        )
                      : tx(
                          '{n} paket öneriliyor (projelerine ve temel ihtiyaca göre).',
                          {'n': oneriler.length},
                        ),
                  style: t.textTheme.bodySmall,
                ),
              ),
              TextButton(
                onPressed: () =>
                    setState(() => _secilenPaketler.addAll(oneriler)),
                child: Text(tx('Önerilenleri seç')),
              ),
            ],
          ),
        ),
      for (final g in gruplar.entries) ...[
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 6),
          child: Text(
            g.key,
            style: t.textTheme.labelLarge?.copyWith(color: r.primary),
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [for (final a in g.value) _paketCipi(t, a, termux)],
        ),
        const SizedBox(height: 8),
      ],
    ];
  }

  Widget _paketCipi(ThemeData t, Map a, bool termux) {
    final r = t.colorScheme;
    final kurulu = a['surum'] != null;
    final paket = a['paket'] as String?;
    final oneri = a['oneri'] as String?;
    final aciklama = [
      a['aciklama'] as String? ?? '',
      if (kurulu) a['surum'] as String,
      if (!kurulu && paket != null) tx('paket: {p}', {'p': paket}),
      if (oneri != null) tx('önerilme nedeni: {x}', {'x': oneri}),
    ].where((x) => x.isNotEmpty).join('\n');
    if (kurulu || paket == null || !termux) {
      return Tooltip(
        message: aciklama,
        child: Chip(
          visualDensity: VisualDensity.compact,
          avatar: Icon(
            kurulu ? Icons.check_circle : Icons.circle_outlined,
            size: 15,
            color: kurulu ? const Color(0xFF22C55E) : r.outline,
          ),
          label: Text(
            a['ad'] as String,
            style: TextStyle(color: kurulu ? r.onSurface : r.onSurfaceVariant),
          ),
        ),
      );
    }
    return Tooltip(
      message: aciklama,
      child: FilterChip(
        visualDensity: VisualDensity.compact,
        avatar: oneri != null && !_secilenPaketler.contains(paket)
            ? Icon(Icons.auto_awesome, size: 15, color: r.primary)
            : null,
        label: Text(a['ad'] as String),
        selected: _secilenPaketler.contains(paket),
        onSelected: (v) => setState(
          () =>
              v ? _secilenPaketler.add(paket) : _secilenPaketler.remove(paket),
        ),
      ),
    );
  }

  Future<void> _paketKur() async {
    final termux = Termux.destekleniyor && _araclar?['termux'] == true;
    final ad = TextEditingController();
    final paket = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(termux ? tx('Termux paketi kur') : tx('Paket kur')),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: ad,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: termux
                      ? tx('ör. rust golang openjdk-21 dart')
                      : tx('paket adları, boşlukla ayrılmış'),
                ),
                onSubmitted: (v) => Navigator.pop(context, v),
              ),
              if (termux) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in const [
                      'nodejs-lts',
                      'python',
                      'rust',
                      'golang',
                      'openjdk-21',
                      'dart',
                      'clang',
                      'php',
                    ])
                      ActionChip(
                        label: Text(p),
                        onPressed: () => ad.text = '${ad.text} $p'.trim(),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, ad.text),
            child: Text(tx('Kur')),
          ),
        ],
      ),
    );
    final temiz = (paket ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => RegExp(r'^[a-z0-9][a-z0-9+.\-]*$').hasMatch(p))
        .join(' ');
    if (temiz.isEmpty) return;
    await _paketIslemi(_paketKomutu(temiz), tx('Kurulum'));
  }

  /// GitHub CLI'ı köprünün makinesinin paket yöneticisiyle kurar (Termux'ta
  /// pkg, masaüstünde pacman/apt/dnf). Araç listesi bu sayfada yüklenmediyse
  /// paket yöneticisini öğrenmek için önce o istenir.
  Future<void> _ghKur() async {
    if (_araclar == null) {
      if (Termux.destekleniyor && c.profil == null) {
        return _terminalde('pkg install -y gh', tx('Kurulum'));
      }
      try {
        final r = await c.istemci.iste('araclar');
        if (!mounted) return;
        setState(() => _araclar = r);
      } catch (e) {
        _bildir('$e');
        return;
      }
    }
    final d = _araclar!;
    if (d['termux'] != true && d['paket_yoneticisi'] == null) {
      _bildir(
        tx(
          'Köprünün makinesinde bilinen bir paket yöneticisi yok; gh\'yi elle kur.',
        ),
      );
      return;
    }
    // Paketin adı dağıtıma göre değişir (Arch'ta github-cli).
    final gh = ((d['araclar'] as List?) ?? const [])
        .whereType<Map>()
        .where((a) => a['komut'] == 'gh')
        .firstOrNull;
    await _paketIslemi(
      _paketKomutu(gh?['paket'] as String? ?? 'gh'),
      tx('Kurulum'),
    );
  }

  /// Kurulum ([paketler]) ya da güncelleme (null) komutu: köprünün bildirdiği
  /// paket yöneticisine göre (eski köprü bildirmez: Termux'un pkg'si).
  String _paketKomutu(String? paketler) {
    final y = (_araclar?['paket_yoneticisi'] as Map?)?.cast<String, dynamic>();
    if (y == null) {
      return paketler == null ? 'pkg upgrade -y' : 'pkg install -y $paketler';
    }
    return paketler == null
        ? y['guncelle'] as String
        : (y['kur'] as String).replaceAll('{p}', paketler);
  }

  /// Paket komutunu çalıştırır: köprü bu telefonun Termux'undaysa Termux'ta;
  /// değilse köprünün makinesinde bir terminalde hazır yazılır, kullanıcı
  /// inceleyip Enter'a basar ve gerekirse parolasını kendisi girer.
  Future<void> _paketIslemi(String komut, String baslik) async {
    if (Termux.destekleniyor && _araclar?['termux'] == true) {
      return _terminalde(komut, baslik);
    }
    final t = c.terminal('');
    String? hata;
    try {
      await t.baslat();
      hata = t.hata;
    } catch (e) {
      hata = '$e';
    }
    if (hata != null) {
      _bildir(tx('Terminal açılamadı: {e}', {'e': hata}));
      return;
    }
    t.yaz(komut);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TerminalSayfasi(
          calisma: c,
          cwd: t.cwd,
          oturum: t,
          baslik: tx('{x} · {yer}', {'x': baslik, 'yer': c.kopruEtiketi}),
          ipucu: tx(
            'Komut hazır: Enter\'a bas, istenirse parolanı gir. Bitince geri dön; liste yenilenir.',
          ),
        ),
      ),
    );
    await _yukle();
  }

  /// Bir sunucu: adı, adresi, son denemenin sonucu (tam genişlikte) ve
  /// düğmeler. Bağlantı anahtar yüzünden reddedildiyse "Anahtarı gönder" öne çıkar.
  Widget _sunucuSatiri(ThemeData t, Map<String, dynamic> s) {
    final r = t.colorScheme;
    final ad = s['ad'] as String;
    final sonuc = _sinanan[ad];
    final ssh = _sinananSsh[ad];
    final anahtarSorunu =
        sonuc != null &&
        sonuc.startsWith('✗') &&
        (ssh?['tur'] == 'yetki' || sonuc.contains('Permission denied'));
    final anahtarDegisti = sonuc != null && ssh?['tur'] == 'anahtar_degisti';
    final mesgul = _calisan != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.computer_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(ad, style: t.textTheme.titleMedium),
                    Text(
                      '${s['kullanici'] != null ? '${s['kullanici']}@' : ''}${s['host']}:${s['port']}'
                      '${(c.sunucuYol[ad] ?? s['yol']) == 'tailscale'
                          ? tx('  ·  Tailscale ile')
                          : s['tailscale'] != null
                          ? tx('  ·  Tailscale\'e ulaşılamıyor, internetten')
                          : s['uzerinden'] != null
                          ? tx('  ·  {x} üzerinden', {'x': s['uzerinden']})
                          : ''}',
                      style: t.textTheme.bodySmall?.copyWith(
                        color: r.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: tx('Düzenle'),
                onPressed: () => _sunucuDuzenle(s),
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: tx('Sil'),
                onPressed: () async {
                  final evet = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(tx('{ad} silinsin mi?', {'ad': ad})),
                      content: Text(
                        tx(
                          'Yalnız Atölye\'deki kayıt silinir; sunucuya dokunulmaz.',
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
                    await _yap(
                      'sil',
                      () => c.istemci.iste('sunucu_sil', {'ad': ad}),
                    );
                  }
                },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
          if (sonuc != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 4, 0, 0),
              child: Text(
                anahtarSorunu
                    ? tx(
                        '✗ Sunucu bu telefonun anahtarını tanımıyor. "Anahtarı gönder" ile bir kez parolanı girip ekleyebilirsin.',
                      )
                    : _sonucMetni(sonuc),
                style: t.textTheme.bodySmall?.copyWith(
                  color: sonuc.startsWith('✓') ? null : r.error,
                ),
              ),
            ),
          if (_sunucuAjan[ad] != null && c.yetenek('sunucu_ajan'))
            _sunucuAjanlari(t, ad, _sunucuAjan[ad]!),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 4, 0, 0),
            child: Wrap(
              spacing: 6,
              children: [
                if (c.yetenek('kopru_profili') && c.profil == null)
                  TextButton.icon(
                    onPressed: mesgul ? null : () => _profilOlustur(ad),
                    icon: _calisan == 'profil:$ad'
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.hub_outlined, size: 18),
                    label: Text(tx('Atölye\'sine bağlan')),
                  ),
                if (c.yetenek('kimlik_kanali') &&
                    c.profil == null &&
                    c.ayarlar.kopruProfilleri.any((p) => p['sunucu'] == ad))
                  TextButton.icon(
                    onPressed: mesgul ? null : () => _atolyeyiKaldir(ad),
                    style: TextButton.styleFrom(foregroundColor: r.error),
                    icon: _calisan == 'kaldir:$ad'
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.delete_sweep_outlined, size: 18),
                    label: Text(tx('Atölye\'yi kaldır')),
                  ),
                if (c.yetenek('ssh_terminal'))
                  TextButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TerminalSayfasi(
                          calisma: c,
                          cwd: '~',
                          oturum: c.sunucuTerminali(ad),
                          baslik: 'Terminal · $ad',
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.terminal_rounded, size: 18),
                    label: const Text('Terminal'),
                  ),
                TextButton.icon(
                  onPressed: mesgul ? null : () => _sunucuDene(ad),
                  icon: _calisan == 'dene:$ad'
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check, size: 18),
                  label: Text(tx('Dene')),
                ),
                (anahtarSorunu ? FilledButton.tonalIcon : TextButton.icon)(
                  onPressed: mesgul ? null : () => _anahtarGonder(s),
                  icon: _calisan == 'anahtar:$ad'
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.key_outlined, size: 18),
                  label: Text(tx('Anahtarı gönder')),
                ),
                if (anahtarDegisti)
                  FilledButton.tonalIcon(
                    onPressed: mesgul
                        ? null
                        : () async {
                            if (await anahtarDegistiDiyalogu(
                              context,
                              c,
                              ssh!,
                            )) {
                              await _sunucuDene(ad);
                            }
                          },
                    icon: const Icon(Icons.fingerprint, size: 18),
                    label: Text(tx('Anahtarı incele')),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Sunucudaki ajanlar: kurulu mu, giriş var mı; kurma ve giriş düğmeleri.
  /// Kurulum sürerken ilerlemesi altta akar.
  Widget _sunucuAjanlari(
    ThemeData t,
    String ad,
    List<Map<String, dynamic>> ajanlar,
  ) {
    final r = t.colorScheme;
    final kur = c.sunucuKurulum[ad];
    final kuruluyor = kur?.calisiyor == true;
    final mesgul = _calisan != null || kuruluyor;
    final eksik = [
      for (final a in ajanlar)
        if (a['kurulu'] != true) a['ad'] as String,
    ];
    final eskiler = [
      for (final a in ajanlar)
        if (a['yeni_surum'] != null) a['ad'] as String,
    ];
    Widget satir(Map<String, dynamic> a) {
      final ajan = a['ad'] as String;
      final kurulu = a['kurulu'] == true;
      final giris = a['giris'] == true;
      final (durum, renk) = !kurulu
          ? (tx('kurulu değil'), r.onSurfaceVariant)
          : giris
          ? (tx('giriş var'), const Color(0xFF22C55E))
          : (tx('giriş yok'), r.error);
      final surum = RegExp(r'\d+\.\d+\.\d+')
          .stringMatch(a['surum'] as String? ?? '');
      final yeni = a['yeni_surum'] as String?;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            AjanRozeti(ajan: ajan, boyut: 18),
            const SizedBox(width: 10),
            SizedBox(
              width: 96,
              child: Text(ajanKisaAdi(ajan), style: t.textTheme.bodyMedium),
            ),
            Expanded(
              child: Text(
                [
                  durum,
                  if (surum != null) yeni == null ? surum : '$surum → $yeni',
                ].join(' · '),
                style: t.textTheme.bodySmall?.copyWith(color: renk),
              ),
            ),
            if (yeni != null)
              TextButton(
                onPressed: mesgul ? null : () => _sunucuyaKur(ad, [ajan]),
                child: Text(tx('Güncelle')),
              ),
            if (!kurulu)
              TextButton(
                onPressed: mesgul ? null : () => _sunucuyaKur(ad, [ajan]),
                child: Text(tx('Kur')),
              )
            else if (!giris)
              FilledButton.tonal(
                onPressed: mesgul ? null : () => _sunucuGiris(ad, ajan),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(tx('Giriş yap')),
              ),
            if (kurulu)
              PopupMenuButton<String>(
                enabled: !mesgul,
                tooltip: tx('Diğer'),
                icon: const Icon(Icons.more_vert, size: 18),
                onSelected: (s) => switch (s) {
                  'giris' => _sunucuGiris(ad, ajan),
                  _ => _sunucuyaKur(ad, [ajan]),
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'giris',
                    child: Text(
                      giris
                          ? tx('Yeniden giriş yap')
                          : tx('Sunucuda giriş yap'),
                    ),
                  ),
                  PopupMenuItem(value: 'kur', child: Text(tx('Güncelle'))),
                ],
              )
            else
              const SizedBox(width: 40),
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(36, 8, 0, 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: r.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: r.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final a in ajanlar) satir(a),
          if (c.yetenek('kimlik_kanali') && c.profil == null)
            _sunucuKimlikSatiri(t, ad, _sunucuGh[ad], mesgul),
          if (c.yetenek('tailscale') && _sunucuTs.containsKey(ad))
            _sunucuTailscaleSatiri(t, ad, _sunucuTs[ad]!, mesgul),
          if (eskiler.length > 1 && !kuruluyor)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: mesgul ? null : () => _sunucuyaKur(ad, eskiler),
                icon: const Icon(Icons.system_update_alt, size: 18),
                label: Text(tx('Hepsini güncelle')),
              ),
            ),
          if (eksik.length > 1 && !kuruluyor)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: mesgul ? null : () => _sunucuyaKur(ad, eksik),
                icon: const Icon(Icons.download_outlined, size: 18),
                label: Text(tx('Eksikleri kur')),
              ),
            ),
          if (kur != null && kur.basladi) _sunucuKurulumDurumu(t, ad, kur),
        ],
      ),
    );
  }

  /// Sunucuya kimlik kanalı: GitHub, Claude anahtarı ve API anahtarları
  /// bu cihazın köprüsünden, yalnız Atölye'nin o sunucuda çalıştırdığı işlere
  /// verilir; sunucuya yazılmaz. Kapatılırsa hiçbiri gitmez.
  Widget _sunucuKimlikSatiri(
    ThemeData t,
    String ad,
    Map<String, dynamic>? gh,
    bool mesgul,
  ) {
    final r = t.colorScheme;
    final acik = _sunucuKimlik[ad] != false;
    final k = _kimlik;
    final tasinan = [
      if (k?['github'] == true && _gh?['giris'] == true) 'GitHub',
      if (k?['claude'] == true) 'Claude',
      if ((k?['anahtarlar'] as List?)?.isNotEmpty == true)
        (k!['anahtarlar'] as List).length == 1
            ? tx('1 API anahtarı')
            : tx('{n} API anahtarı', {'n': (k['anahtarlar'] as List).length}),
    ];
    final kendi = gh?['giris'] == true;
    final metin = !acik
        ? tx('kapalı: bu sunucuya kimlik gitmez')
        : [
            tasinan.isEmpty
                ? tx('köprüde taşınacak kimlik yok')
                : tx('köprüden: {x}', {'x': tasinan.join(', ')}),
            if (kendi) tx('GitHub: sunucunun kendi girişi önce'),
          ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: r.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Icon(Icons.key_outlined, size: 13, color: r.onSurface),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 96,
            child: Text(tx('Kimlikler'), style: t.textTheme.bodyMedium),
          ),
          Expanded(
            child: Text(
              metin,
              style: t.textTheme.bodySmall?.copyWith(
                color: acik ? r.onSurfaceVariant : r.error,
              ),
            ),
          ),
          Switch(
            value: acik,
            onChanged: mesgul
                ? null
                : (v) => _yap('kimlik:$ad', () async {
                    final x = await c.istemci.iste('sunucu_kimlik', {
                      'ad': ad,
                      'acik': v,
                    });
                    _sunucuKimlik[ad] = x['kimlik'] == true;
                  }),
          ),
        ],
      ),
    );
  }

  /// Atölye'yi sunucudan kaldırır; bu sunucunun köprü profili de silinir.
  Future<void> _atolyeyiKaldir(String ad) async {
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Atölye {ad} sunucusundan kaldırılsın mı?', {'ad': ad})),
        content: Text(
          tx(
            'Silinecekler: Atölye servisi ve köprüsü, ~/.atolye klasörü (köprü, '
            'Python ortamı, yardımcılar, oturum geçmişi), Atölye\'nin git '
            'kayıtları (refs/atolye), bu telefonun tünel anahtarı ve /tmp\'deki '
            'kimlik soketleri.\n\nDokunulmayacaklar: sunucunun kendi Claude, '
            'Codex ve GitHub girişleri, projelerin ve SSH anahtarın.\n\n'
            'Bu sunucuda çalışan Atölye oturumları kapanır. Geri alınamaz.',
          ),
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
            child: Text(tx('Kaldır')),
          ),
        ],
      ),
    );
    if (evet != true || !mounted) return;
    await _yap('kaldir:$ad', () async {
      await c.istemci.iste('uzak_kopru_kaldir', {'ad': ad});
      for (final p in [...c.ayarlar.kopruProfilleri]) {
        if (p['sunucu'] == ad) await c.profilSil(p['id'] as String);
      }
      _bildir(tx('{ad}: Atölye kaldırıldı.', {'ad': ad}));
    });
  }

  Widget _kimlikBolumu(ThemeData t) {
    final r = t.colorScheme;
    final k = _kimlik!;
    final kayitli = ((k['anahtarlar'] as List?) ?? const []).cast<String>();
    final bilinen = ((k['bilinen_anahtarlar'] as List?) ?? const [])
        .cast<String>();
    final mesgul = _calisan != null;
    Widget satir(String ad, String durum, bool var_, List<Widget> dugmeler) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              SizedBox(
                width: 150,
                child: Text(ad, style: t.textTheme.bodyMedium),
              ),
              Expanded(
                child: Text(
                  durum,
                  style: t.textTheme.bodySmall?.copyWith(
                    color: var_ ? const Color(0xFF22C55E) : r.onSurfaceVariant,
                  ),
                ),
              ),
              ...dugmeler,
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        satir(
          'GitHub',
          _gh?['giris'] == true
              ? (k['github'] == true
                    ? tx('@{k} · sunuculara verilir', {'k': _gh?['kullanici']})
                    : tx('verilmez'))
              : tx('bu cihazda GitHub girişi yok'),
          k['github'] == true && _gh?['giris'] == true,
          [
            Switch(
              value: k['github'] == true,
              onChanged: mesgul ? null : (v) => _kimlikAyarla({'github': v}),
            ),
          ],
        ),
        satir(
          'Claude',
          k['claude'] == true
              ? tx('sunucu anahtarı kayıtlı')
              : tx('yok (sunucuda kendi girişi gerekir)'),
          k['claude'] == true,
          [
            TextButton(
              onPressed: mesgul
                  ? null
                  : () async {
                      await girisPenceresi(context, c, 'claude_jeton');
                      if (mounted) await _yukle();
                    },
              child: Text(
                k['claude'] == true ? tx('Yenile') : tx('Anahtar al'),
              ),
            ),
            PopupMenuButton<String>(
              enabled: !mesgul,
              tooltip: tx('Diğer'),
              icon: const Icon(Icons.more_vert, size: 18),
              onSelected: (x) => x == 'sil'
                  ? _kimlikAyarla({'claude': null})
                  : _anahtarSor(
                      tx('Claude sunucu anahtarı'),
                      tx('claude setup-token çıktısı (sk-ant-oat01-…)'),
                      (v) => _kimlikAyarla({'claude': v}),
                    ),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'yapistir',
                  child: Text(tx('Anahtarı yapıştır')),
                ),
                if (k['claude'] == true)
                  PopupMenuItem(value: 'sil', child: Text(tx('Sil'))),
              ],
            ),
          ],
        ),
        for (final a in bilinen)
          satir(
            a,
            kayitli.contains(a) ? tx('kayıtlı') : '—',
            kayitli.contains(a),
            [
              if (kayitli.contains(a))
                IconButton(
                  tooltip: tx('Sil'),
                  onPressed: mesgul
                      ? null
                      : () => _kimlikAyarla({'anahtar': a, 'deger': null}),
                  icon: const Icon(Icons.delete_outline, size: 18),
                ),
              TextButton(
                onPressed: mesgul
                    ? null
                    : () => _anahtarSor(
                        a,
                        tx('Anahtar'),
                        (v) => _kimlikAyarla({'anahtar': a, 'deger': v}),
                      ),
                child: Text(kayitli.contains(a) ? tx('Değiştir') : tx('Ekle')),
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _kimlikAyarla(Map<String, dynamic> m) =>
      _yap('kimlik', () async {
        _kimlik = await c.istemci.iste('kimlik_ayarla', m);
      });

  Future<void> _anahtarSor(
    String baslik,
    String etiket,
    Future<void> Function(String) kaydet,
  ) async {
    final kutu = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(baslik),
        content: TextField(
          controller: kutu,
          autofocus: true,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: etiket),
          onSubmitted: (x) => Navigator.pop(context, x.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, kutu.text.trim()),
            child: Text(tx('Kaydet')),
          ),
        ],
      ),
    );
    kutu.dispose();
    if (v != null && v.isNotEmpty) await kaydet(v);
  }

  Widget _sunucuKurulumDurumu(ThemeData t, String ad, KurulumDurumu k) {
    final r = t.colorScheme;
    final son = k.satirlar.length > 4
        ? k.satirlar.sublist(k.satirlar.length - 4)
        : k.satirlar;
    final (simge, metin, renk) = k.calisiyor
        ? (
            null,
            k.adim.isEmpty ? tx('Sunucuya bağlanılıyor…') : k.adim,
            r.onSurface,
          )
        : k.basarili
        ? (
            Icons.check_circle,
            k.tur == 'tailscale'
                ? tx('Tailscale ağına bağlandı{x}', {
                    'x': k.tailscale?['ad'] != null
                        ? ' · ${k.tailscale!['ad']}'
                        : '',
                  })
                : tx('Kurulum tamamlandı'),
            const Color(0xFF22C55E),
          )
        : (
            Icons.error_outline,
            k.hata ?? tx('Kurulum tamamlanamadı.'),
            r.error,
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (simge == null)
                const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(simge, size: 16, color: renk),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  metin,
                  style: t.textTheme.bodySmall?.copyWith(
                    color: renk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (k.calisiyor)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => c.sunucuKurulumunuIptalEt(ad),
                  child: Text(tx('İptal')),
                ),
            ],
          ),
          if (k.tur == 'tailscale' && k.calisiyor && k.url != null)
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 4),
              child: Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => _adresAc(k.url!),
                    icon: const Icon(Icons.open_in_browser, size: 18),
                    label: Text(tx('Giriş sayfasını aç')),
                  ),
                  Text(
                    tx(
                      'Tailscale hesabınla gir; bitince burası kendiliğinden ilerler.',
                    ),
                    style: t.textTheme.bodySmall?.copyWith(
                      color: r.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          for (final s in son)
            if (s.tur != 'adim')
              Padding(
                padding: const EdgeInsets.only(left: 22, top: 2),
                child: Text(
                  s.metin,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodySmall?.copyWith(
                    color: s.tur == 'uyari' ? r.error : r.onSurfaceVariant,
                    fontFamily: 'monospace',
                    fontSize: 11,
                  ),
                ),
              ),
        ],
      ),
    );
  }

  /// Sunucudaki Tailscale: kurulu mu, tailnet'e bağlı mı; kurma/bağlama düğmesi.
  Widget _sunucuTailscaleSatiri(
    ThemeData t,
    String ad,
    Map<String, dynamic> ts,
    bool mesgul,
  ) {
    final r = t.colorScheme;
    final kurulu = ts['kurulu'] == true;
    final bagli = ts['bagli'] == true;
    final tsAd = (ts['ad'] ?? ts['ip']) as String?;
    final (durum, renk) = !kurulu
        ? (tx('kurulu değil'), r.onSurfaceVariant)
        : bagli
        ? (tsAd ?? tx('bağlı'), const Color(0xFF22C55E))
        : ts['durum'] == 'NeedsLogin'
        ? (tx('giriş süresi doldu'), r.error)
        : (tx('bağlı değil'), r.error);
    final uyari = _tsUyari(t, ts, ad);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.hub_outlined, size: 18),
              const SizedBox(width: 10),
              const SizedBox(width: 96, child: Text('Tailscale')),
              Expanded(
                child: Text(
                  durum,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodySmall?.copyWith(color: renk),
                ),
              ),
              if (!bagli)
                FilledButton.tonal(
                  onPressed: mesgul ? null : () => _tailscaleKur(ad),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(kurulu ? tx('Bağla') : tx('Kur ve bağla')),
                ),
              if (bagli)
                PopupMenuButton<String>(
                  enabled: !mesgul,
                  tooltip: tx('Diğer'),
                  icon: const Icon(Icons.more_vert, size: 18),
                  onSelected: (_) => _tailscaleKur(ad),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'kur', child: Text(tx('Güncelle'))),
                  ],
                )
              else
                const SizedBox(width: 8),
            ],
          ),
          ?uyari,
        ],
      ),
    );
  }

  /// Tailscale girişinin (anahtarın) süresi: Tailscale varsayılan olarak 180
  /// günde bir yeniden giriş ister; süre dolunca makine ağdan düşer. Süre
  /// yaklaşınca uyarır, dolduysa yeniden girişi söyler; süre yönetim panelinde
  /// kapatılabilir ("Disable key expiry"). [ad] boşsa köprünün makinesi.
  Widget? _tsUyari(ThemeData t, Map<String, dynamic> ts, String ad) {
    final r = t.colorScheme;
    final makine = ad.isEmpty
        ? (ts['makine'] as String? ?? tx('bu makine'))
        : ad;
    String metin;
    Color renk;
    if (ts['durum'] == 'NeedsLogin') {
      metin = tx(
        '{m} Tailscale ağından düştü: girişin süresi doldu. "Bağla" ile yeniden gir; '
        'bir daha olmaması için yönetim panelinde süreyi kapat.',
        {'m': makine},
      );
      renk = r.error;
    } else {
      final b = DateTime.tryParse(ts['bitis'] as String? ?? '');
      if (ts['bagli'] != true || b == null) return null;
      final gun = b.difference(DateTime.now()).inDays;
      metin = gun <= 30
          ? tx(
              '{m} için Tailscale girişi {n} gün sonra bitiyor; bitince makine ağdan '
              'düşer. Sürekli açık bir makine için süreyi kapat.',
              {'m': makine, 'n': gun < 0 ? 0 : gun},
            )
          : tx(
              'Tailscale girişi {n} gün sonra yenilenmeli. Sürekli açık bir makine '
              'için süreyi kapatmak daha iyi.',
              {'n': gun},
            );
      renk = gun <= 30 ? const Color(0xFFF59E0B) : r.onSurfaceVariant;
    }
    return Padding(
      padding: const EdgeInsets.only(left: 28, top: 2),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(metin, style: t.textTheme.bodySmall?.copyWith(color: renk)),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            onPressed: () =>
                _adresAc('https://login.tailscale.com/admin/machines'),
            child: Text(tx('Süreyi kapat')),
          ),
        ],
      ),
    );
  }

  Future<void> _kopruTsYenile() async {
    try {
      final r = await c.istemci.iste('tailscale_durum');
      if (mounted) setState(() => _kopruTs = r);
    } catch (_) {}
  }

  /// Köprünün çalıştığı makine (ör. ofis PC'si): Tailscale'i SSH'sız, köprünün
  /// kendisi kurar. Telefon köprüsünde (Termux) görünmez; orada uygulama var.
  Widget _kopruTailscaleBolumu(ThemeData t) {
    final r = t.colorScheme;
    final ts = _kopruTs!;
    final kur = c.sunucuKurulum[''];
    final kuruluyor = kur?.calisiyor == true;
    final bagli = ts['bagli'] == true;
    final kurulu = ts['kurulu'] == true;
    final makine = (ts['makine'] as String?) ?? tx('bu makine');
    final tsAd = (ts['ad'] ?? ts['ip']) as String?;
    return _Bolum(
      simge: Icons.hub_outlined,
      baslik: tx('{m} makinesinde Tailscale', {'m': makine}),
      aciklama: tx(
        'Köprünün çalıştığı bu makineyi Tailscale ağına kat: sabit IP ya da port '
        'yönlendirmesi olmadan her yerden ulaşılır. Kurulumu köprü yapar; sudo '
        'parolası gerekirse sorulur.',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                bagli ? Icons.check_circle : Icons.info_outline,
                size: 18,
                color: bagli ? const Color(0xFF22C55E) : r.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  bagli
                      ? tx('Bağlı · {a}', {'a': tsAd ?? ''})
                      : ts['durum'] == 'NeedsLogin'
                      ? tx('Giriş süresi doldu.')
                      : kurulu
                      ? tx('Kurulu ama bağlı değil.')
                      : tx('Kurulu değil.'),
                ),
              ),
              if (!bagli)
                FilledButton.tonal(
                  onPressed: kuruluyor || _calisan != null
                      ? null
                      : () => _tailscaleKur(''),
                  child: Text(kurulu ? tx('Bağla') : tx('Kur ve bağla')),
                ),
            ],
          ),
          ?_tsUyari(t, ts, ''),
          if (bagli && _tsDinle != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tx("Tailscale'den bağlanmaya izin ver")),
              subtitle: Text(
                _tsDinle!['dinliyor'] == true
                    ? tx(
                        'Açık · {a}:{p}. Telefonun bu makineye SSH olmadan bağlanır; '
                        'yalnız senin Tailscale hesabındaki cihazlar kabul edilir.',
                        {'a': _tsDinle!['adres'] ?? '', 'p': _tsDinle!['port']},
                      )
                    : tx(
                        'Telefonun bu makineye SSH açmadan, Tailscale üzerinden doğrudan '
                        'bağlansın. Yalnız senin Tailscale hesabındaki cihazlar kabul edilir.',
                      ),
              ),
              value: _tsDinle!['acik'] == true,
              onChanged: _tsDinleYaziliyor
                  ? null
                  : (v) async {
                      setState(() => _tsDinleYaziliyor = true);
                      try {
                        final r = await c.istemci.iste('ts_dinle_ayar', {
                          'acik': v,
                        });
                        if (mounted) setState(() => _tsDinle = r);
                        // Duvar engelliyorsa açılış tek dokunuşta bitsin
                        if (v && (r['duvar'] as Map?)?['engelli'] == true) {
                          await _tsDuvarAc();
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text('$e')));
                        }
                      } finally {
                        if (mounted) setState(() => _tsDinleYaziliyor = false);
                      }
                    },
            ),
          if (bagli &&
              _tsDinle?['acik'] == true &&
              (_tsDinle?['duvar'] as Map?)?['engelli'] == true)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.shield_outlined,
                    size: 18,
                    color: Color(0xFFF59E0B),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tx(
                        'Güvenlik duvarı {p} portunu engelliyor; telefon '
                        'Tailscale\'den bağlanamaz.',
                        {'p': _tsDinle!['port']},
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: _tsDinleYaziliyor
                        ? null
                        : () async {
                            setState(() => _tsDinleYaziliyor = true);
                            try {
                              await _tsDuvarAc();
                            } catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(
                                  context,
                                ).showSnackBar(SnackBar(content: Text('$e')));
                              }
                            } finally {
                              if (mounted) {
                                setState(() => _tsDinleYaziliyor = false);
                              }
                            }
                          },
                    child: Text(tx('Duvarda aç')),
                  ),
                ],
              ),
            ),
          if (kur != null && kur.basladi && kur.tur == 'tailscale')
            _sunucuKurulumDurumu(t, '', kur),
        ],
      ),
    );
  }

  /// Bu köprünün makinesinde güvenlik duvarını Tailscale ağına açar.
  Future<void> _tsDuvarAc() async {
    final r = await c.tsDuvarAc(
      (yanlis) => sudoParolasiSor(
        context,
        makine: _tsDinle?['makine'] ?? tx('bu makine'),
        aciklama: tx(
          'Güvenlik duvarında Atölye köprüsünün portunu yalnız Tailscale '
          'ağına açmak için sudo parolan gerekiyor. Yalnız bu işte '
          'kullanılır, kaydedilmez.',
        ),
        yanlis: yanlis,
      ),
    );
    if (mounted) setState(() => _tsDinle = r);
  }

  /// Sunucuya Tailscale kurar ve bağlar. Giriş adresi gelince tarayıcıda açılır
  /// ([_ciz]); sudo parolası gerekirse sorulur ve yeniden başlatılır.
  Future<void> _tailscaleKur(
    String ad, {
    bool parolaSor = false,
    bool yanlis = false,
  }) async {
    String? parola;
    if (parolaSor) {
      parola = await _sudoParolasi(ad, yanlis: yanlis);
      if (parola == null || parola.isEmpty) return;
    }
    _kurIzlenen.add(ad);
    await c.sunucuyaTailscale(ad, parola: parola);
  }

  Future<String?> _sudoParolasi(String ad, {bool yanlis = false}) =>
      sudoParolasiSor(
        context,
        makine: ad.isEmpty ? (_kopruTs?['makine'] ?? tx('bu makine')) : ad,
        aciklama: tx(
          'Tailscale\'i kurmak için sunucudaki hesabının sudo '
          'parolası gerekiyor. Yalnız bu kurulumda kullanılır, '
          'kaydedilmez.',
        ),
        yanlis: yanlis,
      );

  /// Ajanları kurar ya da günceller; [ad] boşsa köprünün kendi makinesinde.
  Future<void> _sunucuyaKur(
    String ad,
    List<String> ajanlar, {
    String? parola,
  }) async {
    _kurIzlenen.add(ad);
    await c.sunucuyaKur(ad, ajanlar, parola: parola);
  }

  /// CLI o makinede sistem paketiyle kuruluysa güncellemesi sudo ister.
  Future<void> _ajanlariParolaylaKur(
    String ad,
    List<String> ajanlar, {
    required bool yanlis,
  }) async {
    final parola = await sudoParolasiSor(
      context,
      makine: ad.isEmpty ? c.kopruEtiketi : ad,
      aciklama: tx(
        '{a} bu makinede sistem genelinde kurulu; güncellemek için sudo '
        'parolası gerekiyor. Yalnız bu güncellemede kullanılır, kaydedilmez.',
        {'a': ajanlar.map(ajanKisaAdi).join(', ')},
      ),
      yanlis: yanlis,
    );
    if (parola == null || parola.isEmpty) return;
    await _sunucuyaKur(ad, ajanlar, parola: parola);
  }

  Future<void> _sunucuGiris(String ad, String ajan) async {
    await girisPenceresi(context, c, ajan, sunucu: ad);
    if (mounted) await _sunucuDene(ad);
  }

  Future<void> _sunucuDene(String ad) =>
      _yap('dene:$ad', () => _sunucuyuSina(ad));

  /// Sunucuyu dener ve sonuçları ([_sinanan], ajanlar, Tailscale…) yazar;
  /// hata atmaz. [_yap]'sız da çağrılabilir (kurulum bitince).
  Future<void> _sunucuyuSina(String ad) async {
    final istemci = c.istemci;
    try {
      final r = await istemci.iste('sunucu_dene', {'ad': ad});
      if (!identical(istemci, c.istemci)) return;
      final araclar = (r['araclar'] as List).join(', ');
      // Metin gösterilirken çevrilir: bkz. [_sonucMetni].
      _sinanan[ad] = '✓$araclar';
      final ajanlar = r['ajanlar'];
      if (ajanlar is List) {
        _sunucuAjan[ad] = ajanlar
            .cast<Map>()
            .map((m) => m.cast<String, dynamic>())
            .toList();
      }
      if (r['kimlik'] is bool) _sunucuKimlik[ad] = r['kimlik'] as bool;
      final ts = r['tailscale'];
      if (ts is Map) {
        _sunucuTs[ad] = ts.cast<String, dynamic>();
      } else {
        _sunucuTs.remove(ad);
      }
      final gh = r['github'];
      if (gh is Map) {
        _sunucuGh[ad] = gh.cast<String, dynamic>();
      } else {
        _sunucuGh.remove(ad);
      }
      _sinananSsh.remove(ad);
    } catch (e) {
      // Bu arada makine değiştiyse eski köprünün hatası yeni sayfaya yazılmasın.
      if (!identical(istemci, c.istemci)) return;
      _sinanan[ad] = '✗ $e';
      final a = sshAyrintisi(e);
      if (a != null) {
        _sinananSsh[ad] = a;
      } else {
        _sinananSsh.remove(ad);
      }
    }
  }

  /// [_sinanan]'daki ham sonucun ekranda görünen metni (seçili dilde).
  String _sonucMetni(String s) {
    if (s.startsWith('✓')) {
      final araclar = s.substring(1);
      return tx('✓ bağlandı · {x}', {
        'x': araclar.isEmpty ? tx('ajan bulunamadı') : araclar,
      });
    }
    if (s.startsWith(_anahtarHatasi)) {
      return tx('✗ Anahtar gönderilemedi: {e}', {
        'e': s.substring(_anahtarHatasi.length),
      });
    }
    return s;
  }

  static const _anahtarHatasi = '✗anahtar:';

  /// Bu telefonun SSH anahtarını sunucuya ekler (ssh-copy-id gibi): parola
  /// bir kez sorulur, köprü onu yalnız bu bağlantı için kullanır, saklamaz.
  Future<void> _anahtarGonder(Map<String, dynamic> s) async {
    final ad = s['ad'] as String;
    final hedef =
        '${s['kullanici'] != null ? '${s['kullanici']}@' : ''}${s['host']}';
    final parola = TextEditingController();
    var gizli = true;
    final tamam = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, yenile) => AlertDialog(
          title: Text(tx('Anahtarı sunucuya gönder')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx(
                    '{h} hesabının parolasını bir kez gir. Bu telefonun SSH '
                    'anahtarı (yoksa şimdi oluşturulur) sunucudaki '
                    '~/.ssh/authorized_keys dosyasına eklenir; sonra Atölye '
                    'parolasız bağlanır. Parola kaydedilmez.',
                    {'h': hedef},
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: parola,
                  autofocus: true,
                  obscureText: gizli,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: tx('Parola'),
                    suffixIcon: IconButton(
                      tooltip: gizli ? tx('Göster') : tx('Gizle'),
                      onPressed: () => yenile(() => gizli = !gizli),
                      icon: Icon(
                        gizli ? Icons.visibility : Icons.visibility_off,
                      ),
                    ),
                  ),
                  onSubmitted: (_) => Navigator.pop(context, true),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tx('Vazgeç')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tx('Gönder')),
            ),
          ],
        ),
      ),
    );
    final p = parola.text;
    parola.dispose();
    if (tamam != true || p.isEmpty) return;
    await _yap('anahtar:$ad', () async {
      try {
        final r = await c.istemci.iste('sunucu_anahtar_gonder', {
          'ad': ad,
          'parola': p,
        });
        _bildir(
          r['vardi'] == true
              ? tx('Anahtar zaten sunucudaydı.')
              : tx('Anahtar eklendi. Bağlantı deneniyor…'),
        );
      } catch (e) {
        _sinanan[ad] = '$_anahtarHatasi$e';
        return;
      }
    });
    if (_sinanan[ad]?.startsWith(_anahtarHatasi) != true) {
      await _sunucuDene(ad);
    }
  }

  Future<void> _sunucuDuzenle([Map<String, dynamic>? s]) async {
    final ad = TextEditingController(text: s?['ad'] as String? ?? '');
    final host = TextEditingController(text: s?['host'] as String? ?? '');
    final kullanici = TextEditingController(
      text: s?['kullanici'] as String? ?? '',
    );
    final port = TextEditingController(text: '${s?['port'] ?? 22}');
    final klasor = TextEditingController(text: s?['klasor'] as String? ?? '~');
    // Atlama: bu sunucuya yalnız başka bir kayıtlı sunucu üzerinden ulaşılıyorsa
    // (ör. ofisteki yerel ağda, dışarı açık olmayan bir makine).
    final digerleri = [
      for (final x in (_ssh?['sunucular'] as List? ?? const []))
        if (x is Map && x['ad'] != s?['ad']) x['ad'] as String,
    ];
    String? uzerinden = s?['uzerinden'] as String?;
    if (uzerinden != null && !digerleri.contains(uzerinden)) uzerinden = null;
    final kaydet = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, yenile) => AlertDialog(
          title: Text(s == null ? tx('Sunucu ekle') : tx('Sunucuyu düzenle')),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: ad,
                    decoration: InputDecoration(
                      labelText: tx('Ad'),
                      hintText: tx('ev-sunucusu'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: host,
                    decoration: InputDecoration(
                      labelText: tx('Adres'),
                      hintText: tx('Sabit IP, alan adı ya da Tailscale adı'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: kullanici,
                          decoration: InputDecoration(
                            labelText: tx('Kullanıcı'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 90,
                        child: TextField(
                          controller: port,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Port'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: klasor,
                    decoration: InputDecoration(
                      labelText: tx('Varsayılan klasör'),
                      hintText: tx('/home/kullanici/projeler'),
                    ),
                  ),
                  if (digerleri.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String?>(
                      initialValue: uzerinden,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: tx('Bağlantı'),
                        helperText: tx(
                          'Sunucu yalnız başka bir makinenin ağından görünüyorsa '
                          '(ör. ofisteki yerel IP) o makineyi seç.',
                        ),
                        helperMaxLines: 3,
                      ),
                      items: [
                        DropdownMenuItem(
                          value: null,
                          child: Text(tx('Doğrudan')),
                        ),
                        for (final d in digerleri)
                          DropdownMenuItem(
                            value: d,
                            child: Text(tx('{x} üzerinden', {'x': d})),
                          ),
                      ],
                      onChanged: (v) => yenile(() => uzerinden = v),
                    ),
                  ],
                  const SizedBox(height: 8),
                  _BaglantiRehberi(anahtar: _ssh?['anahtar'] as String?),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tx('Vazgeç')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tx('Kaydet')),
            ),
          ],
        ),
      ),
    );
    if (kaydet != true) return;
    final yeniAd = ad.text.trim();
    var kaydedildi = false;
    await _yap('kaydet', () async {
      await c.istemci.iste('sunucu_kaydet', {
        'ad': ad.text.trim(),
        'eski_ad': ?s?['ad'],
        'host': host.text.trim(),
        'kullanici': kullanici.text.trim(),
        'port': int.tryParse(port.text) ?? 22,
        'klasor': klasor.text.trim(),
        'uzerinden': ?uzerinden,
      });
      kaydedildi = true;
    });
    // Ajanların ve kurulumun durumu elle "Dene"ye basmadan görünsün.
    if (kaydedildi && mounted && yeniAd.isNotEmpty) await _sunucuDene(yeniAd);
  }
}

/// Bu telefondaki Tailscale uygulaması: kurulu mu; Atölye içinden indirip
/// kurma, Play Store'dan kurma ve açma. Tailscale Android'de VPN olarak çalışır,
/// Termux'taki köprü de sunuculara onun üzerinden ulaşır.
class _TailscaleTelefonBolumu extends StatefulWidget {
  const _TailscaleTelefonBolumu();

  @override
  State<_TailscaleTelefonBolumu> createState() =>
      _TailscaleTelefonBolumuState();
}

class _TailscaleTelefonBolumuState extends State<_TailscaleTelefonBolumu> {
  bool? _kurulu;
  TailscaleIndirici? _indirici;
  String? _hata;

  /// Kurulum ekranından ya da Tailscale'den dönünce durum tazelenir.
  late final _yasam = AppLifecycleListener(onResume: _bak);

  @override
  void initState() {
    super.initState();
    _yasam;
    _bak();
  }

  @override
  void dispose() {
    _yasam.dispose();
    super.dispose();
  }

  Future<void> _bak() async {
    final k = await TailscaleUygulama.kurulu();
    if (mounted) setState(() => _kurulu = k);
  }

  Future<void> _indirVeKur() async {
    if (!await Termux.kurulumIzniVar()) {
      await Termux.kurulumIzniAc();
      if (mounted) {
        setState(
          () => _hata = tx(
            'Atölye\'ye "bilinmeyen uygulamaları yükleme" izni ver, sonra yeniden dene.',
          ),
        );
      }
      return;
    }
    final i = TailscaleIndirici();
    setState(() {
      _indirici = i;
      _hata = null;
    });
    try {
      final yol = await i.indir();
      await Termux.apkKur(yol);
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    } finally {
      if (mounted) setState(() => _indirici = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final kucuk = t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant);
    final i = _indirici;
    return _Bolum(
      simge: Icons.hub_outlined,
      baslik: tx('Bu telefonda Tailscale'),
      aciklama: tx(
        'Sunuculara evin ya da ofisin dışından ulaşmak için. Tailscale telefonda VPN '
        'olarak çalışır; köprü de onun üzerinden bağlanır. Sunucuları aynı '
        'hesapla bağlamak için sunucu satırındaki "Tailscale"i kullan.',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _kurulu == true ? Icons.check_circle : Icons.info_outline,
                size: 18,
                color: _kurulu == true
                    ? const Color(0xFF22C55E)
                    : r.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _kurulu == null
                      ? tx('Bakılıyor…')
                      : _kurulu!
                      ? tx('Kurulu. Açıp hesabınla gir ve bağlan.')
                      : tx('Kurulu değil.'),
                ),
              ),
            ],
          ),
          if (i != null) ...[
            const SizedBox(height: 10),
            ValueListenableBuilder<double?>(
              valueListenable: i.ilerleme,
              builder: (_, v, _) => LinearProgressIndicator(value: v),
            ),
            const SizedBox(height: 4),
            ValueListenableBuilder<String>(
              valueListenable: i.durum,
              builder: (_, d, _) => Text(d, style: kucuk),
            ),
          ],
          if (_hata != null) ...[
            const SizedBox(height: 6),
            Text(
              _hata!,
              style: t.textTheme.bodySmall?.copyWith(color: r.error),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (_kurulu == true)
                FilledButton.icon(
                  onPressed: () async {
                    if (!await TailscaleUygulama.ac()) await _bak();
                  },
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: Text(tx('Tailscale\'i aç')),
                )
              else ...[
                FilledButton.icon(
                  onPressed: i != null ? null : _indirVeKur,
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: Text(tx('İndir ve kur')),
                ),
                OutlinedButton.icon(
                  onPressed: i != null ? null : TailscaleUygulama.magazadaAc,
                  icon: const Icon(Icons.shop_outlined, size: 18),
                  label: Text(tx('Play Store')),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _Bolum extends StatelessWidget {
  const _Bolum({
    required this.simge,
    required this.baslik,
    required this.child,
    this.aciklama,
    this.sag,
  });
  final IconData simge;
  final String baslik;
  final String? aciklama;
  final Widget child;
  final Widget? sag;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(simge, size: 20, color: r.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      baslik,
                      style: t.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  ?sag,
                ],
              ),
              if (aciklama != null) ...[
                const SizedBox(height: 4),
                Text(
                  aciklama!,
                  style: t.textTheme.bodySmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _Satir extends StatelessWidget {
  const _Satir({required this.metin, this.dugme, this.simge});
  final String metin;
  final Widget? dugme;
  final Widget? simge;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (simge != null) ...[simge!, const SizedBox(width: 8)],
      Expanded(child: Text(metin)),
      ?dugme,
    ],
  );
}

/// Sunucu eklerken: telefonun o makineye nasıl ulaşacağı. Sabit IP ya da
/// yerel ağda doğrudan SSH; evin dışından erişim için isteğe bağlı Tailscale.
class _BaglantiRehberi extends StatelessWidget {
  const _BaglantiRehberi({required this.anahtar});
  final String? anahtar;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final kucuk = t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant);
    final ekle = anahtar == null
        ? null
        : "mkdir -p ~/.ssh && echo '$anahtar' >> ~/.ssh/authorized_keys";
    Widget komut(String k) => Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: r.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              k,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
          IconButton(
            tooltip: tx('Kopyala'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.copy_rounded, size: 16),
            onPressed: () => Clipboard.setData(ClipboardData(text: k)),
          ),
        ],
      ),
    );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      title: Text(tx('Nasıl bağlanır?')),
      subtitle: Text(tx('SSH ya da Tailscale'), style: kucuk),
      children: [
        Text(
          tx(
            '1. Makinede SSH sunucusu açık olmalı (LifeOS\'ta: '
            'sudo systemctl enable --now sshd).',
          ),
          style: kucuk,
        ),
        const SizedBox(height: 6),
        Text(
          ekle == null
              ? tx(
                  '2. Önce yukarıdan bu telefonun SSH anahtarını oluştur; sonra '
                  'makinede onu ~/.ssh/authorized_keys dosyasına ekle.',
                )
              : tx('2. Makinede bu telefonun anahtarını ekle:'),
          style: kucuk,
        ),
        if (ekle != null) komut(ekle),
        const SizedBox(height: 6),
        Text(
          tx(
            '3. Adres: makinenin sabit IP\'si ya da alan adı. Evin dışından '
            'ulaşılamıyorsa Tailscale kullan:',
          ),
          style: kucuk,
        ),
        const SizedBox(height: 4),
        Text(
          tx(
            '• En kolayı: sunucuyu kaydedip "Dene" de, sonra Tailscale satırında '
            '"Kur ve bağla". Ya da makinede elle kur ve aç:',
          ),
          style: kucuk,
        ),
        komut('curl -fsSL https://tailscale.com/install.sh | sh'),
        komut('sudo tailscale up'),
        Text(
          tx(
            '• Telefona Tailscale uygulamasını kur (aşağıdaki "Bu telefonda Tailscale" '
            'bölümünden), aynı hesapla gir. Termux\'a ayrıca bir şey kurmak gerekmez: '
            'Tailscale Android\'de VPN olarak çalışır, Termux\'un bağlantıları da '
            'onun üzerinden gider.',
          ),
          style: kucuk,
        ),
        const SizedBox(height: 4),
        Text(
          tx(
            '• Adres olarak makinenin Tailscale adını (tailscale status) ya da '
            '100.x.y.z adresini yaz.',
          ),
          style: kucuk,
        ),
        const SizedBox(height: 6),
        Text(
          tx(
            '4. Kaydettikten sonra "Dene" ile bağlantıyı sına. Asistan\'da bu '
            'makineyi seçince LifeOS (ve kuruluysa LifeOS Folio) araçları bağlanır.',
          ),
          style: kucuk,
        ),
      ],
    );
  }
}

/// Arka planda çalışma: bildirim alanındaki servis ve pil kısıtlamaları.
/// Android, kısıtlanan uygulamaları arka planda öldürür; Atölye de köprüyü
/// çalıştıran Termux da muaf olmalı.
class _ArkaPlanBolumu extends StatefulWidget {
  const _ArkaPlanBolumu({required this.calisma});
  final Calisma calisma;

  @override
  State<_ArkaPlanBolumu> createState() => _ArkaPlanBolumuState();
}

class _ArkaPlanBolumuState extends State<_ArkaPlanBolumu>
    with WidgetsBindingObserver {
  bool? _muaf;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bak();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Sistem sorusundan dönünce durumu yeniden oku.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _bak();
  }

  Future<void> _bak() async {
    final m = await Bildirim.pilMuaf();
    if (mounted) setState(() => _muaf = m);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final c = widget.calisma;
    return _Bolum(
      simge: Icons.notifications_active_outlined,
      baslik: tx('Arka planda çalışma'),
      aciklama: tx(
        'Telefon kilitlense ya da başka uygulamaya geçsen de Atölye ve '
        'ajanlar çalışmayı sürdürsün.',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tx('Bildirim alanında açık kal')),
            subtitle: Text(
              tx(
                'Küçük, sessiz bir "Atölye açık" bildirimi durur; Android '
                'uygulamayı arka planda kapatmaz. Ajan çalışırken ve sesli '
                'konuşmada her zaman açıktır. Bildirimdeki "Atölye\'den çık" '
                'ile kapatabilirsin.',
              ),
            ),
            value: c.ayarlar.arkaPlandaAcik,
            onChanged: (v) => setState(() => c.arkaPlandaAcikDegistir(v)),
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              _muaf == true
                  ? Icons.battery_full_rounded
                  : Icons.battery_alert_rounded,
              color: _muaf == true ? r.primary : r.error,
            ),
            title: Text(tx('Atölye için pil kısıtlaması')),
            subtitle: Text(
              _muaf == null
                  ? '…'
                  : _muaf!
                  ? tx('Kısıtlama yok: arka planda kapatılmaz.')
                  : tx('Kısıtlı: Android arka planda uygulamayı durdurabilir.'),
            ),
            trailing: _muaf == false
                ? FilledButton.tonal(
                    onPressed: Bildirim.pilIzniIste,
                    child: Text(tx('Kaldır')),
                  )
                : null,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.terminal_rounded),
            title: Text(tx('Termux için pil kısıtlaması')),
            subtitle: Text(
              tx(
                'Köprü ve ajanlar Termux\'ta çalışır. Termux\'un ayarında '
                'Pil > "Kısıtlamasız" seç. Kurulum betiği Termux\'ta uyanık '
                'kalma kilidini (termux-wake-lock) de açar.',
              ),
            ),
            trailing: TextButton(
              onPressed: Bildirim.termuxPilAyari,
              child: Text(tx('Aç')),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ayarlar › Uygulama: kurulu sürüm, GitHub'da yeni sürüm denetimi ve
/// kurulumu (indirilir, SHA-256 ile doğrulanır, Android'in yükleme ekranı açılır).
class _GuncellemeBolumu extends StatefulWidget {
  const _GuncellemeBolumu({required this.calisma});
  final Calisma calisma;

  @override
  State<_GuncellemeBolumu> createState() => _GuncellemeBolumuState();
}

class _GuncellemeBolumuState extends State<_GuncellemeBolumu> {
  ({int kod, String ad})? _kurulu;
  bool _denetleniyor = false;
  bool _denetlendi = false;
  String? _hata;

  @override
  void initState() {
    super.initState();
    Termux.surum().then((v) {
      if (mounted) setState(() => _kurulu = v);
    });
  }

  Future<void> _denetle() async {
    setState(() {
      _denetleniyor = true;
      _hata = null;
    });
    try {
      await guncellemeDenetle();
      widget.calisma.ayarlar.sonGuncellemeDenetimi =
          DateTime.now().millisecondsSinceEpoch;
      _denetlendi = true;
    } catch (e) {
      _hata = '$e';
    } finally {
      if (mounted) setState(() => _denetleniyor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final a = widget.calisma.ayarlar;
    final k = _kurulu;
    return _Bolum(
      simge: Icons.system_update_alt_rounded,
      baslik: tx('Uygulama güncellemesi'),
      aciklama: tx('Yeni sürümler GitHub\'daki {d} deposundan gelir.', {
        'd': guncellemeDeposu,
      }),
      child: ListenableBuilder(
        listenable: Listenable.merge([yeniSurum, guncellemeIndirmesi]),
        builder: (context, _) {
          final yeni = yeniSurum.value;
          final ind = guncellemeIndirmesi.value;
          final kuruluyor = ind.calisiyor;
          final hata = _hata != null
              ? tx('Denetlenemedi: {e}', {'e': _hata})
              : ind.hata;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                k == null
                    ? tx('Kurulu sürüm okunuyor…')
                    : tx('Kurulu: {ad} (yapı {kod})', {
                        'ad': k.ad,
                        'kod': k.kod,
                      }),
                style: t.textTheme.bodyMedium,
              ),
              if (yeni != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: r.primaryContainer.withValues(alpha: .4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tx('Yeni sürüm: {ad}', {'ad': yeni.ad}),
                        style: t.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        [
                          tx('yapı {kod}', {'kod': yeni.kod}),
                          if (yeni.tarih != null) _tarih(yeni.tarih!.toLocal()),
                          if (yeni.boyut > 0)
                            '${(yeni.boyut / 1e6).toStringAsFixed(0)} MB',
                          if (yeni.sha256 == null)
                            tx('özet yok, doğrulanmayacak'),
                        ].join(' · '),
                        style: t.textTheme.bodySmall?.copyWith(
                          color: r.onSurfaceVariant,
                        ),
                      ),
                      if (kuruluyor) ...[
                        const SizedBox(height: 10),
                        LinearProgressIndicator(value: ind.oran),
                        if (ind.oran != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              tx('%{n} indirildi', {
                                'n': (ind.oran! * 100).toStringAsFixed(0),
                              }),
                              style: t.textTheme.bodySmall,
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ] else if (_denetlendi) ...[
                const SizedBox(height: 6),
                Text(
                  tx('Güncelsin.'),
                  style: t.textTheme.bodySmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
              ],
              if (hata != null) ...[
                const SizedBox(height: 6),
                Text(
                  hata,
                  style: t.textTheme.bodySmall?.copyWith(color: r.error),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (yeni != null)
                    FilledButton.icon(
                      onPressed: kuruluyor
                          ? null
                          : () {
                              setState(() => _hata = null);
                              guncellemeyiBaslat(yeni);
                            },
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(
                        kuruluyor ? tx('İndiriliyor…') : tx('İndir ve kur'),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: _denetleniyor || kuruluyor ? null : _denetle,
                    icon: _denetleniyor
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(tx('Güncellemeleri denetle')),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tx('Açılışta denetle')),
                subtitle: Text(tx('Günde en çok bir kez')),
                value: a.guncellemeDenetle,
                onChanged: (v) => setState(() => a.guncellemeDenetle = v),
              ),
            ],
          );
        },
      ),
    );
  }

  static String _tarih(DateTime d) {
    String iki(int n) => n.toString().padLeft(2, '0');
    return '${iki(d.day)}.${iki(d.month)}.${d.year} ${iki(d.hour)}:${iki(d.minute)}';
  }
}

/// Ayarlar › Hazır istemler: yazma kutusunda "/ad" ile çağrılan metinler.
class _IstemlerBolumu extends StatefulWidget {
  const _IstemlerBolumu({required this.calisma});
  final Calisma calisma;

  @override
  State<_IstemlerBolumu> createState() => _IstemlerBolumuState();
}

class _IstemlerBolumuState extends State<_IstemlerBolumu> {
  late List<Istem> _liste = widget.calisma.ayarlar.istemler;

  void _kaydet(List<Istem> yeni) {
    widget.calisma.ayarlar.istemler = yeni;
    setState(() => _liste = yeni);
  }

  Future<void> _duzenle([int? i]) async {
    final eski = i == null ? null : _liste[i];
    final ad = TextEditingController(text: eski?.ad ?? '');
    final metin = TextEditingController(text: eski?.metin ?? '');
    final tamam = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(eski == null ? tx('Yeni istem') : tx('İstemi düzenle')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ad,
              decoration: InputDecoration(
                labelText: tx('Kısa ad'),
                prefixText: '/',
                helperText: tx('Boşluksuz, ör. test'),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: metin,
              minLines: 3,
              maxLines: 8,
              decoration: InputDecoration(labelText: tx('Ajana gidecek metin')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tx('Kaydet')),
          ),
        ],
      ),
    );
    final a = ad.text.trim().replaceAll(RegExp(r'[\s/]+'), '-');
    final m = metin.text.trim();
    ad.dispose();
    metin.dispose();
    if (tamam != true || a.isEmpty || m.isEmpty) return;
    final yeni = [..._liste];
    if (i == null) {
      yeni.add(Istem(a, m));
    } else {
      yeni[i] = Istem(a, m);
    }
    _kaydet(yeni);
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return _Bolum(
      simge: Icons.bolt_outlined,
      baslik: tx('Hazır istemler'),
      aciklama: tx(
        'Yazma kutusunda "/" yazınca çıkar; seçince metni kutuya gelir, '
        'göndermeden önce düzenleyebilirsin.',
      ),
      sag: TextButton.icon(
        onPressed: _duzenle,
        icon: const Icon(Icons.add, size: 16),
        label: Text(tx('Ekle')),
      ),
      child: Column(
        children: [
          for (final (i, x) in _liste.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text('/${x.ad}'),
              subtitle: Text(
                x.metin,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => _duzenle(i),
              trailing: IconButton(
                tooltip: tx('Sil'),
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _kaydet([..._liste]..removeAt(i)),
              ),
            ),
          if (_liste.isEmpty)
            Text(tx('İstem yok.'), style: TextStyle(color: r.onSurfaceVariant)),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _kaydet(varsayilanIstemler),
              child: Text(tx('Varsayılanlara dön')),
            ),
          ),
        ],
      ),
    );
  }
}

/// Proje başına izinler: her projenin hatırlanan izin kipi ve "Bu projede
/// hep" ile sormadan izin verilen araçlar. Buradan silinir.
/// Atölye'nin köprüsüne izinle bağlanan başka uygulamalar (ör. Folio): her
/// birinin ayrı anahtarı vardır, yalnız kendi sohbetlerini görür. İzin buradan
/// kaldırılır; uygulamanın sohbetleri de silinir.
/// Ajanların köprünün makinesinin ekranını görüp fareyi ve klavyeyi
/// kullanması (varsayılan kapalı). Açıkken her sohbette ilk kullanımda onay
/// kartı çıkar; ilk seferde masaüstü de bir izin penceresi açar.
class _BilgisayarKontroluBolumu extends StatefulWidget {
  const _BilgisayarKontroluBolumu({required this.calisma});
  final Calisma calisma;

  @override
  State<_BilgisayarKontroluBolumu> createState() =>
      _BilgisayarKontroluBolumuState();
}

class _BilgisayarKontroluBolumuState extends State<_BilgisayarKontroluBolumu> {
  Map<String, dynamic>? _d;
  Map<String, dynamic>? _hizmet;
  String? _hata;
  bool _yaziliyor = false;

  /// Bu telefonun kendi köprüsü: ekranı Atölye'nin erişilebilirlik hizmeti yönetir.
  bool get _telefon =>
      EkranHizmeti.destekleniyor && widget.calisma.profil == null;

  /// Bilgisayardaki köprüye bağlı telefon: oradaki ajanlara açılabilir.
  bool get _uzaktanTelefon =>
      EkranHizmeti.destekleniyor &&
      widget.calisma.ana.profil != null &&
      widget.calisma.ana.yetenek('telefon_ajan');

  Widget _telefonuAc(ThemeData t, bool hizmetAcik) {
    // Telefonu, sohbetlerin açık olduğu makinenin ajanları kullanır.
    final c = widget.calisma.ana;
    final acik = c.ayarlar.telefonuAjanlaraAc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tx('Bu telefonu ajanlara aç')),
          subtitle: Text(
            tx(
              '{m} üzerindeki Claude, Codex ve diğer ajanlar bu telefonu da '
              'kullanabilir: uygulama açar, okur, dokunur, yazar. Sohbette ya '
              'da Codex ile sesli konuşurken "telefonda WhatsApp\'ı aç, Ali\'ye '
              'yaz" diyebilirsin. Her sohbette ilk kullanımda onayın sorulur; '
              'ödeme adımlarına hiç dokunulmaz, gönderme ve silme telefonda '
              'ayrıca sorulur. Üstteki şeritten "Durdur" ile kesersin.',
              {'m': c.kopruEtiketi},
            ),
          ),
          value: acik,
          onChanged: _yaziliyor
              ? null
              : (v) async {
                  setState(() => _yaziliyor = true);
                  c.ayarlar.telefonuAjanlaraAc = v;
                  try {
                    await c.yenidenKur();
                  } catch (_) {}
                  if (mounted) setState(() => _yaziliyor = false);
                },
        ),
        if (acik && !hizmetAcik)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.error_outline, color: t.colorScheme.error),
            title: Text(tx('Erişilebilirlik hizmeti kapalı')),
            subtitle: Text(
              tx(
                'Ayarlar › Erişilebilirlik › Atölye telefon kontrolü\'nü aç. '
                'Açılmıyorsa önce Atölye\'nin uygulama bilgisinde ⋮ › '
                '"Kısıtlı ayarlara izin ver"i seç (GitHub\'dan kurulan '
                'uygulamalarda Android ister).',
              ),
            ),
            trailing: FilledButton.tonal(
              onPressed: () async {
                await EkranHizmeti.ayarAc();
              },
              child: Text(tx('Aç')),
            ),
          ),
        if (acik)
          Text(
            tx(
              'Yeni açılan sohbetlerde geçerlidir; açık sohbette ajan telefon '
              'araçlarını görmüyorsa yeni sohbet aç.',
            ),
            style: t.textTheme.bodySmall,
          ),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  Future<void> _yukle([Map<String, dynamic>? istek]) async {
    try {
      final r = await widget.calisma.istemci.iste(
        istek == null ? 'ekran_durum' : 'ekran_ayar',
        istek ?? {},
      );
      final h = EkranHizmeti.destekleniyor ? await EkranHizmeti.durum() : null;
      if (mounted) {
        setState(() {
          _d = r;
          _hizmet = h;
          _hata = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final d = _d;
    final destek = d?['destek'] != null;
    final hizmetAcik = _hizmet?['etkin'] == true;
    return _Bolum(
      simge: _telefon ? Icons.touch_app_outlined : Icons.mouse_outlined,
      baslik: _telefon ? tx('Telefon kontrolü') : tx('Bilgisayar kontrolü'),
      aciklama: _telefon
          ? tx(
              'Açıkken Claude, Codex ve diğer ajanlar bu telefonun ekranını görür, öğelerini '
              'okur, dokunur, kaydırır ve yazar. Her sohbette ilk kullanımda onayın sorulur. '
              '"Durdur" izni geri alır. Yeni başlayan sohbetlerde geçerlidir.',
            )
          : tx(
              'Açıkken Claude, Codex ve diğer ajanlar köprünün makinesinin ekranını görür, '
              'fareyi ve klavyeyi kullanır (ör. bir uygulamada iş yapar, bir ayarı değiştirir). '
              'Her sohbette ilk kullanımda onayın sorulur; ilk seferde masaüstü de bir izin '
              'penceresi açar. "Durdur" izni geri alır. Yeni başlayan sohbetlerde geçerlidir.',
            ),
      sag: IconButton(
        tooltip: tx('Yenile'),
        onPressed: _yukle,
        icon: const Icon(Icons.refresh, size: 18),
      ),
      child: _hata != null
          ? Text(_hata!, style: TextStyle(color: t.colorScheme.error))
          : d == null
          ? const LinearProgressIndicator()
          : !destek && _uzaktanTelefon
          ? _telefonuAc(t, hizmetAcik)
          : !destek
          ? Text(
              tx(
                'Bu makinede kullanılamaz: Wayland ya da X11 masaüstü ve python-dbus gerekli '
                '(telefonda ve sunucuda yok).',
              ),
              style: t.textTheme.bodySmall,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _telefon
                        ? tx('Ajanlar telefonu kullanabilsin')
                        : tx('Ajanlar bilgisayarı kullanabilsin'),
                  ),
                  subtitle: Text(widget.calisma.kopruEtiketi),
                  value: d['acik'] == true,
                  onChanged: _yaziliyor
                      ? null
                      : (v) async {
                          setState(() => _yaziliyor = true);
                          await _yukle({'acik': v});
                          if (mounted) setState(() => _yaziliyor = false);
                        },
                ),
                if (_uzaktanTelefon) _telefonuAc(t, hizmetAcik),
                if (_telefon) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      hizmetAcik ? Icons.check_circle : Icons.error_outline,
                      color: hizmetAcik
                          ? const Color(0xFF22C55E)
                          : t.colorScheme.error,
                    ),
                    title: Text(
                      hizmetAcik
                          ? tx('Erişilebilirlik hizmeti açık')
                          : tx('Erişilebilirlik hizmeti kapalı'),
                    ),
                    subtitle: hizmetAcik
                        ? null
                        : Text(
                            tx(
                              'Ayarlar › Erişilebilirlik › Atölye telefon kontrolü\'nü aç. '
                              'Açılmıyorsa önce Atölye\'nin uygulama bilgisinde ⋮ › '
                              '"Kısıtlı ayarlara izin ver"i seç (GitHub\'dan kurulan '
                              'uygulamalarda Android ister).',
                            ),
                          ),
                    trailing: hizmetAcik
                        ? null
                        : FilledButton.tonal(
                            onPressed: () async {
                              await EkranHizmeti.ayarAc();
                            },
                            child: Text(tx('Aç')),
                          ),
                  ),
                ],
              ],
            ),
    );
  }
}

class _BagliUygulamalarBolumu extends StatefulWidget {
  const _BagliUygulamalarBolumu({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<_BagliUygulamalarBolumu> createState() =>
      _BagliUygulamalarBolumuState();
}

class _BagliUygulamalarBolumuState extends State<_BagliUygulamalarBolumu> {
  List<Map<String, dynamic>>? _liste;
  String? _hata;

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  Future<void> _yukle() async {
    try {
      final r = await widget.calisma.istemci.iste('dis_istemciler', {});
      if (!mounted) return;
      setState(() {
        _liste = [
          for (final x in (r['istemciler'] as List? ?? const []))
            (x as Map).cast<String, dynamic>(),
        ];
        _hata = null;
      });
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  Future<void> _kaldir(Map<String, dynamic> x) async {
    final ad = x['etiket'] as String? ?? x['paket'] as String;
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('{ad} bağlantısı kaldırılsın mı?', {'ad': ad})),
        content: Text(
          tx(
            '{ad} köprüye bir daha bağlanamaz, açık sohbetleri silinir. '
            'Yeniden bağlanmak isterse izin yine sorulur.',
            {'ad': ad},
          ),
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
    if (evet != true) return;
    try {
      await widget.calisma.istemci.iste('dis_istemci_kaldir', {
        'paket': x['paket'],
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Kaldırılamadı: {e}', {'e': e}))),
        );
      }
    }
    await _yukle();
  }

  Future<void> _araclar(Map<String, dynamic> x, bool acik) async {
    if (acik) {
      final evet = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            tx('{ad} bilgisayarını kullanabilsin mi?', {'ad': x['etiket']}),
          ),
          content: Text(
            tx(
              '{ad} ajana komut çalıştırtabilir, bütün dosyalarını okutup değiştirtebilir '
              've ajanın sorduğu onayları kendisi yanıtlar.',
              {'ad': x['etiket']},
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tx('Vazgeç')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tx('İzin ver')),
            ),
          ],
        ),
      );
      if (evet != true) return;
    }
    try {
      await widget.calisma.istemci.iste('dis_istemci_araclar', {
        'paket': x['paket'],
        'acik': acik,
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
    await _yukle();
  }

  /// Uygulamanın Claude modeli: boşsa uygulama kendisi seçer.
  Widget _model(Map<String, dynamic> x) {
    final c = widget.calisma;
    Future<void> yaz(String? model, String? effort) async {
      setState(() {
        x['model'] = model;
        x['effort'] = effort;
      });
      try {
        await c.istemci.iste('dis_istemci_model', {
          'paket': x['paket'],
          'model': model ?? '',
          'effort': effort ?? '',
        });
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
        }
        await _yukle();
      }
    }

    final model = x['model'] as String?;
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (model == null)
          TextButton(
            onPressed: () => yaz('opus', 'high'),
            child: Text(tx('Modeli uygulama seçiyor · değiştir')),
          )
        else ...[
          modelCipi(
            calisma: c,
            ajan: 'claude',
            model: model,
            effort: x['effort'] as String?,
            altBaslik: x['etiket'] as String?,
            sec: (m, e) => yaz(m, e),
          ),
          TextButton(
            onPressed: () => yaz(null, null),
            child: Text(tx('Uygulama seçsin')),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final liste = _liste;
    return _Bolum(
      simge: Icons.apps_outlined,
      baslik: tx('Bağlı uygulamalar'),
      aciklama: tx(
        'İzin verdiğin uygulamalar (ör. Folio) {m} üzerindeki ajanlara '
        'Atölye\'den soru sorar. Yalnız kendi sohbetlerini görürler; '
        'projelerin ve sunucuların onlara kapalıdır.',
        {'m': widget.calisma.kopruEtiketi},
      ),
      sag: IconButton(
        tooltip: tx('Yenile'),
        onPressed: _yukle,
        icon: const Icon(Icons.refresh, size: 20),
      ),
      child: _hata != null
          ? Text(_hata!, style: TextStyle(color: r.error))
          : liste == null
          ? const Center(child: CircularProgressIndicator())
          : liste.isEmpty
          ? Text(
              tx(
                'Bağlı uygulama yok. Bir uygulama bağlanmak istediğinde Atölye '
                'izin sorar.',
              ),
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final x in liste) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.circle,
                      size: 10,
                      color: x['bagli'] == true ? Colors.green : r.outline,
                    ),
                    title: Text(x['etiket'] as String? ?? x['paket'] as String),
                    subtitle: Text(
                      [
                        '${x['paket']}',
                        x['bagli'] == true ? tx('bağlı') : tx('bağlı değil'),
                        if ((x['oturum'] as int? ?? 0) == 1)
                          tx('1 sohbet')
                        else if ((x['oturum'] as int? ?? 0) > 1)
                          tx('{n} sohbet', {'n': x['oturum']}),
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      tooltip: tx('Bağlantıyı kaldır'),
                      icon: const Icon(Icons.link_off_rounded),
                      onPressed: () => _kaldir(x),
                    ),
                  ),
                  if (widget.calisma.yetenek('dis_model')) _model(x),
                  if (widget.calisma.yetenek('dis_araclar'))
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        tx('Komut çalıştırabilsin, dosyalarıma erişebilsin'),
                      ),
                      subtitle: Text(
                        tx(
                          'Kapalıyken ajan yalnız metinle çalışır, web\'de arar ve uygulamanın '
                          'kendi araçlarını kullanır. Yalnız çok güvendiğin uygulamada aç.',
                        ),
                      ),
                      value: x['araclar'] == true,
                      onChanged: (v) => _araclar(x, v),
                    ),
                ],
              ],
            ),
    );
  }
}

class _ProjeIzinleriBolumu extends StatefulWidget {
  const _ProjeIzinleriBolumu({required this.calisma});
  final Calisma calisma;

  @override
  State<_ProjeIzinleriBolumu> createState() => _ProjeIzinleriBolumuState();
}

class _ProjeIzinleriBolumuState extends State<_ProjeIzinleriBolumu> {
  List<Map<String, dynamic>>? _projeler;
  String? _hata;

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  Future<void> _yukle() async {
    try {
      final r = await widget.calisma.istemci.iste('proje_izinleri', {});
      if (!mounted) return;
      setState(() {
        _projeler = [
          for (final p in (r['projeler'] as List? ?? const []))
            (p as Map).cast<String, dynamic>(),
        ];
        _hata = null;
      });
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  Future<void> _sil(Map<String, dynamic> alanlar) async {
    try {
      await widget.calisma.istemci.iste('proje_izni_sil', alanlar);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Silinemedi: {e}', {'e': e}))),
        );
      }
    }
    await _yukle();
  }

  static String _ad(String anahtar) {
    final parca = anahtar.yolParcalari.toList();
    return parca.isEmpty ? anahtar : parca.last;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final projeler = _projeler;
    return _Bolum(
      simge: Icons.verified_user_outlined,
      baslik: tx('Proje izinleri'),
      aciklama: tx(
        'Bir oturumda seçtiğin izin kipi o projenin yeni oturumlarında da '
        'kullanılır. Onaylarda "Bu projede hep" dediğin araçlar o projede '
        'bir daha sorulmaz. Ajan açılınca kendi komutlarını çalıştıran bir '
        'projeye güvenip güvenmediğin de burada durur.',
      ),
      sag: IconButton(
        tooltip: tx('Yenile'),
        onPressed: _yukle,
        icon: const Icon(Icons.refresh, size: 20),
      ),
      child: _hata != null
          ? Text(_hata!, style: TextStyle(color: r.error))
          : projeler == null
          ? const Center(child: CircularProgressIndicator())
          : projeler.isEmpty
          ? Text(
              tx('Henüz kayıtlı proje izni yok.'),
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final p in projeler) _proje(t, p)],
            ),
    );
  }

  Widget _proje(ThemeData t, Map<String, dynamic> p) {
    final r = t.colorScheme;
    final anahtar = p['anahtar'] as String;
    final mod = p['mod'] as String?;
    final guven = p['guven'] as String?;
    final hep = (p['hep'] as Map? ?? const {}).cast<String, dynamic>();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: anahtar,
                  child: Text(
                    _ad(anahtar),
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.titleSmall,
                  ),
                ),
              ),
              IconButton(
                tooltip: tx('Bu projenin izinlerini unut'),
                visualDensity: VisualDensity.compact,
                onPressed: () => _sil({'anahtar': anahtar}),
                icon: const Icon(Icons.delete_outline, size: 20),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (guven != null)
                InputChip(
                  avatar: Icon(
                    guven == 'red'
                        ? Icons.gpp_maybe_outlined
                        : Icons.verified_user_outlined,
                    size: 16,
                  ),
                  label: Text(
                    guven == 'red' ? tx('Güvenilmiyor') : tx('Güveniliyor'),
                  ),
                  onDeleted: () =>
                      _sil({'anahtar': anahtar, 'guven_sil': true}),
                ),
              if (mod != null)
                InputChip(
                  avatar: Icon(bicim(mod).$4, size: 16),
                  label: Text(tx('Kip: {x}', {'x': bicim(mod).$2})),
                  onDeleted: () => _sil({'anahtar': anahtar, 'mod_sil': true}),
                ),
              for (final e in hep.entries)
                for (final ad in (e.value as List? ?? const []))
                  InputChip(
                    avatar: const Icon(Icons.done_all, size: 16),
                    label: Text('${ajanAdi(e.key)}: $ad'),
                    onDeleted: () =>
                        _sil({'anahtar': anahtar, 'ajan': e.key, 'ad': ad}),
                  ),
            ],
          ),
          if (mod == null && hep.isEmpty && guven == null)
            Text(
              tx('Kayıt yok'),
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

/// Ayarlar ana sayfasındaki kategoriler; her biri kendi sayfasında açılır.
typedef AyarKategorisi = ({
  String kimlik,
  String ad,
  String aciklama,
  IconData simge,
});

/// Getter: adlar her çağrıda seçili dilde gelir.
List<AyarKategorisi> get ayarKategorileri => [
  (
    kimlik: 'ajanlar',
    ad: tx('Ajanlar ve izinler'),
    aciklama: tx('Kurulum, giriş, proje izinleri'),
    simge: Icons.smart_toy_outlined,
  ),
  (
    kimlik: 'ses',
    ad: tx('Yankı ve sesli konuşma'),
    aciklama: tx('Ses, dil, sesle onay'),
    simge: Icons.graphic_eq_rounded,
  ),
  (
    kimlik: 'baglanti',
    ad: tx('GitHub, SSH ve sunucular'),
    aciklama: tx('Hesap, anahtar, uzak makineler'),
    simge: Icons.dns_outlined,
  ),
  (
    kimlik: 'termux',
    ad: Termux.destekleniyor
        ? tx('Termux ve paketler')
        : tx('Geliştirme araçları'),
    aciklama: Termux.destekleniyor
        ? tx('Geliştirme araçları, depolama, Ubuntu')
        : tx('Diller, derleyiciler ve araçlar'),
    simge: Icons.terminal,
  ),
  (
    kimlik: 'otomasyon',
    ad: tx('Hazır istemler ve zamanlanmış işler'),
    aciklama: tx('Kısayol istemleri, saatli görevler'),
    simge: Icons.schedule_outlined,
  ),
  (
    kimlik: 'gorunum',
    ad: tx('Görünüm, bildirim ve widget'),
    aciklama: tx('Tema, tam ekran, arka planda çalışma, widget'),
    simge: Icons.palette_outlined,
  ),
  if (Kilit.destekleniyor)
    (
      kimlik: 'kilit',
      ad: tx('Kilit ve parmak izi'),
      aciklama: tx('Atölye açılırken sorulsun mu'),
      simge: Icons.fingerprint,
    ),
  (
    kimlik: 'uygulama',
    ad: tx('Güncelleme ve köprü'),
    aciklama: tx('Uygulama sürümü, köprü'),
    simge: Icons.system_update_outlined,
  ),
];

/// Köprü profilleri: başka makinelerdeki Atölye köprüleri (SSH tüneliyle) ve
/// bu köprüye tünelle bağlanabilen cihazlar.
class _KopruProfilleriBolumu extends StatefulWidget {
  const _KopruProfilleriBolumu({required this.calisma});
  final Calisma calisma;

  @override
  State<_KopruProfilleriBolumu> createState() => _KopruProfilleriBolumuState();
}

class _KopruProfilleriBolumuState extends State<_KopruProfilleriBolumu> {
  List<Map<String, dynamic>>? _cihazlar;
  String? _buCihaz;
  bool _tsIs = false;

  Future<void> _tsIsle(Future<void> Function() is_) async {
    setState(() => _tsIs = true);
    try {
      await is_();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _tsIs = false);
    }
  }

  Future<void> _tailscaleEkle() async {
    final adres = await showDialog<String>(
      context: context,
      builder: (_) => _TailscaleSecPenceresi(calisma: c),
    );
    if (adres == null || adres.trim().isEmpty) return;
    if (!await (Kilit.ornek?.dogrula(tx('Yeni makine ekle')) ??
        Future.value(true))) {
      return;
    }
    await _tsIsle(() => c.tailscaleProfilEkle(adres));
  }

  Calisma get c => widget.calisma;

  @override
  void initState() {
    super.initState();
    _cihazlariYukle();
  }

  Future<void> _cihazlariYukle() async {
    try {
      final r = await c.istemci.iste('kopru_cihazlari');
      if (!mounted) return;
      setState(() {
        _cihazlar = [
          for (final x in (r['cihazlar'] as List? ?? const []))
            (x as Map).cast<String, dynamic>(),
        ];
        _buCihaz = r['bu_cihaz'] as String?;
      });
    } catch (_) {
      if (mounted) setState(() => _cihazlar = const []);
    }
  }

  Future<void> _cihaziKaldir(Map<String, dynamic> x) async {
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('{ad} kaldırılsın mı?', {'ad': x['ad']})),
        content: Text(
          tx(
            'Bu cihazın tünel anahtarı silinir; o cihaz bu köprüye bir daha bağlanamaz '
            '(yeniden eklemek için o cihazda profili yeniden oluşturmak gerekir).',
          ),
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
    if (evet != true) return;
    try {
      await c.istemci.iste('kopru_cihazi_kaldir', {'anahtar': x['anahtar']});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Kaldırılamadı: {e}', {'e': e}))),
        );
      }
    }
    await _cihazlariYukle();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final profiller = c.ayarlar.kopruProfilleri;
        final etkin = c.profil?['id'];
        return _Bolum(
          simge: Icons.hub_outlined,
          baslik: tx('Köprü profilleri'),
          aciklama: tx(
            'Başka bir makinedeki Atölye\'ye bağlan: oradaki oturumlar, onaylar ve bildirimler '
            'burada görünür. Aşağıdaki sunuculardan birinde "Atölye\'sine bağlan"a dokun; '
            'köprü orada yoksa kurulur. Bağlantı SSH tüneliyle kurulur; bu cihazın oraya '
            'eklenen anahtarı yalnız köprüye tünel açabilir, komut çalıştıramaz. Buradaki seçim '
            'sohbetlerini de o makineye geçirir; yalnız ayarını yapmak için üstteki makine '
            'düğmelerini kullan.',
          ),
          // Profiller bu cihazın köprüsünün işi: başka makinenin profiline geçilmişken ya da
          // profil değişirken (köprü sürümü henüz okunmadı) "eski" denmez.
          child:
              c.profil == null &&
                  c.kopruSurumu != null &&
                  !c.yetenek('kopru_profili')
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tx(
                        'Bu özellik köprünün {g} sürümünü istiyor; '
                        'bağlı köprü {s}. Köprüyü güncelleyince '
                        'profiller ve sunucuların yanındaki "Atölye\'sine bağlan" düğmesi görünür.',
                        {
                          'g': Calisma.gerekenKopruSurumu,
                          's': c.kopruSurumu ?? tx('eski'),
                        },
                      ),
                      style: t.textTheme.bodySmall?.copyWith(color: r.error),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        onPressed:
                            c.kopruGuncelleniyor ||
                                (!Termux.destekleniyor &&
                                    !MasaustuKopru.destekleniyor)
                            ? null
                            : () async {
                                final tamam = await c.kopruyuGuncelle();
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      tamam
                                          ? tx('Köprü güncellendi.')
                                          : tx(
                                              'Köprü güncellenemedi; Güncelleme ve köprü › "Araçları yeniden kur"u dene.',
                                            ),
                                    ),
                                  ),
                                );
                                await _cihazlariYukle();
                              },
                        icon: const Icon(Icons.system_update, size: 18),
                        label: Text(tx('Köprüyü güncelle')),
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RadioGroup<String>(
                      groupValue: etkin ?? '__yerel',
                      onChanged: (v) =>
                          c.profilSec(v == null || v == '__yerel' ? null : v),
                      child: Column(
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Radio<String>(value: '__yerel'),
                            title: Text(tx('Bu cihaz')),
                            subtitle: Text(
                              _buCihaz ?? tx('Bu cihazın köprüsü'),
                            ),
                            onTap: () => c.profilSec(null),
                          ),
                          for (final p in profiller)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Radio<String>(value: p['id'] as String),
                              title: Text(p['ad'] as String),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    [
                                      if (p['makine'] != null) p['makine'],
                                      if (p['ts_adres'] != null)
                                        tx('Tailscale: {a}', {
                                          'a': p['ts_adres'],
                                        }),
                                      if (p['sunucu'] != null)
                                        tx('sunucu: {s}', {'s': p['sunucu']}),
                                      if (p['ts_adres'] == null)
                                        tx('port {p}', {'p': p['port']}),
                                    ].join('  ·  '),
                                  ),
                                  if (c.ayniMakine(p) case final x?)
                                    Text(
                                      tx(
                                        'Bu, {ad} ile aynı makine: "{s}" '
                                        'kaydının adresi o makineye çıkıyor. Sunucunun '
                                        'adresini kontrol et ya da bu profili sil.',
                                        {'ad': x['ad'], 's': p['sunucu']},
                                      ),
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error,
                                      ),
                                    ),
                                  // Tünel açılamadı gibi: neden bağlanılamadığı.
                                  if (p['id'] == etkin &&
                                      c.profilHatasi != null)
                                    Text(
                                      c.profilHatasi!,
                                      style: TextStyle(color: r.error),
                                    ),
                                ],
                              ),
                              onTap: () => c.profilSec(p['id'] as String),
                              trailing: IconButton(
                                tooltip: tx('Profili sil'),
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => c.profilSil(p['id'] as String),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (profiller.isEmpty)
                      Text(
                        tx('Henüz profil yok.'),
                        style: t.textTheme.bodySmall?.copyWith(
                          color: r.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _tsIs ? null : _tailscaleEkle,
                          icon: const Icon(Icons.add_link, size: 18),
                          label: Text(tx("Tailscale'den ekle")),
                        ),
                        if (c.profil case final p?
                            when c.yetenek('ts_dogrudan'))
                          p['ts_adres'] == null
                              ? FilledButton.tonalIcon(
                                  onPressed: _tsIs
                                      ? null
                                      : () => _tsIsle(
                                          () => c.tailscaleDogrudanAc(
                                            parolaSor: (yanlis) =>
                                                sudoParolasiSor(
                                                  context,
                                                  makine: '${p['ad']}',
                                                  aciklama: tx(
                                                    'Güvenlik duvarında Atölye köprüsünün portunu yalnız Tailscale '
                                                    'ağına açmak için sudo parolan gerekiyor. Yalnız bu işte '
                                                    'kullanılır, kaydedilmez.',
                                                  ),
                                                  yanlis: yanlis,
                                                ),
                                          ),
                                        ),
                                  icon: const Icon(Icons.bolt, size: 18),
                                  label: Text(
                                    tx("{ad}: Tailscale'den doğrudan bağlan", {
                                      'ad': p['ad'],
                                    }),
                                  ),
                                )
                              : p['sunucu'] != null
                              ? TextButton.icon(
                                  onPressed: _tsIs
                                      ? null
                                      : () => _tsIsle(c.tailscaleDogrudanKapat),
                                  icon: const Icon(Icons.undo, size: 18),
                                  label: Text(
                                    tx("{ad}: SSH tüneline dön", {
                                      'ad': p['ad'],
                                    }),
                                  ),
                                )
                              : const SizedBox.shrink(),
                      ],
                    ),
                    if (!c.yetenek('cihaz_anahtari') ||
                        (_cihazlar?.isNotEmpty ?? false)) ...[
                      const Divider(height: 24),
                      Text(
                        c.yetenek('cihaz_anahtari')
                            ? tx('Eski biçimde eklenmiş cihazlar')
                            : tx('Bu köprüye bağlanabilen cihazlar'),
                        style: t.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      if (_cihazlar == null)
                        const LinearProgressIndicator()
                      else if (_cihazlar!.isEmpty)
                        Text(
                          tx('Başka cihaz eklenmemiş.'),
                          style: t.textTheme.bodySmall?.copyWith(
                            color: r.onSurfaceVariant,
                          ),
                        )
                      else
                        for (final x in _cihazlar!)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.devices_other_outlined),
                            title: Text(x['ad'] as String? ?? '?'),
                            subtitle: Text(
                              tx('anahtar …{a}', {'a': x['anahtar']}),
                            ),
                            trailing: IconButton(
                              tooltip: tx('Kaldır'),
                              icon: const Icon(Icons.link_off),
                              onPressed: () => _cihaziKaldir(x),
                            ),
                          ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}

/// Ayarlar › Uygulama: köprüden inen dosyaların kapladığı yer ve silinmesi.
class InenlerBolumu extends StatefulWidget {
  const InenlerBolumu({super.key});

  @override
  State<InenlerBolumu> createState() => _InenlerBolumuState();
}

class _InenlerBolumuState extends State<InenlerBolumu> {
  List<InenDosya>? _liste;
  bool _hepsi = false, _siliniyor = false;
  static const _ilk = 5;

  @override
  void initState() {
    super.initState();
    unawaited(_yukle());
  }

  Future<void> _yukle() async {
    var l = const <InenDosya>[];
    try {
      l = await Indirmeler.liste();
    } catch (_) {}
    if (mounted) setState(() => _liste = l);
  }

  Future<void> _sil(List<InenDosya> dosyalar) async {
    final haberci = ScaffoldMessenger.of(context);
    setState(() => _siliniyor = true);
    final n = await Indirmeler.sil(dosyalar);
    await _yukle();
    if (!mounted) return;
    setState(() => _siliniyor = false);
    haberci.showSnackBar(
      SnackBar(content: Text(tx('{n} boşaltıldı', {'n': boyutYazi(n)}))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = _liste;
    final toplam = (l ?? const []).fold(0, (t, d) => t + d.boyut);
    final silinebilir = [
      for (final d in l ?? const <InenDosya>[])
        if (!d.suruyor) d,
    ];
    return _Bolum(
      simge: Icons.folder_delete_outlined,
      baslik: tx('İndirilen dosyalar'),
      aciklama: tx(
        'İnen dosya bu cihazda durur, yeniden inmez. İki hafta açılmayanlar ve '
        'toplam 1,5 GB\'ı aşan en eskiler kendiliğinden silinir. Sildiğini '
        'sohbetten yine indirebilirsin.',
      ),
      child: l == null
          ? const Center(child: CircularProgressIndicator())
          : l.isEmpty
          ? Text(tx('İndirilmiş dosya yok.'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Satir(
                  metin: tx('{n} dosya · {b}', {
                    'n': l.length,
                    'b': boyutYazi(toplam),
                  }),
                  dugme: FilledButton.tonalIcon(
                    onPressed: _siliniyor || silinebilir.isEmpty
                        ? null
                        : () => _sil(silinebilir),
                    icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                    label: Text(tx('Hepsini sil')),
                  ),
                ),
                const SizedBox(height: 6),
                for (final d in _hepsi ? l : l.take(_ilk))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      d.ad.isEmpty ? tx('Yarım kalan dosya') : d.ad,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        boyutYazi(d.boyut),
                        if (d.suruyor)
                          tx('iniyor')
                        else if (d.yarim)
                          tx('yarım kaldı'),
                        goreliZaman(d.zaman.millisecondsSinceEpoch / 1000),
                      ].join(' · '),
                    ),
                    trailing: IconButton(
                      tooltip: tx('Sil'),
                      onPressed: _siliniyor || d.suruyor
                          ? null
                          : () => _sil([d]),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ),
                if (l.length > _ilk)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => setState(() => _hepsi = !_hepsi),
                      child: Text(
                        _hepsi ? tx('Daha az göster') : tx('Hepsini göster'),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

String boyutYazi(int b) => b < 1024
    ? '$b B'
    : b < 1048576
    ? '${(b / 1024).toStringAsFixed(0)} KB'
    : b < 1073741824
    ? '${(b / 1048576).toStringAsFixed(1)} MB'
    : '${(b / 1073741824).toStringAsFixed(2)} GB';

/// Uygulama kilidi: telefonun kendi kilidi sorulur, ayrı şifre yoktur.
class _KilitBolumu extends StatefulWidget {
  const _KilitBolumu();

  @override
  State<_KilitBolumu> createState() => _KilitBolumuState();
}

class _KilitBolumuState extends State<_KilitBolumu> {
  bool? _var;
  bool _parmakSecilir = false;

  @override
  void initState() {
    super.initState();
    Kilit.ornek?.parmakIziSecilir().then((v) {
      if (mounted) setState(() => _parmakSecilir = v);
    });
    Kilit.ornek?.kullanilabilir().then((v) {
      if (mounted) setState(() => _var = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final k = Kilit.ornek;
    if (k == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: k,
      builder: (context, _) => _Bolum(
        simge: Icons.lock_outline,
        baslik: tx('Uygulama kilidi'),
        aciklama: tx(
          'Açıkken Atölye telefonunun parmak izini, yüzünü ya da PIN\'ini sorar; ayrı bir şifre yoktur. '
          'Adb ve cihaz ekleyip kaldırmada yeniden sorulur.',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tx('Atölye\'yi kilitle')),
              subtitle: _var == false
                  ? Text(
                      tx(
                        'Önce telefonuna bir ekran kilidi (PIN ya da desen) koy.',
                      ),
                    )
                  : null,
              value: k.acik,
              onChanged: _var == true || k.acik ? k.ayarla : null,
            ),
            if (k.acik && _parmakSecilir)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tx('Parmak izi ve yüzle aç')),
                subtitle: Text(
                  tx(
                    'Kapatırsan yalnız telefonunun PIN\'i, deseni ya da şifresi sorulur.',
                  ),
                ),
                value: k.ayarlar.kilitParmakIzi,
                onChanged: k.parmakIziAyarla,
              ),
            if (k.acik)
              DropdownButtonFormField<int>(
                initialValue: k.ayarlar.kilitDakika,
                decoration: InputDecoration(
                  labelText: tx('Arka planda kalınca kilitle'),
                ),
                items: [
                  for (final (dk, ad) in [
                    (0, tx('Hemen')),
                    (1, tx('1 dakika sonra')),
                    (5, tx('5 dakika sonra')),
                    (30, tx('30 dakika sonra')),
                  ])
                    DropdownMenuItem(value: dk, child: Text(ad)),
                ],
                onChanged: (v) {
                  if (v != null) k.ayarlar.kilitDakika = v;
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// Bu makineye bağlanabilen telefon ve bilgisayarlar; kaybolan kaldırılır.
class _CihazlarBolumu extends StatefulWidget {
  const _CihazlarBolumu({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<_CihazlarBolumu> createState() => _CihazlarBolumuState();
}

class _CihazlarBolumuState extends State<_CihazlarBolumu> {
  Map<String, dynamic>? _d;
  String? _hata;

  @override
  void initState() {
    super.initState();
    _yap('cihaz_listesi');
    if (widget.calisma.yetenek('komsu')) _komsuOku();
  }

  /// Makineler arası ajan mesajları: köprünün bilgisi (`komsu_bilgi`).
  Map<String, dynamic>? _komsu;

  Future<void> _komsuOku() async {
    try {
      final k = await widget.calisma.istemci.iste('komsu_bilgi');
      if (mounted) setState(() => _komsu = k);
    } catch (_) {} // satır görünmez
  }

  Future<void> _komsuAyarla(bool acik) async {
    if (await _yap('komsu_ayar', {'acik': acik})) {
      await _komsuOku();
      widget.calisma.komsulariTazele();
    }
  }

  Future<bool> _yap(String op, [Map<String, dynamic> arg = const {}]) async {
    try {
      await widget.calisma.istemci.iste(op, arg);
      final d = await widget.calisma.istemci.iste('cihaz_listesi');
      if (mounted) {
        setState(() {
          _d = d;
          _hata = null;
        });
      }
      return true;
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
      return false;
    }
  }

  Future<void> _kaldir(Map<String, dynamic> x) async {
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('{ad} kaldırılsın mı?', {'ad': x['ad']})),
        content: Text(
          tx(
            'Cihazın bağlantısı hemen kesilir, {m} üzerindeki anahtarları silinir ve bir daha '
            'bağlanamaz. Telefonun kaybolduysa Tailscale hesabından da çıkar ve Claude, Codex, '
            'GitHub hesaplarında o cihazın oturumunu kapat.',
            {'m': widget.calisma.kopruEtiketi},
          ),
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
    if (evet != true) return;
    if (!await (Kilit.ornek?.dogrula(
          tx('{ad} kaldırılsın mı?', {'ad': x['ad']}),
        ) ??
        Future.value(true))) {
      return;
    }
    if (await _yap('cihaz_kaldir', {'kimlik': x['kimlik']}) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('{ad} kaldırıldı.', {'ad': x['ad']}))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final d = _d;
    List<Map<String, dynamic>> l(String ad) => [
      for (final x in (d?[ad] as List?) ?? const [])
        (x as Map).cast<String, dynamic>(),
    ];
    return _Bolum(
      simge: Icons.devices_outlined,
      baslik: tx('Bağlı cihazlar'),
      aciklama: tx(
        '{m} makinesine bağlanabilen telefon ve bilgisayarlar. Birini kaybedersen buradan kaldır.',
        {'m': widget.calisma.kopruEtiketi},
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_hata != null) Text(_hata!, style: TextStyle(color: r.error)),
          if (d == null && _hata == null) const LinearProgressIndicator(),
          if (d != null && l('cihazlar').isEmpty)
            Text(tx('Başka cihaz eklenmemiş.')),
          for (final x in l('cihazlar'))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                x['tur'] == 'android' || x['tur'] == 'iOS'
                    ? Icons.smartphone
                    : Icons.computer,
              ),
              title: Text('${x['ad']}'),
              subtitle: Text(
                x['bu'] == true
                    ? tx('Bu cihaz')
                    : x['tur'] == 'kopru'
                    ? tx('Ajanları buradaki sohbetlere yazabilir')
                    : x['bagli'] == true
                    ? tx('Şu an bağlı')
                    : tx('Son görülme: {z}', {
                        'z': goreliZaman(x['son'] as num?),
                      }),
              ),
              trailing: x['bu'] == true
                  ? null
                  : TextButton(
                      onPressed: () => _kaldir(x),
                      child: Text(tx('Kaldır')),
                    ),
            ),
          if (_komsu case final k?)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.forum_outlined),
              title: Text(tx('Ajanlar makineler arasında çalışsın')),
              subtitle: Text(_komsuAciklama(k)),
              value: k['acik'] == true,
              onChanged: _komsuAyarla,
            ),
          for (final x in l('engelli'))
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(Icons.block, color: r.onSurfaceVariant),
              title: Text('${x['ad']}'),
              subtitle: Text(tx('Kaldırıldı; bağlanamaz')),
              trailing: TextButton(
                onPressed: () async {
                  if (await (Kilit.ornek?.dogrula(tx('Yeniden izin ver')) ??
                      Future.value(true))) {
                    await _yap('cihaz_engel_kaldir', {'kimlik': x['kimlik']});
                  }
                },
                child: Text(tx('Yeniden izin ver')),
              ),
            ),
        ],
      ),
    );
  }
}

String _komsuAciklama(Map<String, dynamic> k) {
  final adlar = [
    for (final x in (k['komsular'] as List?) ?? const []) '${(x as Map)['ad']}',
  ].join(', ');
  final n = (k['bekleyen'] as num?)?.toInt() ?? 0;
  if (k['acik'] != true) {
    return tx(
      'Kapalı: öteki makineler bu makinenin sohbetlerini görmez, iş veremez.',
    );
  }
  return [
    adlar.isEmpty
        ? tx(
            'Bir ajan öteki makinelerindeki sohbetlere sorabilir ya da istersen işi '
            'orada başka bir ajana yaptırabilir. '
            'Uygulama iki makineye de bağlanınca kendiliğinden tanışırlar.',
          )
        : tx(
            'Buradaki ajanlar şu makinelerde de soru sorup iş yaptırabilir: {l}.',
            {'l': adlar},
          ),
    if (n > 0) tx('{n} mesaj sırada bekliyor.', {'n': n}),
  ].join(' ');
}

/// Plan akışı: isteğe bağlı, varsayılanı kapalı. Kapalıyken plan kipi eskisi
/// gibi çalışır; açıkken plan kipinde biten turun altına plan kartı gelir.
class _PlanBolumu extends StatefulWidget {
  const _PlanBolumu({required this.calisma});
  final Calisma calisma;

  @override
  State<_PlanBolumu> createState() => _PlanBolumuState();
}

class _PlanBolumuState extends State<_PlanBolumu> {
  bool _yaziliyor = false;
  String? _hata;

  @override
  Widget build(BuildContext context) {
    final c = widget.calisma;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => _Bolum(
        simge: Icons.checklist_rounded,
        baslik: tx('Plan akışı'),
        aciklama: tx(
          'Açıkken Plan kipinde biten turun altına plan kartı gelir: Uygula, '
          'Kaydet (.atolye/plan.md) ve Kuyruğa böl. Claude\'un plan onayı da bu '
          'karta taşınır. Çapraz incelemede "Planlar"ı seçersen plan, uygulanmadan '
          'önce bir kez eleştirilir. Kapalıyken Plan kipi bugünkü gibi çalışır.',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tx('Plan kartını kullan')),
              subtitle: Text(c.kopruEtiketi),
              value: c.planAkisi,
              onChanged: _yaziliyor
                  ? null
                  : (v) async {
                      setState(() {
                        _yaziliyor = true;
                        _hata = null;
                      });
                      try {
                        await c.planAkisiAyarla(v);
                      } catch (e) {
                        _hata = '$e';
                      }
                      if (mounted) setState(() => _yaziliyor = false);
                    },
            ),
            if (_hata != null)
              Text(
                _hata!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }
}

/// Telefonu adb ile bağlamak ([TelefonAdb]): tek düğme. Eşleştirme kodunu
/// Atölye kendisi alır, IP ve port sorulmaz. Hangi makinenin ayarları açık
/// olursa olsun görünür: telefon tektir, onu kullanacak makine burada seçilir.
class _TelefonAdbBolumu extends StatefulWidget {
  const _TelefonAdbBolumu({required this.calisma});
  final Calisma calisma;

  @override
  State<_TelefonAdbBolumu> createState() => _TelefonAdbBolumuState();
}

class _TelefonAdbBolumuState extends State<_TelefonAdbBolumu> {
  final _kod = TextEditingController();
  String? _secilen;
  bool _hizmet = false;

  Calisma get c => widget.calisma;
  TelefonAdb get a => c.telefonAdb;

  @override
  void initState() {
    super.initState();
    a.yukle();
    unawaited(
      EkranHizmeti.durum().then((d) {
        if (mounted) setState(() => _hizmet = d['etkin'] == true);
      }, onError: (_) {}),
    );
  }

  @override
  void dispose() {
    _kod.dispose();
    super.dispose();
  }

  List<(String, String)> get _makineler => [
    for (final m in c.makineListesi)
      if (m.$1 != 'yerel') m,
  ];

  /// Seçili, açık tutulan ya da etkin makine; hiç makine yoksa null.
  String? get _hedef {
    final adaylar = _makineler.map((m) => m.$1);
    return [
      _secilen,
      a.hedef,
      c.etkinMakine,
      adaylar.firstOrNull,
    ].where(adaylar.contains).firstOrNull;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([a, c]),
    builder: (context, _) {
      final t = Theme.of(context);
      final r = t.colorScheme;
      final hedef = _hedef;
      final ad = hedef == null ? '' : c.makineAdi(hedef);
      final acikTutulan = a.hedef;
      final kilit = a.mesgul && a.adim != 'denetle';
      final surenIs = switch (a.adim) {
        'kur' => tx("Termux'a adb kuruluyor (bir iki dakika)…"),
        'baglan' => tx('Telefona bağlanılıyor…'),
        'esle' => tx('Eşleştiriliyor…'),
        'paylas' => tx('{m} makinesine açılıyor…', {'m': ad}),
        _ => null,
      };
      final (simge, renk, durum) = a.bagli && a.acik && acikTutulan != null
          ? (
              Icons.check_circle,
              const Color(0xFF22C55E),
              tx('{m} telefonu kullanabiliyor', {
                'm': c.makineAdi(acikTutulan),
              }),
            )
          : a.bagli && acikTutulan == null
          ? (
              Icons.check_circle,
              const Color(0xFF22C55E),
              tx('Telefon bağlı: {m}', {
                'm': (a.cihaz?['model'] as String?)?.isNotEmpty == true
                    ? a.cihaz!['model']
                    : a.cihaz?['seri'],
              }),
            )
          : acikTutulan != null
          ? (
              Icons.sync_problem,
              const Color(0xFFF59E0B),
              tx('Bağlantı bekleniyor; Atölye kendisi yeniden dener'),
            )
          : (
              Icons.radio_button_unchecked,
              r.onSurfaceVariant,
              tx('Telefon bağlı değil'),
            );
      return _Bolum(
        simge: Icons.adb,
        baslik: tx('Telefonu makineye bağla (adb)'),
        aciklama: tx(
          'Seçtiğin makinedeki ajanlar bu telefonu kabloyla bağlı gibi kullanır: uygulama '
          'kurar, çalıştırır, çökme kayıtlarını okur. Telefonun tam denetimi demektir. Bir kez '
          'eşleştirirsin; sonra Atölye açık oldukça kopan bağlantıyı kendisi kurar ve bunun için '
          'kablosuz hata ayıklamayı açar.',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_makineler.length > 1) ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (id, ad) in _makineler)
                    ChoiceChip(
                      label: Text(ad),
                      selected: id == hedef,
                      onSelected: kilit
                          ? null
                          : (_) => setState(() => _secilen = id),
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Icon(simge, color: renk, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(durum)),
              ],
            ),
            if (surenIs != null) ...[
              const SizedBox(height: 8),
              Text(surenIs, style: t.textTheme.bodySmall),
              const SizedBox(height: 4),
              const LinearProgressIndicator(),
            ],
            if (a.hata case final h?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(h, style: TextStyle(color: r.error)),
              ),
            if (a.gelistiriciKapali)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tx(
                    'Telefonda geliştirici seçenekleri kapalı. Açılan sayfada Yazılım bilgileri › '
                    '"Yapım numarası"na 7 kez dokun, sonra buraya dönüp yeniden bas.',
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (a.kodBekleniyor) ...[
              Text(
                _hizmet
                    ? tx(
                        'Ayarlar\'da Kablosuz hata ayıklama\'yı aç ve "Eşleştirme koduyla cihaz '
                        'eşleştir"e dokun. Kodu Atölye okur, başka bir şey yapma.',
                      )
                    : tx(
                        'Ayarlar\'da Kablosuz hata ayıklama\'yı aç, "Eşleştirme koduyla cihaz '
                        'eşleştir"e dokun ve çıkan 6 haneyi Atölye\'nin bildirimine yaz.',
                      ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _kod,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: InputDecoration(
                        labelText: tx('6 haneli kod'),
                        helperText: tx('Bölünmüş ekranda buraya da yazılır'),
                        isDense: true,
                        counterText: '',
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: kilit ? null : a.kodGeldi,
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: kilit ? null : a.eslemedenVazgec,
                    child: Text(tx('Vazgeç')),
                  ),
                ],
              ),
            ] else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (!(a.bagli && a.acik && acikTutulan == hedef))
                    FilledButton.icon(
                      onPressed: kilit || (a.bagli && hedef == null)
                          ? null
                          : () async {
                              if (await (Kilit.ornek?.dogrula(
                                    tx('Telefonu makineye bağla (adb)'),
                                  ) ??
                                  Future.value(true))) {
                                await a.bagla(hedef);
                              }
                            },
                      icon: const Icon(Icons.link),
                      label: Text(
                        hedef == null
                            ? tx('Telefonu bağla')
                            : tx('Telefonu {m} ile bağla', {'m': ad}),
                      ),
                    ),
                  if (acikTutulan != null)
                    OutlinedButton.icon(
                      onPressed: kilit ? null : a.kapat,
                      icon: const Icon(Icons.link_off),
                      label: Text(tx('Ajanlara kapat')),
                    ),
                ],
              ),
          ],
        ),
      );
    },
  );
}

/// Tailscale ağındaki bilgisayarlardan biri: listesi Tailscale'i olan bir
/// köprüden gelir (yoksa adres elle yazılır). Seçilen makinenin Tailscale
/// adresi döner.
class _TailscaleSecPenceresi extends StatefulWidget {
  const _TailscaleSecPenceresi({required this.calisma});
  final Calisma calisma;

  @override
  State<_TailscaleSecPenceresi> createState() => _TailscaleSecPenceresiState();
}

class _TailscaleSecPenceresiState extends State<_TailscaleSecPenceresi> {
  List<Map<String, dynamic>>? _liste;
  String? _hata;
  final _elle = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.calisma.tailscaleMakineleri().then(
      (l) {
        if (mounted) setState(() => _liste = l);
      },
      onError: (Object e) {
        if (mounted) setState(() => _hata = '$e');
      },
    );
  }

  @override
  void dispose() {
    _elle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return AlertDialog(
      title: Text(tx("Tailscale'den makine ekle")),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tx(
                "SSH gerekmez. Seçtiğin makinede Atölye köprüsü çalışmalı ve "
                "Ayarlar'daki \"Tailscale'den bağlanmaya izin ver\" açık olmalı.",
              ),
              style: t.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (_liste == null && _hata == null)
              const LinearProgressIndicator()
            else if (_hata != null)
              Text(
                _hata!,
                style: t.textTheme.bodySmall?.copyWith(color: r.error),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final m in _liste!)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        enabled: m['cevrimici'] == true && m['adres'] != null,
                        leading: Icon(
                          (m['os'] as String? ?? '') == 'windows'
                              ? Icons.desktop_windows_outlined
                              : Icons.computer,
                          color: m['cevrimici'] == true
                              ? const Color(0xFF22C55E)
                              : r.onSurfaceVariant,
                        ),
                        title: Text(
                          [
                            m['ad'] as String? ?? '',
                            if (m['kendi'] == true) tx('(listeyi veren)'),
                          ].join(' '),
                        ),
                        subtitle: Text(
                          [
                            m['adres'] ?? m['ip'] ?? '',
                            if (m['cevrimici'] != true) tx('çevrimdışı'),
                          ].join(' · '),
                        ),
                        onTap: () => Navigator.pop(context, m['adres']),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: _elle,
              decoration: InputDecoration(
                labelText: tx('ya da Tailscale adı (ör. ofis.tail123.ts.net)'),
                isDense: true,
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (v) => Navigator.pop(context, v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Vazgeç')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _elle.text),
          child: Text(tx('Bağlan')),
        ),
      ],
    );
  }
}

/// sudo parolası penceresi; parola yalnız o işte kullanılır, kaydedilmez.
Future<String?> sudoParolasiSor(
  BuildContext context, {
  required String makine,
  required String aciklama,
  bool yanlis = false,
}) async {
  final kutu = TextEditingController();
  var gizli = true;
  final tamam = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, yenile) => AlertDialog(
        title: Text(tx('{ad}: sudo parolası', {'ad': makine})),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(yanlis ? tx('Parola yanlıştı. Yeniden dene.') : aciklama),
              const SizedBox(height: 14),
              TextField(
                controller: kutu,
                autofocus: true,
                obscureText: gizli,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: tx('Parola'),
                  suffixIcon: IconButton(
                    tooltip: gizli ? tx('Göster') : tx('Gizle'),
                    onPressed: () => yenile(() => gizli = !gizli),
                    icon: Icon(gizli ? Icons.visibility : Icons.visibility_off),
                  ),
                ),
                onSubmitted: (_) => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tx('Devam')),
          ),
        ],
      ),
    ),
  );
  final p = kutu.text;
  kutu.dispose();
  return tamam == true ? p : null;
}
