import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../arayuz/ajan_ayarlari.dart';
import '../arayuz/inceleme_kartlari.dart' show ajanaYonelme;
import '../arayuz/tam_ekran.dart';
import '../arayuz/mesaj_kutusu.dart' show bicim;
import '../arayuz/ortak.dart';
import '../arayuz/pencere.dart';
import '../arayuz/ssh_hatasi.dart';
import '../arayuz/yanki/yanki_paneli.dart';
import '../model/calisma.dart';
import '../model/kurulum.dart';
import '../model/istemler.dart';
import '../servis/bildirim.dart';
import '../servis/guncelleme.dart';
import '../servis/masaustu_kopru.dart';
import '../servis/termux.dart';
import 'giris_penceresi.dart';
import 'gorev_kuyrugu.dart';
import 'kurulum_paneli.dart';
import 'mcp_ekrani.dart';
import 'terminal_sayfasi.dart';
import 'widget_ayarlari.dart';
import 'zamanlanmis_isler.dart';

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

class _AyarlarEkraniState extends State<AyarlarEkrani> {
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
  String? _calisan;

  Calisma get c => widget.calisma;

  /// Bu sayfa [kategori]'yi gösteriyor mu?
  bool _k(String kategori) => widget.kategori == kategori;

  /// Kategori sayfasını açar; dönünce özetler tazelenir (orada ne değiştiyse).
  Future<void> _kategoriAc(String kimlik) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AyarlarEkrani(calisma: c, kategori: kimlik),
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
            if (a['kurulu'] == true) ajanAdi(a['ad'] as String),
        ];
        return kurulu.isEmpty ? 'Ajan kurulu değil' : kurulu.join(', ');
      case 'baglanti':
        final gh = _gh?['giris'] == true
            ? 'GitHub bağlı'
            : 'GitHub bağlı değil';
        return '$gh · $sunucular sunucu';
      case 'termux':
        final l = ((_araclar?['araclar'] as List?) ?? const []).cast<Map>();
        if (l.isEmpty) return 'Paketler, depolama, Ubuntu';
        final n = l.where((a) => a['surum'] != null).length;
        return '$n / ${l.length} araç kurulu';
      case 'uygulama':
        if (c.kopruEski) return 'Köprü güncel değil';
        if (yeniSurum.value != null) return 'Yeni sürüm var';
        return 'Köprü ${c.kopruSurumu ?? '?'}';
    }
    return ayarKategorileri.firstWhere((k) => k.kimlik == kimlik).aciklama;
  }

  Widget _kategoriListesi(ThemeData t) {
    final r = t.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Ayarlar')),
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
    _yukle();
    final dene = widget.sunucuDene;
    if (dene != null && dene.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sunucuDene(dene));
    }
  }

  void _ciz() {
    // Sunucu kurulumu bittiyse ajanların yeni durumunu oku.
    for (final ad in _kurIzlenen.toList()) {
      if (c.sunucuKurulum[ad]?.bitti == true) {
        _kurIzlenen.remove(ad);
        Future.microtask(() => _sunucuDene(ad));
      }
    }
    if (mounted) setState(() {});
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
        _hatalar[op] = m.contains('bilinmeyen işlem')
            ? 'Telefondaki köprü bu özelliği bilmiyor; aşağıdaki Köprü bölümünden güncelle.'
            : m;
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

    await Future.wait([
      if (k == null || k == 'baglanti') yukle('gh_durum', (r) => _gh = r),
      if (k == null || k == 'baglanti') yukle('ssh_durum', (r) => _ssh = r),
      if ((k == null || k == 'baglanti') && c.yetenek('kimlik_kanali'))
        yukle('kimlik_durum', (r) => _kimlik = r),
      if (k == null || k == 'termux') yukle('araclar', (r) => _araclar = r),
      c.yenile(),
    ]);
  }

  /// Yüklenirken ilerleme, yüklenemediyse nedeni.
  Widget _bekle(String op) {
    final hata = _hatalar[op];
    if (hata == null) return const LinearProgressIndicator();
    return Text(
      hata,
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
          ? '$aciklama Termux\'ta açılıyor. Açılmadıysa komut panoda: uzun bas → Paste → Enter.'
          : '$aciklama komutu kopyalandı: $komut'
                '${Termux.destekleniyor ? ' · Termux\'ta uzun bas → Paste → Enter.' : ''}',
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
      appBar: AppBar(title: Text(kategori.ad)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_k('ajanlar')) _ajanlarBolumu(t),
                  if (_k('ses')) _sesBolumu(t),
                  if (_k('gorunum') && Bildirim.destekleniyor)
                    _ArkaPlanBolumu(calisma: c),
                  if (_k('termux')) _termuxBolumu(t),
                  if (_k('baglanti'))
                    _Bolum(
                      simge: Icons.hub_outlined,
                      baslik: 'GitHub',
                      aciklama: 'Depoları klonlamak, push etmek ve PR açmak için GitHub CLI (gh).',
                      child: gh == null
                          ? _bekle('gh_durum')
                          : gh['kurulu'] != true
                          ? _Satir(
                              metin: 'gh kurulu değil.',
                              dugme: FilledButton.tonal(
                                onPressed: () =>
                                    _terminalde('pkg install -y gh', 'Kurulum'),
                                child: const Text('Kur'),
                              ),
                            )
                          : gh['giris'] != true
                          ? _Satir(
                              metin: 'GitHub hesabına giriş yapılmamış.',
                              dugme: FilledButton(
                                onPressed: () async {
                                  await girisPenceresi(context, c, 'gh');
                                  if (mounted) await _yukle();
                                },
                                child: const Text('Giriş yap'),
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
                                  metin: '@${gh['kullanici']} olarak bağlı',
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
                                              'SSH anahtarı GitHub hesabına eklendi.',
                                            );
                                          }),
                                    icon: const Icon(Icons.key, size: 16),
                                    label: const Text(
                                      'SSH anahtarını GitHub\'a ekle',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  if (_k('baglanti'))
                    _Bolum(
                      simge: Icons.key_outlined,
                      baslik: 'SSH anahtarı',
                      aciklama: 'Sunuculara ve GitHub\'a şifresiz bağlanmak için. Gizli anahtar telefondan çıkmaz.',
                      child: ssh == null
                          ? _bekle('ssh_durum')
                          : anahtar == null
                          ? _Satir(
                              metin: 'Henüz anahtar yok.',
                              dugme: FilledButton(
                                onPressed: _calisan != null
                                    ? null
                                    : () => _yap(
                                        'anahtar',
                                        () => c.istemci.iste(
                                          'ssh_anahtar_olustur',
                                        ),
                                      ),
                                child: const Text('Anahtar oluştur'),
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
                                        'Açık anahtar kopyalandı. Sunucunun ~/.ssh/authorized_keys dosyasına ekle.',
                                      );
                                    },
                                    icon: const Icon(Icons.copy, size: 16),
                                    label: const Text('Açık anahtarı kopyala'),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  if (_k('baglanti')) _KopruProfilleriBolumu(calisma: c),
                  if (_k('baglanti') &&
                      c.profil == null &&
                      c.yetenek('kimlik_kanali'))
                    _Bolum(
                      simge: Icons.key_outlined,
                      baslik: 'Sunuculara taşınan kimlikler',
                      aciklama:
                          'Bu cihazın köprüsünde durur, sunuculara yazılmaz. Atölye bir sunucuda '
                          'komut ya da ajan çalıştırırken SSH bağlantısı üzerinden yalnız o işe '
                          'verilir; sunucunun kendi girişi varsa önce o kullanılır.',
                      child: _kimlik == null
                          ? _bekle('kimlik_durum')
                          : _kimlikBolumu(t),
                    ),
                  if (_k('baglanti'))
                    _Bolum(
                      simge: Icons.dns_outlined,
                      baslik: 'Sunucular',
                      aciklama: c.profil == null
                          ? 'Ajanı SSH ile uzak bir makinede çalıştır. Kurulu değilse ajan buradan kurulur, girişi buradan yapılır.'
                          : 'Bunlar ${c.profilAdi} köprüsünün sunucuları (oturumları ${c.profilAdi} çalıştırır). '
                                'Bu cihaza kayıtlı sunucular için yukarıda "Bu cihaz"ı seç.',
                      sag: TextButton.icon(
                        onPressed: () => _sunucuDuzenle(),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Ekle'),
                      ),
                      child: sunucular.isEmpty
                          ? Text(
                              'Kayıtlı sunucu yok.',
                              style: TextStyle(color: r.onSurfaceVariant),
                            )
                          : Column(
                              children: [
                                for (final s in sunucular)
                                  _sunucuSatiri(t, s.cast<String, dynamic>()),
                              ],
                            ),
                    ),
                  if (_k('otomasyon')) _IstemlerBolumu(calisma: c),
                  if (_k('ajanlar') && c.yetenek('proje_izni'))
                    _ProjeIzinleriBolumu(calisma: c),
                  if (_k('ajanlar') && c.yetenek('dis_istemci'))
                    _BagliUygulamalarBolumu(calisma: c),
                  if (_k('otomasyon'))
                    _Bolum(
                      simge: Icons.schedule_outlined,
                      baslik: 'Zamanlanmış işler',
                      aciklama:
                          'Belirlenen saatte yeni bir oturum açılır ve istem gönderilir. '
                          'Köprü açık olmalı; telefon uyurken en çok 30 dakika gecikebilir.',
                      child: ZamanlanmisIsler(calisma: c),
                    ),
                  if (_k('otomasyon'))
                    _Bolum(
                      simge: Icons.playlist_play_rounded,
                      baslik: 'Görev kuyruğu',
                      aciklama:
                          'Görevler sırayla yeni oturumlarda çalışır; telefonu kapatabilirsin '
                          '(köprü sunucuda çalışıyorsa sürer). Kota dolarsa seçtiğin ajana geçer.',
                      child: GorevKuyrugu(calisma: c),
                    ),
                  if (_k('otomasyon'))
                    _Bolum(
                      simge: Icons.notifications_outlined,
                      baslik: 'Bildirimler',
                      child: BildirimAyarlari(calisma: c),
                    ),
                  if (_k('gorunum'))
                    _Bolum(
                      simge: Icons.palette_outlined,
                      baslik: 'Görünüm',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ListenableBuilder(
                            listenable: c,
                            builder: (context, _) =>
                                SegmentedButton<ThemeModeSecimi>(
                                  segments: const [
                                    ButtonSegment(
                                      value: ThemeModeSecimi.acik,
                                      label: Text('Açık'),
                                      icon: Icon(Icons.light_mode_outlined),
                                    ),
                                    ButtonSegment(
                                      value: ThemeModeSecimi.sistem,
                                      label: Text('Sistem'),
                                      icon: Icon(
                                        Icons.brightness_auto_outlined,
                                      ),
                                    ),
                                    ButtonSegment(
                                      value: ThemeModeSecimi.koyu,
                                      label: Text('Koyu'),
                                      icon: Icon(Icons.dark_mode_outlined),
                                    ),
                                  ],
                                  selected: {c.tema},
                                  onSelectionChanged: (s) =>
                                      c.temaDegistir(s.first),
                                ),
                          ),
                          if (ozelPencereCubugu)
                            StatefulBuilder(
                              builder: (context, yenile) => SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Sistem tepsisinde kal'),
                                subtitle: const Text(
                                  'Pencereyi kapatınca Atölye tepside çalışmaya devam eder: ajanlar, '
                                  'onay ve bitiş bildirimleri sürer. Tepsiden "Çık" ile kapanır.',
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
                                title: const Text('Tam ekran'),
                                subtitle: const Text(
                                  'Saat, bildirim ve gezinme çubukları gizlenir; '
                                  'kenardan kaydırınca bir an görünür.',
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
                      baslik: 'Ana ekran widget\'ı',
                      aciklama:
                          'Çalışan ajanlar, bekleyen onaylar ve son oturumlar ana ekranda. '
                          'Boyutu serbest; saydamlık, tema ve köşe ayarlanır.',
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonalIcon(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => WidgetAyarlari(calisma: c),
                            ),
                          ),
                          icon: const Icon(Icons.tune),
                          label: const Text('Widget\'ı ayarla'),
                        ),
                      ),
                    ),
                  if (_k('uygulama') && Termux.destekleniyor)
                    _GuncellemeBolumu(calisma: c),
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
    final ajanlar = c.ajanlar.isNotEmpty
        ? c.ajanlar
        : const [
            {'ad': 'claude', 'kurulu': false},
            {'ad': 'codex', 'kurulu': false},
          ];
    final uzak = c.profil != null;
    return _Bolum(
      simge: Icons.smart_toy_outlined,
      baslik: 'Ajanlar',
      aciklama: uzak
          ? 'Bu ajanlar ${c.profilAdi} makinesinde çalışır; kurulum ve giriş orada yapılır. '
                'Bu cihazın ajanları için yukarıda "Bu cihaz"ı seç.'
          : 'Bu cihazdaki ajanlar: kurulu olmayanı buradan kurabilir, kurulu olanı güncelleyebilir ya da hesabına giriş yapabilirsin.',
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
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  AjanRozeti(ajan: a['ad'] as String, boyut: 30),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ajanAdi(a['ad'] as String),
                          style: t.textTheme.titleSmall,
                        ),
                        Text(
                          a['kurulu'] == true
                              ? (a['surum'] as String? ?? 'kurulu')
                              : 'kurulu değil',
                          style: t.textTheme.bodySmall?.copyWith(
                            color: a['kurulu'] == true
                                ? r.onSurfaceVariant
                                : r.error,
                          ),
                        ),
                        if (a['kurulu'] == true) _girisDurumu(t, a),
                      ],
                    ),
                  ),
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
                        a['giris'] == true && a['giris_sorunu'] == null
                            ? 'Yeniden giriş'
                            : 'Giriş yap',
                      ),
                    ),
                  if (termux) ...[
                    const SizedBox(width: 4),
                    (a['kurulu'] == true
                        ? OutlinedButton.new
                        : FilledButton.new)(
                      onPressed: () => ajanKur(context, c, a['ad'] as String),
                      child: Text(a['kurulu'] == true ? 'Güncelle' : 'Kur'),
                    ),
                  ],
                  // Termux dışında (masaüstü, başka makinenin köprüsü) OpenCode
                  // o makinede terminalde resmi betikle kurulur.
                  if (!termux &&
                      a['ad'] == 'opencode' &&
                      a['kurulu'] != true) ...[
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () => opencodeKur(context, c),
                      child: const Text('Kur'),
                    ),
                  ],
                ],
              ),
            ),
            // Başka bir ajan bu ajana iş verdiğinde ("bunu agy'ye yaptır")
            // kullanılacak model ve effort.
            if (a['kurulu'] == true && c.yetenek('gorev_varsayilani'))
              _gorevSatiri(t, a['ad'] as String),
          ],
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
                  label: const Text('MCP sunucuları'),
                ),
              ),
            ),
        ],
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
            'İş verilince',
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
              altBaslik: 'Başka bir ajan ${ajanaYonelme(ajan)} iş verdiğinde',
              sec: (m, e) async {
                try {
                  await c.gorevVarsayilaniSec(ajan, m, e);
                } catch (h) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Kaydedilemedi: $h')),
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
        ? 'giriş anahtarı iptal edilmiş; yeniden giriş yap'
        : k.contains('expired') || k.contains('süresi')
        ? 'girişin süresi dolmuş; yeniden giriş yap'
        : k.contains('401') || k.contains('unauthori')
        ? 'hesap yetkisi reddedildi; yeniden giriş yap'
        : 'son oturum giriş hatasıyla düştü; yeniden giriş yap';
    final hesap = a['hesap'] as String?;
    final (simge, renk, metin) = sorun != null
        ? (Icons.error_outline_rounded, r.error, 'Giriş geçersiz: $sorun')
        : a['giris'] == true
        ? (
            Icons.check_circle_outline_rounded,
            const Color(0xFF16A34A),
            hesap == null ? 'Giriş var' : 'Giriş var · $hesap',
          )
        : (Icons.cancel_outlined, r.error, 'Giriş yok');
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
    baslik: 'Yankı ve sesli konuşma',
    aciklama:
        'Yeni Yankı ve Asistan oturumlarının seçimleri. Bir sohbette '
        'değiştirdiğin seçim de buraya kaydedilir.',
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
    return _Bolum(
      simge: Icons.cable_outlined,
      baslik: 'Köprü',
      aciklama: 'Termux\'ta çalışan ve ajanları süren küçük servis.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Sürüm ${surum ?? '?'}'
            '${eski ? ' · güncel değil (en az ${Calisma.gerekenKopruSurumu} gerekiyor)' : ''}'
            ' · 127.0.0.1:${c.ayarlar.port}',
            style: t.textTheme.bodyMedium?.copyWith(
              color: eski ? r.error : null,
            ),
          ),
          if (c.kok != null)
            Text(
              c.kok!,
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            ),
          if (Termux.destekleniyor) ...[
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
                            tamam ? 'Köprü güncellendi.' : 'Köprü güncellenemedi; "Araçları yeniden kur"u dene.',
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
                  label: const Text('Köprüyü güncelle'),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      kurulumuCalistir(context, c, c.ayarlar.ajanlar),
                  icon: const Icon(Icons.restart_alt, size: 18),
                  label: const Text('Araçları yeniden kur'),
                ),
                TextButton(
                  onPressed: Termux.kopruyuBaslat,
                  child: const Text('Yeniden başlat'),
                ),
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
    final termux = Termux.destekleniyor;
    String gb(num? b) => b == null ? '?' : '${(b / 1e9).toStringAsFixed(1)} GB';
    return _Bolum(
      simge: Icons.terminal,
      baslik: 'Termux ve geliştirme araçları',
      aciklama:
          'Kurulu olmayanlara dokunup işaretle, "Seçilenleri kur" ile topluca kur. '
          'Yıldızlılar projelerine göre önerilir. Ajanlar eksik araçları kendileri de kurabilir.',
      sag: IconButton(
        tooltip: 'Yenile',
        onPressed: _yukle,
        icon: const Icon(Icons.refresh, size: 18),
      ),
      child: d == null
          ? _bekle('araclar')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ..._paketGruplari(t, araclar, termux),
                const SizedBox(height: 10),
                Text(
                  'Boş alan: ${gb(d['disk_bos'] as num?)} / ${gb(d['disk_toplam'] as num?)}'
                  '${termux ? (d['depolama'] == true ? ' · paylaşılan depolama bağlı' : ' · paylaşılan depolama bağlı değil') : ''}',
                  style: t.textTheme.bodySmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
                if (termux) ...[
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
                                await _terminalde(
                                  'pkg install -y $p',
                                  'Kurulum',
                                );
                              },
                        icon: const Icon(Icons.download_outlined, size: 18),
                        label: Text(
                          _secilenPaketler.isEmpty
                              ? 'Seçilenleri kur'
                              : 'Seçilenleri kur (${_secilenPaketler.length})',
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _paketKur,
                        icon: const Icon(Icons.add_box_outlined, size: 18),
                        label: const Text('Adla kur'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            _terminalde('pkg upgrade -y', 'Güncelleme'),
                        icon: const Icon(Icons.system_update_alt, size: 18),
                        label: const Text('Tümünü güncelle'),
                      ),
                      if (d['depolama'] != true)
                        OutlinedButton.icon(
                          onPressed: () => _terminalde(
                            'termux-setup-storage',
                            'Depolama izni',
                          ),
                          icon: const Icon(Icons.sd_storage_outlined, size: 18),
                          label: const Text('Depolama erişimi ver'),
                        ),
                      OutlinedButton.icon(
                        onPressed: () => _terminalde(
                          'pkg install -y proot-distro && proot-distro install ubuntu',
                          'Ubuntu kurulumu',
                        ),
                        icon: const Icon(Icons.layers_outlined, size: 18),
                        label: const Text('Ubuntu (proot) kur'),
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
      _bildir(
        '$ad bağlandı (${r['ad']}). '
        '${r['durum'] == 'servis'
            ? 'Köprü orada servis olarak kuruldu; bilgisayar açılınca kendiliğinden başlar.'
            : r['durum'] == 'nohup'
            ? 'Köprü orada başlatıldı (servis kurulamadı; makine yeniden başlayınca yeniden bağlanman gerekebilir).'
            : 'Oradaki köprü zaten çalışıyordu.'}',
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
      (gruplar[a['grup'] as String? ?? 'Araçlar'] ??= []).add(a);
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
                  '${oneriler.length} paket öneriliyor (projelerine ve temel ihtiyaca göre).',
                  style: t.textTheme.bodySmall,
                ),
              ),
              TextButton(
                onPressed: () =>
                    setState(() => _secilenPaketler.addAll(oneriler)),
                child: const Text('Önerilenleri seç'),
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
      if (!kurulu && paket != null) 'paket: $paket',
      if (oneri != null) 'önerilme nedeni: $oneri',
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
    final ad = TextEditingController();
    final paket = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Termux paketi kur'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: ad,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'ör. rust golang openjdk-21 dart',
                ),
                onSubmitted: (v) => Navigator.pop(context, v),
              ),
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
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, ad.text),
            child: const Text('Kur'),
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
    await _terminalde('pkg install -y $temiz', 'Kurulum');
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
                      '${s['uzerinden'] != null ? '  ·  ${s['uzerinden']} üzerinden' : ''}',
                      style: t.textTheme.bodySmall?.copyWith(
                        color: r.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Düzenle',
                onPressed: () => _sunucuDuzenle(s),
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Sil',
                onPressed: () async {
                  final evet = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text('$ad silinsin mi?'),
                      content: const Text(
                        "Yalnız Atölye'deki kayıt silinir; sunucuya dokunulmaz.",
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Vazgeç'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Sil'),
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
                    ? '✗ Sunucu bu telefonun anahtarını tanımıyor. "Anahtarı gönder" ile bir kez parolanı girip ekleyebilirsin.'
                    : sonuc,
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
                    label: const Text("Atölye'sine bağlan"),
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
                    label: const Text("Atölye'yi kaldır"),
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
                  label: const Text('Dene'),
                ),
                (anahtarSorunu ? FilledButton.tonalIcon : TextButton.icon)(
                  onPressed: mesgul ? null : () => _anahtarGonder(s),
                  icon: _calisan == 'anahtar:$ad'
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.key_outlined, size: 18),
                  label: const Text('Anahtarı gönder'),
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
                    label: const Text('Anahtarı incele'),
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
    Widget satir(Map<String, dynamic> a) {
      final ajan = a['ad'] as String;
      final kurulu = a['kurulu'] == true;
      final giris = a['giris'] == true;
      final (durum, renk) = !kurulu
          ? ('kurulu değil', r.onSurfaceVariant)
          : giris
          ? ('giriş var', const Color(0xFF22C55E))
          : ('giriş yok', r.error);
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
                durum,
                style: t.textTheme.bodySmall?.copyWith(color: renk),
              ),
            ),
            if (!kurulu)
              TextButton(
                onPressed: mesgul ? null : () => _sunucuyaKur(ad, [ajan]),
                child: const Text('Kur'),
              )
            else if (!giris)
              FilledButton.tonal(
                onPressed: mesgul ? null : () => _sunucuGiris(ad, ajan),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Giriş yap'),
              ),
            if (kurulu)
              PopupMenuButton<String>(
                enabled: !mesgul,
                tooltip: 'Diğer',
                icon: const Icon(Icons.more_vert, size: 18),
                onSelected: (s) => switch (s) {
                  'giris' => _sunucuGiris(ad, ajan),
                  _ => _sunucuyaKur(ad, [ajan]),
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'giris',
                    child: Text(
                      giris ? 'Yeniden giriş yap' : 'Sunucuda giriş yap',
                    ),
                  ),
                  const PopupMenuItem(value: 'kur', child: Text('Güncelle')),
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
          if (eksik.length > 1 && !kuruluyor)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: mesgul ? null : () => _sunucuyaKur(ad, eksik),
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('Eksikleri kur'),
              ),
            ),
          if (kur != null && kur.basladi) _sunucuKurulumDurumu(t, kur),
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
        '${(k!['anahtarlar'] as List).length} API anahtarı',
    ];
    final kendi = gh?['giris'] == true;
    final metin = !acik
        ? 'kapalı: bu sunucuya kimlik gitmez'
        : [
            tasinan.isEmpty
                ? 'köprüde taşınacak kimlik yok'
                : 'köprüden: ${tasinan.join(', ')}',
            if (kendi) 'GitHub: sunucunun kendi girişi önce',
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
            child: Text('Kimlikler', style: t.textTheme.bodyMedium),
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
        title: Text('Atölye $ad sunucusundan kaldırılsın mı?'),
        content: const Text(
          'Silinecekler: Atölye servisi ve köprüsü, ~/.atolye klasörü (köprü, '
          'Python ortamı, yardımcılar, oturum geçmişi), Atölye\'nin git '
          'kayıtları (refs/atolye), bu telefonun tünel anahtarı ve /tmp\'deki '
          'kimlik soketleri.\n\nDokunulmayacaklar: sunucunun kendi Claude, '
          'Codex ve GitHub girişleri, projelerin ve SSH anahtarın.\n\n'
          'Bu sunucuda çalışan Atölye oturumları kapanır. Geri alınamaz.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Kaldır'),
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
      _bildir('$ad: Atölye kaldırıldı.');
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
                    ? '@${_gh?['kullanici']} · sunuculara verilir'
                    : 'verilmez')
              : 'bu cihazda GitHub girişi yok',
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
              ? 'sunucu anahtarı kayıtlı'
              : 'yok (sunucuda kendi girişi gerekir)',
          k['claude'] == true,
          [
            TextButton(
              onPressed: mesgul
                  ? null
                  : () async {
                      await girisPenceresi(context, c, 'claude_jeton');
                      if (mounted) await _yukle();
                    },
              child: Text(k['claude'] == true ? 'Yenile' : 'Anahtar al'),
            ),
            PopupMenuButton<String>(
              enabled: !mesgul,
              tooltip: 'Diğer',
              icon: const Icon(Icons.more_vert, size: 18),
              onSelected: (x) => x == 'sil'
                  ? _kimlikAyarla({'claude': null})
                  : _anahtarSor(
                      'Claude sunucu anahtarı',
                      'claude setup-token çıktısı (sk-ant-oat01-…)',
                      (v) => _kimlikAyarla({'claude': v}),
                    ),
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'yapistir',
                  child: Text('Anahtarı yapıştır'),
                ),
                if (k['claude'] == true)
                  const PopupMenuItem(value: 'sil', child: Text('Sil')),
              ],
            ),
          ],
        ),
        for (final a in bilinen)
          satir(a, kayitli.contains(a) ? 'kayıtlı' : '—', kayitli.contains(a), [
            if (kayitli.contains(a))
              IconButton(
                tooltip: 'Sil',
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
                      'Anahtar',
                      (v) => _kimlikAyarla({'anahtar': a, 'deger': v}),
                    ),
              child: Text(kayitli.contains(a) ? 'Değiştir' : 'Ekle'),
            ),
          ]),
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
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, kutu.text.trim()),
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
    kutu.dispose();
    if (v != null && v.isNotEmpty) await kaydet(v);
  }

  Widget _sunucuKurulumDurumu(ThemeData t, KurulumDurumu k) {
    final r = t.colorScheme;
    final son = k.satirlar.length > 4
        ? k.satirlar.sublist(k.satirlar.length - 4)
        : k.satirlar;
    final (simge, metin, renk) = k.calisiyor
        ? (
            null,
            k.adim.isEmpty ? 'Sunucuya bağlanılıyor…' : k.adim,
            r.onSurface,
          )
        : k.basarili
        ? (Icons.check_circle, 'Kurulum tamamlandı', const Color(0xFF22C55E))
        : (Icons.error_outline, k.hata ?? 'Kurulum tamamlanamadı.', r.error);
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
            ],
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

  Future<void> _sunucuyaKur(String ad, List<String> ajanlar) async {
    _kurIzlenen.add(ad);
    await c.sunucuyaKur(ad, ajanlar);
  }

  Future<void> _sunucuGiris(String ad, String ajan) async {
    await girisPenceresi(context, c, ajan, sunucu: ad);
    if (mounted) await _sunucuDene(ad);
  }

  Future<void> _sunucuDene(String ad) => _yap('dene:$ad', () async {
    try {
      final r = await c.istemci.iste('sunucu_dene', {'ad': ad});
      final araclar = (r['araclar'] as List).join(', ');
      _sinanan[ad] =
          '✓ bağlandı · ${araclar.isEmpty ? 'ajan bulunamadı' : araclar}';
      final ajanlar = r['ajanlar'];
      if (ajanlar is List) {
        _sunucuAjan[ad] = ajanlar
            .cast<Map>()
            .map((m) => m.cast<String, dynamic>())
            .toList();
      }
      if (r['kimlik'] is bool) _sunucuKimlik[ad] = r['kimlik'] as bool;
      final gh = r['github'];
      if (gh is Map) {
        _sunucuGh[ad] = gh.cast<String, dynamic>();
      } else {
        _sunucuGh.remove(ad);
      }
      _sinananSsh.remove(ad);
    } catch (e) {
      _sinanan[ad] = '✗ $e';
      final a = sshAyrintisi(e);
      if (a != null) {
        _sinananSsh[ad] = a;
      } else {
        _sinananSsh.remove(ad);
      }
    }
  });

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
          title: const Text('Anahtarı sunucuya gönder'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$hedef hesabının parolasını bir kez gir. Bu telefonun SSH '
                  'anahtarı (yoksa şimdi oluşturulur) sunucudaki '
                  '~/.ssh/authorized_keys dosyasına eklenir; sonra Atölye '
                  'parolasız bağlanır. Parola kaydedilmez.',
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: parola,
                  autofocus: true,
                  obscureText: gizli,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Parola',
                    suffixIcon: IconButton(
                      tooltip: gizli ? 'Göster' : 'Gizle',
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
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Gönder'),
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
              ? 'Anahtar zaten sunucudaydı.'
              : 'Anahtar eklendi. Bağlantı deneniyor…',
        );
      } catch (e) {
        _sinanan[ad] = '✗ Anahtar gönderilemedi: $e';
        return;
      }
    });
    if (_sinanan[ad]?.startsWith('✗ Anahtar gönderilemedi') != true) {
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
          title: Text(s == null ? 'Sunucu ekle' : 'Sunucuyu düzenle'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: ad,
                    decoration: const InputDecoration(
                      labelText: 'Ad',
                      hintText: 'ev-sunucusu',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: host,
                    decoration: const InputDecoration(
                      labelText: 'Adres',
                      hintText: 'Sabit IP, alan adı ya da Tailscale adı',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: kullanici,
                          decoration: const InputDecoration(
                            labelText: 'Kullanıcı',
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
                    decoration: const InputDecoration(
                      labelText: 'Varsayılan klasör',
                      hintText: '/home/kullanici/projeler',
                    ),
                  ),
                  if (digerleri.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String?>(
                      initialValue: uzerinden,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Bağlantı',
                        helperText:
                            'Sunucu yalnız başka bir makinenin ağından görünüyorsa '
                            '(ör. ofisteki yerel IP) o makineyi seç.',
                        helperMaxLines: 3,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('Doğrudan'),
                        ),
                        for (final d in digerleri)
                          DropdownMenuItem(
                            value: d,
                            child: Text('$d üzerinden'),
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
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Kaydet'),
            ),
          ],
        ),
      ),
    );
    if (kaydet != true) return;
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
    });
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
            tooltip: 'Kopyala',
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
      title: const Text('Nasıl bağlanır?'),
      subtitle: Text('SSH ya da Tailscale', style: kucuk),
      children: [
        Text(
          '1. Makinede SSH sunucusu açık olmalı (LifeOS\'ta: '
          'sudo systemctl enable --now sshd).',
          style: kucuk,
        ),
        const SizedBox(height: 6),
        Text(
          ekle == null
              ? '2. Önce yukarıdan bu telefonun SSH anahtarını oluştur; sonra '
                    'makinede onu ~/.ssh/authorized_keys dosyasına ekle.'
              : '2. Makinede bu telefonun anahtarını ekle:',
          style: kucuk,
        ),
        if (ekle != null) komut(ekle),
        const SizedBox(height: 6),
        Text(
          '3. Adres: makinenin sabit IP\'si ya da alan adı. Evin dışından '
          'ulaşılamıyorsa Tailscale kullan:',
          style: kucuk,
        ),
        const SizedBox(height: 4),
        Text('• Makinede Tailscale\'i kur ve aç:', style: kucuk),
        komut('curl -fsSL https://tailscale.com/install.sh | sh'),
        komut('sudo tailscale up'),
        Text(
          '• Telefona Play Store\'dan Tailscale uygulamasını kur, aynı hesapla '
          'gir. Termux\'a ayrıca bir şey kurmak gerekmez: Tailscale Android\'de '
          'VPN olarak çalışır, Termux\'un bağlantıları da onun üzerinden gider.',
          style: kucuk,
        ),
        const SizedBox(height: 4),
        Text(
          '• Adres olarak makinenin Tailscale adını (tailscale status) ya da '
          '100.x.y.z adresini yaz.',
          style: kucuk,
        ),
        const SizedBox(height: 6),
        Text(
          '4. Kaydettikten sonra "Dene" ile bağlantıyı sına. Asistan\'da bu '
          'makineyi seçince LifeOS (ve kuruluysa LifeOS Folio) araçları bağlanır.',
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
      baslik: 'Arka planda çalışma',
      aciklama:
          'Telefon kilitlense ya da başka uygulamaya geçsen de Atölye ve '
          'ajanlar çalışmayı sürdürsün.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bildirim alanında açık kal'),
            subtitle: const Text(
              'Küçük, sessiz bir "Atölye açık" bildirimi durur; Android '
              'uygulamayı arka planda kapatmaz. Ajan çalışırken ve sesli '
              'konuşmada her zaman açıktır. Bildirimdeki "Atölye\'den çık" '
              'ile kapatabilirsin.',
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
            title: const Text('Atölye için pil kısıtlaması'),
            subtitle: Text(
              _muaf == null
                  ? '…'
                  : _muaf!
                  ? 'Kısıtlama yok: arka planda kapatılmaz.'
                  : 'Kısıtlı: Android arka planda uygulamayı durdurabilir.',
            ),
            trailing: _muaf == false
                ? FilledButton.tonal(
                    onPressed: Bildirim.pilIzniIste,
                    child: const Text('Kaldır'),
                  )
                : null,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.terminal_rounded),
            title: const Text('Termux için pil kısıtlaması'),
            subtitle: const Text(
              'Köprü ve ajanlar Termux\'ta çalışır. Termux\'un ayarında '
              'Pil > "Kısıtlamasız" seç. Kurulum betiği Termux\'ta uyanık '
              'kalma kilidini (termux-wake-lock) de açar.',
            ),
            trailing: TextButton(
              onPressed: Bildirim.termuxPilAyari,
              child: const Text('Aç'),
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
      _hata = 'Denetlenemedi: $e';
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
      baslik: 'Uygulama güncellemesi',
      aciklama:
          'Yeni sürümler GitHub\'daki $guncellemeDeposu deposundan gelir.',
      child: ListenableBuilder(
        listenable: Listenable.merge([yeniSurum, guncellemeIndirmesi]),
        builder: (context, _) {
          final yeni = yeniSurum.value;
          final ind = guncellemeIndirmesi.value;
          final kuruluyor = ind.calisiyor;
          final hata = _hata ?? ind.hata;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                k == null
                    ? 'Kurulu sürüm okunuyor…'
                    : 'Kurulu: ${k.ad} (yapı ${k.kod})',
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
                        'Yeni sürüm: ${yeni.ad}',
                        style: t.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        [
                          'yapı ${yeni.kod}',
                          if (yeni.tarih != null) _tarih(yeni.tarih!.toLocal()),
                          if (yeni.boyut > 0)
                            '${(yeni.boyut / 1e6).toStringAsFixed(0)} MB',
                          if (yeni.sha256 == null) 'özet yok, doğrulanmayacak',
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
                              '%${(ind.oran! * 100).toStringAsFixed(0)} indirildi',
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
                  'Güncelsin.',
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
                      label: Text(kuruluyor ? 'İndiriliyor…' : 'İndir ve kur'),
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
                    label: const Text('Güncellemeleri denetle'),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Açılışta denetle'),
                subtitle: const Text('Günde en çok bir kez'),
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
        title: Text(eski == null ? 'Yeni istem' : 'İstemi düzenle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ad,
              decoration: const InputDecoration(
                labelText: 'Kısa ad',
                prefixText: '/',
                helperText: 'Boşluksuz, ör. test',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: metin,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: 'Ajana gidecek metin',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Kaydet'),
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
      baslik: 'Hazır istemler',
      aciklama:
          'Yazma kutusunda "/" yazınca çıkar; seçince metni kutuya gelir, '
          'göndermeden önce düzenleyebilirsin.',
      sag: TextButton.icon(
        onPressed: _duzenle,
        icon: const Icon(Icons.add, size: 16),
        label: const Text('Ekle'),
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
                tooltip: 'Sil',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _kaydet([..._liste]..removeAt(i)),
              ),
            ),
          if (_liste.isEmpty)
            Text('İstem yok.', style: TextStyle(color: r.onSurfaceVariant)),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _kaydet(varsayilanIstemler),
              child: const Text('Varsayılanlara dön'),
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
class _BagliUygulamalarBolumu extends StatefulWidget {
  const _BagliUygulamalarBolumu({required this.calisma});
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
        title: Text('$ad bağlantısı kaldırılsın mı?'),
        content: Text(
          '$ad köprüye bir daha bağlanamaz, açık sohbetleri silinir. '
          'Yeniden bağlanmak isterse izin yine sorulur.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Kaldır'),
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Kaldırılamadı: $e')));
      }
    }
    await _yukle();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final liste = _liste;
    return _Bolum(
      simge: Icons.apps_outlined,
      baslik: 'Bağlı uygulamalar',
      aciklama:
          'İzin verdiğin uygulamalar (ör. Folio) telefondaki Claude Code ve '
          'Codex\'e Atölye üzerinden soru sorar. Yalnız kendi sohbetlerini '
          'görürler; projelerin ve sunucuların onlara kapalıdır.',
      sag: IconButton(
        tooltip: 'Yenile',
        onPressed: _yukle,
        icon: const Icon(Icons.refresh, size: 20),
      ),
      child: _hata != null
          ? Text(_hata!, style: TextStyle(color: r.error))
          : liste == null
          ? const Center(child: CircularProgressIndicator())
          : liste.isEmpty
          ? Text(
              'Bağlı uygulama yok. Bir uygulama bağlanmak istediğinde Atölye '
              'izin sorar.',
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            )
          : Column(
              children: [
                for (final x in liste)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.circle,
                      size: 10,
                      color: x['bagli'] == true ? Colors.green : r.outline,
                    ),
                    title: Text(x['etiket'] as String? ?? x['paket'] as String),
                    subtitle: Text(
                      '${x['paket']} · '
                      '${x['bagli'] == true ? 'bağlı' : 'bağlı değil'}'
                      '${(x['oturum'] as int? ?? 0) > 0 ? ' · ${x['oturum']} sohbet' : ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      tooltip: 'Bağlantıyı kaldır',
                      icon: const Icon(Icons.link_off_rounded),
                      onPressed: () => _kaldir(x),
                    ),
                  ),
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Silinemedi: $e')));
      }
    }
    await _yukle();
  }

  static String _ad(String anahtar) {
    final parca = anahtar.split('/').where((p) => p.isNotEmpty).toList();
    return parca.isEmpty ? anahtar : parca.last;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final projeler = _projeler;
    return _Bolum(
      simge: Icons.verified_user_outlined,
      baslik: 'Proje izinleri',
      aciklama:
          'Bir oturumda seçtiğin izin kipi o projenin yeni oturumlarında da '
          'kullanılır. Onaylarda "Bu projede hep" dediğin araçlar o projede '
          'bir daha sorulmaz.',
      sag: IconButton(
        tooltip: 'Yenile',
        onPressed: _yukle,
        icon: const Icon(Icons.refresh, size: 20),
      ),
      child: _hata != null
          ? Text(_hata!, style: TextStyle(color: r.error))
          : projeler == null
          ? const Center(child: CircularProgressIndicator())
          : projeler.isEmpty
          ? Text(
              'Henüz kayıtlı proje izni yok.',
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
                tooltip: 'Bu projenin izinlerini unut',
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
              if (mod != null)
                InputChip(
                  avatar: Icon(bicim(mod).$4, size: 16),
                  label: Text('Kip: ${bicim(mod).$2}'),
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
          if (mod == null && hep.isEmpty)
            Text(
              'Kayıt yok',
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

const List<AyarKategorisi> ayarKategorileri = [
  (
    kimlik: 'ajanlar',
    ad: 'Ajanlar ve izinler',
    aciklama: 'Kurulum, giriş, proje izinleri',
    simge: Icons.smart_toy_outlined,
  ),
  (
    kimlik: 'ses',
    ad: 'Yankı ve sesli konuşma',
    aciklama: 'Ses, dil, sesle onay',
    simge: Icons.graphic_eq_rounded,
  ),
  (
    kimlik: 'baglanti',
    ad: 'GitHub, SSH ve sunucular',
    aciklama: 'Hesap, anahtar, uzak makineler',
    simge: Icons.dns_outlined,
  ),
  (
    kimlik: 'termux',
    ad: 'Termux ve paketler',
    aciklama: 'Geliştirme araçları, depolama, Ubuntu',
    simge: Icons.terminal,
  ),
  (
    kimlik: 'otomasyon',
    ad: 'Hazır istemler ve zamanlanmış işler',
    aciklama: 'Kısayol istemleri, saatli görevler',
    simge: Icons.schedule_outlined,
  ),
  (
    kimlik: 'gorunum',
    ad: 'Görünüm, bildirim ve widget',
    aciklama: 'Tema, tam ekran, arka planda çalışma, widget',
    simge: Icons.palette_outlined,
  ),
  (
    kimlik: 'uygulama',
    ad: 'Güncelleme ve köprü',
    aciklama: 'Uygulama sürümü, köprü',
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
        title: Text('${x['ad']} kaldırılsın mı?'),
        content: const Text(
          'Bu cihazın tünel anahtarı silinir; o cihaz bu köprüye bir daha bağlanamaz '
          '(yeniden eklemek için o cihazda profili yeniden oluşturmak gerekir).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Kaldır'),
          ),
        ],
      ),
    );
    if (evet != true) return;
    try {
      await c.istemci.iste('kopru_cihazi_kaldir', {'anahtar': x['anahtar']});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Kaldırılamadı: $e')));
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
          baslik: 'Köprü profilleri',
          aciklama:
              'Başka bir makinedeki Atölye\'ye bağlan: oradaki oturumlar, onaylar ve bildirimler '
              'burada görünür. Aşağıdaki sunuculardan birinde "Atölye\'sine bağlan"a dokun; '
              'köprü orada yoksa kurulur. Bağlantı SSH tüneliyle kurulur; bu cihazın oraya '
              'eklenen anahtarı yalnız köprüye tünel açabilir, komut çalıştıramaz.',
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
                      'Bu özellik köprünün ${Calisma.gerekenKopruSurumu} sürümünü istiyor; '
                      'bağlı köprü ${c.kopruSurumu ?? 'eski'}. Köprüyü güncelleyince '
                      'profiller ve sunucuların yanındaki "Atölye\'sine bağlan" düğmesi görünür.',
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
                                      tamam ? 'Köprü güncellendi.' : 'Köprü güncellenemedi; Güncelleme ve köprü › "Araçları yeniden kur"u dene.',
                                    ),
                                  ),
                                );
                                await _cihazlariYukle();
                              },
                        icon: const Icon(Icons.system_update, size: 18),
                        label: const Text('Köprüyü güncelle'),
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
                            title: const Text('Bu cihaz'),
                            subtitle: Text(_buCihaz ?? 'Bu cihazın köprüsü'),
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
                                      'sunucu: ${p['sunucu']}',
                                      'port ${p['port']}',
                                    ].join('  ·  '),
                                  ),
                                  if (c.ayniMakine(p) case final x?)
                                    Text(
                                      'Bu, ${x['ad']} ile aynı makine: "${p['sunucu']}" '
                                      'kaydının adresi o makineye çıkıyor. Sunucunun '
                                      'adresini kontrol et ya da bu profili sil.',
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error,
                                      ),
                                    ),
                                ],
                              ),
                              onTap: () => c.profilSec(p['id'] as String),
                              trailing: IconButton(
                                tooltip: 'Profili sil',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => c.profilSil(p['id'] as String),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (profiller.isEmpty)
                      Text(
                        'Henüz profil yok.',
                        style: t.textTheme.bodySmall?.copyWith(
                          color: r.onSurfaceVariant,
                        ),
                      ),
                    const Divider(height: 24),
                    Text(
                      'Bu köprüye bağlanabilen cihazlar',
                      style: t.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    if (_cihazlar == null)
                      const LinearProgressIndicator()
                    else if (_cihazlar!.isEmpty)
                      Text(
                        'Başka cihaz eklenmemiş.',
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
                          subtitle: Text('anahtar …${x['anahtar']}'),
                          trailing: IconButton(
                            tooltip: 'Kaldır',
                            icon: const Icon(Icons.link_off),
                            onPressed: () => _cihaziKaldir(x),
                          ),
                        ),
                  ],
                ),
        );
      },
    );
  }
}
