import 'dart:async';

import 'package:flutter/material.dart';

import '../arayuz/kurulum_parcalari.dart';
import '../arayuz/ortak.dart';
import '../arayuz/tarayici_secenekleri.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/tailnet.dart';
import '../servis/tarayici.dart';
import '../servis/termux.dart';
import '../servis/yerel_motor.dart';
import 'arac_secimi.dart';
import 'giris_penceresi.dart';
import 'kurulum_ekrani.dart';

/// Kurulabilen ajanlar, ekrandaki sırayla.
const yerelAjanlar = ['claude', 'codex', 'agy', 'opencode'];

/// Android'de ilk açılış: Atölye'nin içindeki motor bu cihazda çalışabiliyorsa
/// kurulabilir; çalışamıyorsa (eski Android, 32 bit) yalnız bilgisayara bağlanılır.
class IlkKurulum extends StatefulWidget {
  const IlkKurulum({super.key, required this.calisma, required this.bitti});
  final Calisma calisma;
  final VoidCallback bitti;

  @override
  State<IlkKurulum> createState() => _IlkKurulumState();
}

class _IlkKurulumState extends State<IlkKurulum> {
  late final _destek = YerelMotor.ornek.destekleniyor().catchError(
    (_) => false,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _destek,
    builder: (context, s) => switch (s.data) {
      null => const Scaffold(),
      false when !Termux.destekleniyor => KurulumEkrani(
        calisma: widget.calisma,
        bitti: widget.bitti,
      ),
      final bool destek => YerelKurulum(
        calisma: widget.calisma,
        bitti: widget.bitti,
        destek: destek,
        ilk: destek ? YerelAdim.nerede : YerelAdim.liste,
      ),
    },
  );
}

enum YerelAdim { nerede, giris, liste, gecis, secim, kurulum }

/// Android'de ilk açılış: ajanlar bilgisayarda mı (Tailscale'den bağlanılır)
/// bu cihazda mı (Atölye'nin içindeki Linux) çalışsın. Termux ve ayrı Tailscale
/// uygulaması gerekmez.
class YerelKurulum extends StatefulWidget {
  const YerelKurulum({
    super.key,
    required this.calisma,
    required this.bitti,
    this.ilk = YerelAdim.nerede,
    this.ekle = false,
    this.destek = true,
  });

  /// Güncellemeden önce Termux'la çalışan cihaz: projeleri ve sohbetleri
  /// Atölye'nin içine geçer. Sayfa bir kez kendiliğinden açılır; geçilmeden
  /// kapanırsa (geri tuşuyla da) ana ekrandaki [GecisSeridi] hatırlatır.
  static Future<void> gecisiOner(NavigatorState gezgin, Calisma calisma) async {
    final a = calisma.ayarlar;
    if (a.gecisErtelendi > 0 ||
        !await calisma.gecisGerekli() ||
        !gezgin.mounted ||
        gezgin.canPop()) {
      return;
    }
    await gecisiAc(gezgin, calisma);
  }

  static Future<void> gecisiAc(NavigatorState gezgin, Calisma calisma) async {
    await gezgin.push(
      MaterialPageRoute<void>(
        builder: (x) => YerelKurulum(
          calisma: calisma,
          ekle: true,
          ilk: calisma.termuxta ? YerelAdim.gecis : YerelAdim.kurulum,
          bitti: () => Navigator.of(x).pop(),
        ),
      ),
    );
    calisma.gecisErtele();
  }

  final Calisma calisma;
  final VoidCallback bitti;
  final YerelAdim ilk;

  /// Ayarlar'dan açıldı: geri gidince kapanır, ilk kurulum sayılmaz.
  final bool ekle;

  /// Ajanlar bu cihazda çalışabiliyor mu.
  final bool destek;

  @override
  State<YerelKurulum> createState() => _YerelKurulumState();
}

class _YerelKurulumState extends State<YerelKurulum> {
  late YerelAdim _adim = widget.ilk;

  Calisma get c => widget.calisma.ana;
  YerelMotor get m => c.yerelMotor;
  YerelDurum get d => m.durum;

  // Bilgisayara bağlanma
  Map<String, dynamic>? _ts;
  Timer? _izle;
  String? _acilan;
  List<Map<String, dynamic>>? _liste;
  String? _baglanan, _hata;
  late bool _elleAcik = !widget.destek;
  bool _vazgecti = false;
  final _elle = TextEditingController();

  // Seçim
  final _ad = TextEditingController();
  final _ajanlar = {'claude', 'codex'};
  final _alanlar = <String>{};
  bool _yedek = true;

  /// Kurulumla birlikte Tailscale de insin; girişi kurulum ekranındadır.
  /// Termux köprüsünün Tailscale'iyle bağlanan, yenisinde de girmeli.
  late bool _tailscale =
      !widget.ekle ||
      c.ayarlar.bekleyenTailscale ||
      c.ayarlar.kopruProfilleri.any((p) => p['ts_adres'] != null);

  /// Termux'taki Atölye'den geçiliyor: projeler, sohbetler ve girişler gelsin.
  bool _termuxVar = false, _termuxtan = true;
  Timer? _tsIzle;
  bool get _tsBagli => _ts?['bagli'] == true;

  /// Kurulum ekranındaki ajanlar: seçilenler, kurulup listeden çıkınca da durur.
  late final Set<String> _istenen = {...c.ayarlar.kurulacakAjanlar};

  /// Kurulum sürerken de giriş yapılabilsin: bu cihazın köprüsü.
  Calisma? _y;

  late final _donus = AppLifecycleListener(onResume: _dondu);

  @override
  void initState() {
    super.initState();
    _donus;
    c.addListener(_ciz);
    // Hiçbiri seçilmeden Termux köprüsü aranmasın.
    if (!widget.ekle && c.ayarlar.yerelMotor == 'termux') {
      c.ayarlar.yerelMotor = 'yok';
    }
    _ad.text = c.ayarlar.cihazAdi ?? d.cihaz ?? '';
    if (!widget.destek) _liste = const [];
    unawaited(_basla());
  }

  Future<void> _basla() async {
    await m.yenile();
    if (widget.ekle && c.termuxta) _termuxVar = await Termux.kurulu();
    if (!mounted) return;
    if (_ad.text.isEmpty) _ad.text = d.cihaz ?? '';
    if (_adim == YerelAdim.gecis) unawaited(_termuxAjanlari());
    if (_adim != YerelAdim.giris && widget.destek) {
      unawaited(_tsYenile());
      _tsIzle = Timer.periodic(const Duration(seconds: 2), (_) {
        if (_adim == YerelAdim.kurulum) unawaited(_tsYenile());
      });
    }
    if (widget.ekle && widget.ilk == YerelAdim.kurulum && d.yarim) {
      await _surdur(); // yarıda kalmıştı
    } else if (!widget.ekle &&
        c.linuxta &&
        (d.kurulu || d.yarim || d.iss != null)) {
      // Kurulurken uygulama kapanmış: kaldığı yerden.
      setState(() => _adim = YerelAdim.kurulum);
      await _surdur();
    } else if (_adim == YerelAdim.giris) {
      await _baglanmayaBasla();
    }
  }

  /// Geçişte Termux'ta hangi ajanlar kuruluysa burada da onlar kurulur.
  Future<void> _termuxAjanlari() async {
    for (var i = 0; i < 6 && mounted && _adim == YerelAdim.gecis; i++) {
      try {
        final r = await c.yereldeIste('durum');
        final l = {
          for (final a in (r['ajanlar'] as List).cast<Map>())
            if (a['kurulu'] == true && yerelAjanlar.contains(a['ad']))
              a['ad'] as String,
        };
        if (!mounted || _adim != YerelAdim.gecis) return;
        if (l.isNotEmpty) {
          setState(
            () => _ajanlar
              ..clear()
              ..addAll(l),
          );
        }
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }
  }

  @override
  void dispose() {
    _vazgecti = true;
    _izle?.cancel();
    _tsIzle?.cancel();
    _donus.dispose();
    c.removeListener(_ciz);
    _y?.removeListener(_ciz);
    c.yereliBirak();
    _elle.dispose();
    _ad.dispose();
    super.dispose();
  }

  void _ciz() {
    if (!mounted) return;
    if (_adim == YerelAdim.kurulum && d.kopruAcik) {
      final y = c.yerelCalisma;
      if (!identical(y, _y)) {
        _y?.removeListener(_ciz);
        _y = y;
        if (!identical(y, c)) y.addListener(_ciz);
      }
    }
    setState(() {});
  }

  void _dondu() {
    if (_adim == YerelAdim.giris) unawaited(_tsBak());
    if (_adim == YerelAdim.liste) unawaited(_listele());
  }

  void _git(YerelAdim a) => setState(() {
    _izle?.cancel();
    _hata = null;
    _adim = a;
  });

  /// Geri tuşunun döneceği adım; yoksa sayfa kapanır.
  YerelAdim? get _onceki => switch (_adim) {
    _ when _adim == widget.ilk && widget.ekle => null,
    YerelAdim.secim when widget.ilk == YerelAdim.gecis => YerelAdim.gecis,
    // Kurulum sürerken bilgisayar ekleniyordu
    YerelAdim.giris || YerelAdim.liste when c.linuxta => YerelAdim.kurulum,
    _ => widget.ekle ? null : YerelAdim.nerede,
  };

  void _geri() {
    if (_adim == YerelAdim.giris && _ts?['suruyor'] == true) {
      unawaited(c.tsIc('iptal'));
    }
    if (_onceki case final o?) {
      _git(o);
    } else {
      Navigator.maybePop(context);
    }
  }

  void _bitir() {
    c.ayarlar.kurulumBitti = true;
    c.tailscaleBeklet(false);
    widget.bitti();
  }

  bool _bakiliyor = false;

  /// Geçişin sonu. Termux'takinin Tailscale'iyle ulaşılan bilgisayar, burada
  /// girilmeden açılmaz: gerekiyorsa bir kez söylenir.
  Future<void> _tamam() async {
    final l = [
      for (final p in c.ayarlar.kopruProfilleri)
        if (p['ts_adres'] != null) p,
    ];
    if (!widget.ekle || _tsBagli || l.isEmpty) return _bitir();
    if (_bakiliyor) return;
    setState(() => _bakiliyor = true);
    // Telefondaki Tailscale uygulaması ya da SSH ile açılan sorulmaz.
    final yok = (await Future.wait([
      for (final p in l)
        c
            .makineYolu(p['id'] as String)
            .then<Object?>((_) => null, onError: (_) => p['ad']),
    ])).nonNulls;
    if (!mounted) return;
    setState(() => _bakiliyor = false);
    if (yok.isEmpty) return _bitir();
    final gir = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('{ad} için Tailscale\'e gir', {'ad': yok.join(', ')})),
        content: Text(
          tx(
            'Tailscale bu cihazla bilgisayarların arasında güvenli bir yol '
            'açar. Termux\'takinin yerine Atölye\'ninkine bir kez girmen '
            'yeter; girmezsen bilgisayarlarına ulaşılamaz.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tx('Sonra')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tx('Giriş yap')),
          ),
        ],
      ),
    );
    if (!mounted || gir == null) return;
    gir ? await _baglanmayaBasla() : _bitir();
  }

  // --- bilgisayara bağlan

  Future<void> _baglanmayaBasla() async {
    _git(YerelAdim.giris);
    _acilan = null;
    final ts = await c.tsIc();
    if (!mounted || _adim != YerelAdim.giris) return;
    setState(() => _ts = ts);
    if (ts?['bagli'] == true) return _listeyeGec();
    if (ts?['suruyor'] != true) {
      final y = await c.tsIc('gir');
      if (!mounted || _adim != YerelAdim.giris) return;
      setState(() => _ts = y ?? _ts);
    }
    _izle?.cancel();
    _izle = Timer.periodic(const Duration(seconds: 1), (_) => _tsBak());
  }

  bool _soruluyor = false;
  Future<void> _tsBak() async {
    if (_soruluyor) return;
    _soruluyor = true;
    final ts = await c.tsIc();
    _soruluyor = false;
    if (!mounted || _adim != YerelAdim.giris || ts == null) return;
    setState(() => _ts = ts);
    if (ts['bagli'] == true) return _listeyeGec();
    final url = ts['url'] as String?;
    if (url != null && url != _acilan) {
      _acilan = url;
      _tarayici(url);
    }
    if (ts['suruyor'] != true) _izle?.cancel();
  }

  /// Kurulum ekranındaki Tailscale satırı için.
  Future<void> _tsYenile() async {
    if (_soruluyor) return;
    _soruluyor = true;
    final ts = await c.tsIc();
    _soruluyor = false;
    if (!mounted || ts == null) return;
    setState(() => _ts = ts);
    if (_tsBagli && c.ayarlar.kopruProfilleri.isNotEmpty) {
      c.tailscaleBeklet(false);
    }
  }

  void _tarayici(String url) =>
      unawaited(Tarayici.ac(Uri.parse(url)).then((_) {}, onError: (_) {}));

  /// Bu cihazdaki kurulum sürerken bilgisayara bağlanılıyor: bitince kurulum
  /// sayfasına dönülür, sayfa kapanmaz.
  bool get _kurulumdan => c.linuxta && _onceki == YerelAdim.kurulum;

  void _listeyeGec() {
    // Bilgisayarları zaten ekli (ör. Termux'tan geçen): seçecek bir şey yok.
    if (_kurulumdan && c.ayarlar.kopruProfilleri.isNotEmpty) {
      c.tailscaleBeklet(false);
      return _git(YerelAdim.kurulum);
    }
    _git(YerelAdim.liste);
    _liste = null;
    unawaited(_listele());
    // Bilgisayarında Atölye'yi sonradan açarsa kendiliğinden görünsün.
    _izle = Timer.periodic(const Duration(seconds: 6), (_) => _listele());
  }

  bool _listeleniyor = false;
  Future<void> _listele() async {
    if (_listeleniyor || _baglanan != null) return;
    _listeleniyor = true;
    try {
      final l = [
        for (final x in await c.tailscaleMakineleri())
          if (x['kendi'] != true && x['adres'] != null) x,
      ];
      int sira(Map<String, dynamic> x) => x['cevrimici'] != true
          ? 2
          : x['kopru'] == false
          ? 1
          : 0;
      l.sort((a, b) => sira(a).compareTo(sira(b)));
      if (mounted) setState(() => _liste = l);
    } catch (e) {
      if (mounted && _liste == null) setState(() => _hata = '$e');
    } finally {
      _listeleniyor = false;
    }
  }

  Future<void> _baglan(String adres, {int port = 8765}) async {
    if (adres.isEmpty || _baglanan != null) return;
    setState(() {
      _baglanan = adres;
      _hata = null;
    });
    final once = c.profil?['id'];
    try {
      await c.tailscaleProfilEkle(
        Tailnet.tamamla(
          adres,
          Tailnet.alan(_ts?['ad'] as String?) ??
              Tailnet.alan(_liste?.firstOrNull?['adres'] as String?),
        ),
        port: port,
        vazgecildi: () => _vazgecti,
      );
      if (!mounted || _vazgecti) return;
      if (c.profil != null && (widget.ekle || c.profil?['id'] != once)) {
        if (!_kurulumdan) return _bitir();
        c.tailscaleBeklet(false);
        _baglanan = null;
        return _git(YerelAdim.kurulum);
      }
    } catch (e) {
      if (mounted) _hata = '$e';
    }
    if (mounted) setState(() => _baglanan = null);
  }

  Future<void> _elleBaglan() =>
      _baglan(_elle.text.trim(), port: Tailnet.portu(_elle.text));

  Future<void> _baskaHesap() async {
    setState(() => _hata = null);
    try {
      await c.tsIc('cik');
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
      return;
    }
    if (mounted) await _baglanmayaBasla();
  }

  // --- bu cihaz

  /// Gereken boş yer; kurulan araç inenin yaklaşık üç katı yer tutar.
  int get _gerekGb => 4 + (aracBoyu(_alanlar) * 3 / 1024).ceil();

  Future<void> _kur() async {
    final ad = _ad.text.trim();
    final tasi = _termuxVar && _termuxtan;
    if (tasi && !await Termux.komutIzniVar() && !await Termux.komutIzniIste()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tx(
              'Termux\'takileri getirmek için istenen izni ver ya da o seçeneği '
              'kapat.',
            ),
          ),
        ),
      );
      return;
    }
    _istenen
      ..clear()
      ..addAll(yerelAjanlar.where(_ajanlar.contains));
    c.ajanHatalari.clear();
    try {
      await m.hazirlan(alanlar: _alanlar.toList(), termuxtan: tasi);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      return;
    }
    await c.yerelMotorSec('linux');
    if (ad.isNotEmpty && ad != d.cihaz) c.ayarlar.bekleyenAd = ad;
    c.ayarlar
      ..kurulacakAjanlar = _istenen.toList()
      ..gecisKapali = false;
    // Sayfa kapansa da kurulum başlar.
    if (mounted) _git(YerelAdim.kurulum);
    if (_tailscale) unawaited(_tsHazirla());
    try {
      await m.ayar('yedek', _yedek);
      await m.kur(
        anahtar: c.ayarlar.token,
        alanlar: _alanlar.toList(),
        termuxtan: tasi,
      );
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  /// Tailscale iner ve giriş sayfası hazırlanır; tarayıcı "Giriş yap"ta
  /// açılır. Buraya dek görünen, Termux köprüsünün girişi olabilir:
  /// Atölye'nin içindekine ayrıca girilir.
  Future<void> _tsHazirla() async {
    if (mounted) setState(() => _ts = null);
    c.tailscaleBeklet(true);
    var ts = await c.tsIc();
    if (ts?['bagli'] == true) {
      c.tailscaleBeklet(c.ayarlar.kopruProfilleri.isEmpty);
    } else {
      ts = await c.tsIc('gir') ?? ts;
    }
    if (mounted && ts != null) setState(() => _ts = ts);
  }

  /// Kurulumu ya da köprüyü kaldığı yerden sürdürür.
  Future<void> _surdur() async {
    if (d.iss != null) return;
    setState(() => _hata = null);
    try {
      if (d.yarim || d.kopru == 'kapali') {
        await m.kur(anahtar: c.ayarlar.token, alanlar: d.alanlar);
      }
      await c.ajanlariKur();
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  // --- görünüm

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return PopScope(
      canPop: widget.ekle
          ? _onceki == null
          : _adim == YerelAdim.nerede || !widget.destek,
      onPopInvokedWithResult: (cikti, _) {
        if (cikti) return;
        if (_adim != YerelAdim.kurulum && _baglanan == null) _geri();
      },
      child: Scaffold(
        appBar: widget.ekle ? AppBar() : null,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, k) {
              final olcek = MediaQuery.textScalerOf(context).scale(1);
              final iki = k.maxWidth >= 860 * olcek;
              final tek = _adim == YerelAdim.giris || _adim == YerelAdim.liste;
              return SingleChildScrollView(
                key: ValueKey(_adim),
                padding: EdgeInsets.symmetric(
                  horizontal: iki ? 40 : 20,
                  vertical: iki ? 44 : 26,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: iki
                        ? (k.maxHeight - 88).clamp(0, double.infinity)
                        : 0,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: iki && !tek ? 1120 : 620,
                      ),
                      child: switch (_adim) {
                        YerelAdim.nerede => _nerede(r, iki),
                        YerelAdim.giris => _giris(r),
                        YerelAdim.liste => _makineler(r),
                        YerelAdim.gecis => _gecis(r, iki),
                        YerelAdim.secim => _secim(r, iki),
                        YerelAdim.kurulum => _kurulum(r, iki),
                      },
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _not(ColorScheme r, String s, {Color? renk}) => Text(
    s,
    style: TextStyle(
      fontSize: 14.5,
      height: 1.5,
      color: renk ?? r.onSurfaceVariant,
    ),
  );

  Widget _hataYazisi(ColorScheme r, String s) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: SelectableText(
      s,
      style: TextStyle(fontSize: 14.5, height: 1.5, color: r.error),
    ),
  );

  Widget _soluk(ColorScheme r, String s, VoidCallback? bas) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: r.onSurfaceVariant,
      textStyle: dugmeYazisi(context, 16),
    ),
    onPressed: bas,
    child: Text(s),
  );

  Widget _nerede(ColorScheme r, bool iki) {
    final a = _Secenek(
      simge: Icons.computer_rounded,
      baslik: tx('Bilgisayarımdaki köprü'),
      metin: tx(
        'Ajanlar evdeki ya da ofisteki bilgisayarında çalışır, sen buradan yönetirsin.',
      ),
      maddeler: [
        tx('Tailscale adlı güvenli ağla bağlanır, 38 MB iner'),
        tx('Projelerin bilgisayarında kalır'),
        tx('Bilgisayarında Atölye açık olmalı'),
      ],
      dugme: tx('Bilgisayarıma bağlan'),
      vurgulu: true,
      uzat: iki,
      bas: _baglanmayaBasla,
    );
    final b = _Secenek(
      simge: Icons.tablet_android_rounded,
      baslik: tx('Bu cihazdaki köprü'),
      metin: tx(
        'Atölye buraya küçük bir Linux kurar. Ajanlar bilgisayarın kapalıyken de çalışır.',
      ),
      maddeler: [
        tx('Bilgisayarlarına da bağlanabilirsin'),
        tx('Başka uygulama kurulmaz'),
        tx('Yaklaşık 350 MB iner, 3 dakika sürer'),
      ],
      dugme: tx('Bu cihaza kur'),
      uzat: iki,
      bas: () => _git(YerelAdim.secim),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        kurulumBasligi(
          r,
          tx('Ajanlar nerede çalışsın?'),
          tx(
            'Ajanların çalıştığı yere köprü denir. Biriyle başla, ötekini de ekle; ikisi birlikte çalışır.',
          ),
        ),
        const SizedBox(height: 26),
        if (iki)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: a),
                const SizedBox(width: 18),
                Expanded(child: b),
              ],
            ),
          )
        else ...[
          a,
          const SizedBox(height: 14),
          b,
        ],
        const SizedBox(height: 20),
        _not(
          r,
          tx(
            'Ötekini istediğin zaman Ayarlar › Cihazlar ve köprüler\'den eklersin.',
          ),
        ),
      ],
    );
  }

  Widget _gecis(ColorScheme r, bool iki) {
    final yer = d.bos == 0 || d.bos >= _gerekGb << 30;
    Widget satir(IconData s, String baslik, String alt) => SecimSatiri(
      simge: Icon(s, color: r.onSurfaceVariant),
      baslik: baslik,
      alt: alt,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        kurulumBasligi(
          r,
          tx('Artık Termux gerekmiyor'),
          tx(
            'Atölye\'nin kendi Linux\'u var; ajanlar onun içinde çalışır. '
            'Termux\'takileri tek dokunuşla oraya alır.',
          ),
        ),
        const SizedBox(height: 22),
        kurulumKolonlari(
          iki,
          [
            satir(
              Icons.folder_copy_outlined,
              tx('Projelerin ve sohbetlerin'),
              tx('Hepsi buraya kopyalanır, kaldığın yerden sürer'),
            ),
            satir(
              Icons.key_outlined,
              tx('Girişlerin ve ayarların'),
              tx('Yeniden giriş yapman gerekmez; yalnız Antigravity ister'),
            ),
            SecimSatiri(
              simge: Icon(Icons.smart_toy_outlined, color: r.onSurfaceVariant),
              baslik: tx('Ajanların'),
              alt: [
                for (final a in yerelAjanlar)
                  if (_ajanlar.contains(a)) ajanAdi(a),
              ].join(', '),
              son: Icon(Icons.chevron_right_rounded, color: r.onSurfaceVariant),
              dokun: () => _git(YerelAdim.secim),
            ),
          ],
          [
            satir(
              Icons.computer_rounded,
              tx('Bilgisayarların'),
              tx('Bağlantıların olduğu gibi kalır'),
            ),
            satir(
              Icons.verified_user_outlined,
              tx('Termux\'takiler silinmez'),
              tx(
                'Geçiş bitip her şeyi gördükten sonra Termux\'u kaldırabilirsin',
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(
              style: buyukDugme(context),
              onPressed: yer ? _kur : null,
              child: Text(tx('Şimdi geçir')),
            ),
            _soluk(r, tx('Sonra'), () => Navigator.maybePop(context)),
          ],
        ),
        const SizedBox(height: 14),
        _not(r, _gerekYazisi, renk: yer ? null : r.error),
      ],
    );
  }

  String get _gerekYazisi => [
    tx(
      'Linux yaklaşık 350 MB iner, ajanlar buna eklenir. {g} GB '
      'boş yer gerekir',
      {'g': _gerekGb},
    ),
    if (d.bos > 0) tx('{x} boş', {'x': YerelMotor.boyutYazisi(d.bos)}),
  ].join('; ').replaceFirst(RegExp(r'$'), '.');

  Widget _giris(ColorScheme r) {
    final ts = _ts;
    final url = ts?['url'] as String?;
    final yuzde = (ts?['yuzde'] as num?)?.toInt();
    final hata = ts?['hata'] as String?;
    final onay = ts?['durum'] == 'NeedsMachineAuth';
    final hazir = url != null || ts?['bagli'] == true || onay;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        kurulumBasligi(r, tx('Bilgisayarına bağlanalım'), _tsNedir),
        const SizedBox(height: 24),
        SecimSatiri(
          simge: Icon(
            hazir ? Icons.download_done_rounded : Icons.download_rounded,
            color: r.onSurfaceVariant,
          ),
          baslik: 'Tailscale',
          alt: tx('Atölye\'nin içinde çalışır'),
          son: hazir
              ? TamamYazisi(tx('Hazır'))
              : hata != null
              ? null
              : SuruyorYazisi(
                  yuzde == null ? tx('Hazırlanıyor') : tx('%{n}', {'n': yuzde}),
                ),
        ),
        SecimSatiri(
          simge: Icon(Icons.login_rounded, color: r.onSurfaceVariant),
          baslik: tx('Tarayıcıda giriş'),
          alt: onay
              ? tx(
                  'Bu cihaz hesapta onay bekliyor. Tailscale yönetim '
                  'sayfasından onayla.',
                )
              : hazir
              ? tx('Sayfa kendiliğinden açıldı; girince liste gelir')
              : tx('Sayfa kendiliğinden açılır; girince liste gelir'),
          son: hata != null
              ? null
              : hazir
              ? SuruyorYazisi(tx('Bekliyor'))
              : Text(
                  tx('Sırada'),
                  style: TextStyle(fontSize: 15, color: r.onSurfaceVariant),
                ),
        ),
        if (hata != null) _hataYazisi(r, hata),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (hata != null)
              KurulumDugmesi(
                metin: tx('Yeniden dene'),
                vurgulu: true,
                bas: _baglanmayaBasla,
              )
            else if (url != null)
              KurulumDugmesi(
                metin: tx('Tarayıcıyı yeniden aç'),
                vurgulu: true,
                bas: () => _tarayici(url),
              ),
            _soluk(r, tx('Geri'), _geri),
          ],
        ),
        if (url != null)
          TarayiciSecenekleri(adres: Uri.parse(url), solda: true),
        const SizedBox(height: 16),
        _not(
          r,
          tx(
            'Bilgisayarındaki Tailscale hesabıyla gir. Hesabın yoksa açılan '
            'sayfada ücretsiz açılır; bilgisayarında da Atölye\'nin '
            'kurulumundan aynı hesapla gir. VPN izni ve ayrı uygulama gerekmez.',
          ),
        ),
      ],
    );
  }

  Widget _makineler(ColorScheme r) {
    final l = _liste;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        kurulumBasligi(
          r,
          widget.destek ? tx('Bilgisayarını seç') : tx('Bilgisayarına bağlan'),
          widget.destek
              ? tx('Dokun, bağlansın.')
              : tx(
                  'Ajanların bu cihazda çalışması için 64 bit işlemci ve '
                  'Android 10 ya da yenisi gerekir. Bilgisayarındaki Atölye\'yi '
                  'buradan kullanabilirsin.',
                ),
        ),
        const SizedBox(height: 24),
        if (l == null && _hata == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (l != null && l.isEmpty && widget.destek)
          _not(
            r,
            tx(
              'Bu Tailscale hesabında başka bilgisayar yok. '
              'Bilgisayarında aynı hesapla girdiğinden emin ol.',
            ),
          ),
        for (final x in l ?? const <Map<String, dynamic>>[]) _makine(r, x),
        if (_hata case final h?) _hataYazisi(r, h),
        const SizedBox(height: 6),
        if (widget.destek)
          Wrap(
            spacing: 6,
            children: [
              for (final (s, bas) in [
                (
                  tx('Listede yok mu?'),
                  () => setState(() => _elleAcik = !_elleAcik),
                ),
                (tx('Başka hesapla gir'), _baskaHesap),
              ])
                TextButton(
                  style: TextButton.styleFrom(
                    textStyle: dugmeYazisi(context, 15),
                  ),
                  onPressed: _baglanan != null ? null : bas,
                  child: Text(s),
                ),
            ],
          ),
        if (_elleAcik) ...[
          const SizedBox(height: 10),
          _not(
            r,
            widget.destek
                ? tx(
                    'Bilgisayarında Atölye açık olmalı ve Tailscale\'e aynı '
                    'hesapla girilmiş olmalı. Yine de görünmüyorsa Tailscale '
                    'adını yaz.',
                  )
                : tx(
                    'Bu cihazda Tailscale uygulaması açık ve bilgisayarınla '
                    'aynı hesapta olmalı. Bilgisayarının Tailscale adını yaz.',
                  ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _elle,
                  enabled: _baglanan == null,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tx('Makinenin Tailscale adı (ör. ofis)'),
                    helperText: tx(
                      'Köprünün portunu değiştirdiysen: ofis:9000',
                    ),
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _elleBaglan(),
                ),
              ),
              const SizedBox(width: 10),
              KurulumDugmesi(
                metin: tx('Bağlan'),
                vurgulu: true,
                bas: _baglanan != null ? null : _elleBaglan,
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _makine(ColorScheme r, Map<String, dynamic> x) {
    final acik = x['cevrimici'] == true, kopru = x['kopru'] != false;
    final adres = x['adres'] as String;
    final bas = acik && _baglanan == null ? () => _baglan(adres) : null;
    return Opacity(
      opacity: acik ? 1 : .55,
      child: SecimSatiri(
        simge: Icon(
          Icons.desktop_windows_outlined,
          color: acik && kopru ? kurulumYesili : r.onSurfaceVariant,
        ),
        baslik: x['ad'] as String? ?? adres,
        alt: !acik
            ? tx('Çevrimdışı')
            : kopru
            ? tx('Atölye açık')
            : tx('Atölye\'ye ulaşılamıyor; o makinede açık ve güncel olmalı'),
        dokun: bas,
        son: _baglanan == adres
            ? SuruyorYazisi(tx('Bağlanıyor'))
            : acik && kopru
            ? KurulumDugmesi(metin: tx('Bağlan'), vurgulu: true, bas: bas)
            : null,
      ),
    );
  }

  String get _tsNedir => tx(
    'Tailscale, cihazlarını birbirine bağlayan güvenli ve ücretsiz bir ağdır. '
    'Bilgisayarındaki Atölye\'ye evde de dışarıda da onunla ulaşırsın.',
  );

  Future<void> _aracSec() async {
    final l = await Navigator.of(context).push<Set<String>>(
      MaterialPageRoute(
        builder: (_) => AracSecimi(secili: _alanlar, dugme: tx('Tamam')),
      ),
    );
    if (l == null || !mounted) return;
    setState(
      () => _alanlar
        ..clear()
        ..addAll(l),
    );
  }

  Widget _secim(ColorScheme r, bool iki) {
    final yer = d.bos == 0 || d.bos >= _gerekGb << 30;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        kurulumBasligi(
          r,
          tx('Köprüyü bu cihaza kuralım'),
          tx('Seç, tek düğmeye bas. Bilgisayarlarına da bağlanabilirsin.'),
        ),
        kurulumAltBasligi(r, tx('Bu cihazın adı')),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: TextField(
            controller: _ad,
            maxLength: 40,
            style: Theme.of(context).textTheme.bodyLarge
                ?.copyWith(fontSize: 17),
            decoration: const InputDecoration(
              counterText: '',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        kurulumKolonlari(
          iki,
          [
            kurulumAltBasligi(r, tx('Ajanlar')),
            for (final (ad, alt) in [
              ('claude', tx('Claude hesabın')),
              ('codex', tx('ChatGPT hesabın')),
              ('agy', tx('Google hesabın')),
              ('opencode', tx('Ücretsiz modelleri girişsiz çalışır')),
            ])
              SecimSatiri(
                simge: ajanSimgesi(r, ad),
                baslik: ajanAdi(ad),
                alt: alt,
                secili: _ajanlar.contains(ad),
                dokun: () =>
                    setState(() => _ajanlar.remove(ad) || _ajanlar.add(ad)),
              ),
            const SizedBox(height: 6),
            _not(
              r,
              tx(
                'Gemini ve kendi modelin kurulum istemez; sonra Ayarlar\'dan '
                'bağlarsın.',
              ),
            ),
          ],
          [
            kurulumAltBasligi(r, tx('Geliştirme araçları'), istege: true),
            SecimSatiri(
              simge: Icon(Icons.schedule_rounded, color: r.onSurfaceVariant),
              baslik: tx('Sonra ekle'),
              alt: tx(
                'Liste Ayarlar\'da da var; ajan gerekeni çalışırken kendisi '
                'de kurar',
              ),
              secili: _alanlar.isEmpty,
              dokun: () => setState(_alanlar.clear),
            ),
            SecimSatiri(
              simge: Icon(Icons.checklist_rounded, color: r.onSurfaceVariant),
              baslik: tx('Listeden seç'),
              alt: _alanlar.isEmpty
                  ? tx('Web, Python, Java, Go, veritabanı ve ötekiler')
                  : '${aracAdlari(_alanlar)} · ${aracBoyu(_alanlar)} MB',
              secili: _alanlar.isEmpty ? null : true,
              son: Icon(Icons.chevron_right_rounded, color: r.onSurfaceVariant),
              dokun: _aracSec,
            ),
            kurulumAltBasligi(r, tx('Projelerin')),
            if (_termuxVar)
              SecimSatiri(
                simge: Icon(Icons.move_down_rounded, color: r.onSurfaceVariant),
                baslik: tx('Termux\'takileri getir'),
                alt: tx(
                  'Projelerin, sohbetlerin ve ajan girişlerin buraya '
                  'kopyalanır; Termux\'takiler silinmez',
                ),
                secili: _termuxtan,
                dokun: () => setState(() => _termuxtan = !_termuxtan),
              ),
            SecimSatiri(
              simge: Icon(Icons.save_outlined, color: r.onSurfaceVariant),
              baslik: tx('Her gün yedekle'),
              alt: tx('Belgeler/Atölye klasörüne; uygulama silinse de kalır'),
              secili: _yedek,
              dokun: () => setState(() => _yedek = !_yedek),
            ),
            kurulumAltBasligi(r, tx('Bilgisayarların'), istege: true),
            SecimSatiri(
              simge: TailscaleSimgesi(renk: r.onSurfaceVariant),
              baslik: 'Tailscale',
              alt: tx(
                'Bu cihazı bilgisayarlarına bağlayan güvenli, ücretsiz ağ. '
                'Evde de dışarıda da onlara ulaşırsın. Yalnız bu cihazda '
                'çalışacaksan gerekmez.',
              ),
              secili: _tsBagli ? null : _tailscale,
              son: _tsBagli ? TamamYazisi(tx('Bağlı')) : null,
              dokun: _tsBagli
                  ? null
                  : () => setState(() => _tailscale = !_tailscale),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton(
                  style: buyukDugme(context),
                  onPressed: yer ? _kur : null,
                  child: Text(tx('Kur')),
                ),
                _soluk(r, tx('Geri'), _geri),
              ],
            ),
            const SizedBox(height: 14),
            _not(r, _gerekYazisi, renk: yer ? null : r.error),
          ],
        ),
      ],
    );
  }

  // --- kurulum

  static const _sira = ['linux', 'paket', 'termux', 'kopru', 'arac'];

  /// Linux tarafındaki adımın durumu: tamam, suruyor, hata ya da sirada.
  String _adimDurumu(String adim) {
    if (adim.startsWith('arac:')) {
      final id = adim.substring(5);
      if (d.kuruluAlanlar.contains(id)) return 'tamam';
      if (d.iss == 'kurulum') return d.kurulanAlan == id ? 'suruyor' : 'sirada';
      return d.hataIsi == 'kurulum' && d.hataAdimi == 'arac'
          ? 'hata'
          : 'sirada';
    }
    if (adim == 'termux') {
      return d.iss == 'tasima' || d.iss == 'kurulum' && d.adim == adim
          ? 'suruyor'
          : switch (d.tasima) {
              'oldu' => d.tasimaEksik.isEmpty ? 'tamam' : 'hata',
              'hata' => 'hata',
              _ => 'sirada',
            };
    }
    final i = _sira.indexOf(adim);
    if (d.iss == null && d.hata != null && d.hataIsi == 'kurulum') {
      final h = _sira.indexOf(d.hataAdimi ?? 'linux');
      return i < h
          ? 'tamam'
          : i == h
          ? 'hata'
          : 'sirada';
    }
    if (d.iss == 'kurulum') {
      final s = _sira.indexOf(d.adim ?? 'linux');
      return i < s
          ? 'tamam'
          : i == s
          ? 'suruyor'
          : 'sirada';
    }
    if (adim == 'kopru') {
      return switch (d.kopru) {
        'acik' => 'tamam',
        'aciliyor' => 'suruyor',
        _ => d.hataIsi == 'kopru' ? 'hata' : 'sirada',
      };
    }
    return d.kurulu ? 'tamam' : 'sirada';
  }

  /// "84 / 131 MB" ya da yüzde; indirici yazıyorsa.
  String? get _inen {
    final s = _y?.sunucuKurulum['']?.satirlar.lastOrNull?.metin ?? '';
    final mb = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*(?:MB|MiB)?\s*/\s*(\d+(?:[.,]\d+)?)\s*(MB|MiB)',
    ).firstMatch(s);
    if (mb != null) return '${mb[1]} / ${mb[2]} MB';
    final y = RegExp(r'(\d{1,3})(?:\.\d+)?\s*%').firstMatch(s);
    return y == null ? null : tx('%{n}', {'n': y[1]});
  }

  bool _kurulu(String ad) =>
      !c.ayarlar.kurulacakAjanlar.contains(ad) ||
      (_y?.ajanlar.any((a) => a['ad'] == ad && a['kurulu'] == true) ?? false);

  Widget _kurulum(ColorScheme r, bool iki) {
    final hatali =
        _hata != null ||
        d.iss == null && d.hataIsi == 'kurulum' ||
        _istenen.any(c.ajanHatalari.containsKey);
    final suruyor =
        d.iss == 'kurulum' ||
        c.kurulanAjan != null ||
        !hatali && (!d.kopruAcik || !_istenen.every(_kurulu));
    final pay = _istenen.isEmpty ? 1.0 : .7;
    final linux = d.iss == 'kurulum'
        ? d.oran
        : d.kurulu && d.kopruAcik
        ? 1.0
        : d.oran;
    final ajan = _istenen.isEmpty
        ? 0.0
        : _istenen.where(_kurulu).length / _istenen.length;
    final satirlar = [
      ('linux', 'Linux', tx('Kuruldu')),
      ('paket', 'Python, Git, Node.js', tx('Kuruldu')),
      if (d.tasima.isNotEmpty) ('termux', tx('Termux\'takiler'), tx('Geldi')),
      ('kopru', tx('Atölye köprüsü'), calisiyorYazisi),
      for (final a in gelistirmeAraclari)
        if (d.alanlar.contains(a.id)) ('arac:${a.id}', a.ad, tx('Kuruldu')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        kurulumBasligi(
          r,
          suruyor
              ? tx('Kuruluyor')
              : hatali
              ? tx('Bazıları kurulamadı')
              : tx('Kuruldu'),
          suruyor
              ? tx('Ekranı kapatabilir, başka uygulamaya geçebilirsin.')
              : hatali
              ? tx('Kurulanları kullanabilirsin; kalanı yeniden dene.')
              : tx('Hesaplarına giriş yap ve başla.'),
        ),
        const SizedBox(height: 22),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (linux * pay + ajan * (1 - pay)).clamp(0, 1),
            minHeight: 8,
            backgroundColor: r.surfaceContainerHighest,
          ),
        ),
        if (_hata case final h?) _hataYazisi(r, h),
        kurulumKolonlari(
          iki,
          [
            if (_istenen.isNotEmpty) ...[
              kurulumAltBasligi(r, tx('Ajanlar')),
              for (final ad in yerelAjanlar)
                if (_istenen.contains(ad)) _ajan(r, ad),
              const SizedBox(height: 6),
              _not(r, tx('Kurulan ajana beklemeden giriş yapabilirsin.')),
            ],
            if (!widget.ekle || _tailscale) ...[
              kurulumAltBasligi(r, tx('Bilgisayarların')),
              _tsSatiri(r),
            ],
          ],
          [
            kurulumAltBasligi(r, tx('Bu cihazdaki Linux')),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: BoxDecoration(
                color: r.surfaceContainer,
                border: Border.all(color: r.outlineVariant, width: 1.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  for (final (i, (id, ad, tamam)) in satirlar.indexed)
                    _linuxSatiri(
                      r,
                      id,
                      ad,
                      tamam,
                      son: i == satirlar.length - 1,
                      // Aynı neden her aracın altında yazmasın
                      hata:
                          id == 'termux' ||
                          i ==
                              satirlar.indexWhere(
                                (x) =>
                                    x.$1 != 'termux' &&
                                    _adimDurumu(x.$1) == 'hata',
                              ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _not(
              r,
              tx(
                'İnternet kesilirse kaldığı yerden sürer. Bir şey kurulamazsa '
                'nedeni o satırda yazar.',
              ),
            ),
            const SizedBox(height: 22),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                style: buyukDugme(context),
                onPressed: d.kopruAcik && !_bakiliyor ? _tamam : null,
                child: Text(widget.ekle ? tx('Tamam') : tx('Atölye\'ye başla')),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Kurulum sürerken girilir, bilgisayar seçilir; istenmezse atlanır.
  Widget _tsSatiri(ColorScheme r) {
    final ts = _ts;
    final yuzde = (ts?['yuzde'] as num?)?.toInt();
    final inmedi = ts?['kurulu'] != true && ts?['hata'] != null;
    final profil = c.ayarlar.kopruProfilleri.isNotEmpty;
    final iniyor = ts?['kurulu'] != true && ts?['suruyor'] == true;
    return SecimSatiri(
      simge: TailscaleSimgesi(renk: r.onSurfaceVariant),
      baslik: 'Tailscale',
      alt: inmedi
          ? '${ts!['hata']}'
          : _tsBagli && profil
          ? tx('Bilgisayarlarına her yerden ulaşırsın')
          : _tsBagli
          ? tx('Giriş yapıldı; şimdi bilgisayarını seç')
          : tx('Bilgisayarlarına ulaşmak için bir kez gir'),
      son: _tsBagli && profil
          ? TamamYazisi(tx('Bağlı'))
          : iniyor
          ? SuruyorYazisi(
              yuzde == null ? tx('Hazırlanıyor') : tx('%{n}', {'n': yuzde}),
            )
          : KurulumDugmesi(
              metin: _tsBagli
                  ? tx('Seç')
                  : inmedi
                  ? tx('Yeniden dene')
                  : tx('Giriş yap'),
              vurgulu: true,
              bas: _baglanmayaBasla,
            ),
    );
  }

  Widget _linuxSatiri(
    ColorScheme r,
    String id,
    String ad,
    String tamam, {
    required bool son,
    required bool hata,
  }) {
    final durum = _adimDurumu(id);
    final dugme = durum == 'hata' && hata
        ? KurulumDugmesi(
            metin: tx('Yeniden dene'),
            bas: id != 'termux'
                ? _surdur
                : d.iss == null
                ? m.termuxtan
                : null,
          )
        : null;
    // Dar ekranda nedeni düğmenin yanına sığmaz: düğme altına iner.
    final altta = dugme != null && MediaQuery.sizeOf(context).width < 480;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        border: son
            ? null
            : Border(bottom: BorderSide(color: r.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ad,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (durum == 'hata' && hata)
                  Text(
                    (id != 'termux'
                            ? d.hata
                            : d.tasima == 'oldu'
                            ? tx(
                                'Ötekiler geldi; {n} dosya Termux\'ta '
                                'okunamadı: {l}. Termux\'u kaldırmadan önce '
                                'bunlara bak ya da yeniden getir',
                                {
                                  'n': d.tasimaEksik.length,
                                  'l': d.tasimaEksik.take(3).join(', '),
                                },
                              )
                            : d.tasimaHatasi) ??
                        tx('Kurulamadı.'),
                    style: TextStyle(fontSize: 14, color: r.error),
                  ),
                if (altta)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: dugme,
                  ),
              ],
            ),
          ),
          if (!altta) ...[
            const SizedBox(width: 10),
            dugme ??
                switch (durum) {
                  'tamam' => TamamYazisi(tamam),
                  'suruyor' => SuruyorYazisi(d.ayrinti ?? tx('Kuruluyor')),
                  _ => Text(
                    tx('Sırada'),
                    style: TextStyle(fontSize: 15, color: r.onSurfaceVariant),
                  ),
                },
          ],
        ],
      ),
    );
  }

  Widget _ajan(ColorScheme r, String ad) {
    final a = _y?.ajanlar.where((x) => x['ad'] == ad).firstOrNull;
    final hata = c.ajanHatalari[ad];
    final kuruldu = _kurulu(ad);
    final suruyor = c.kurulanAjan == ad && !kuruldu;
    final girisli = ajanGirisli(ad, a);
    return SecimSatiri(
      simge: ajanSimgesi(r, ad),
      baslik: ajanAdi(ad),
      alt: suruyor
          ? _inen ?? tx('İniyor')
          : !kuruldu
          ? tx('Sırada')
          : ajanGirisYazisi(ad, a),
      altWidget: hata == null
          ? null
          : Text(
              hata,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: r.error),
            ),
      son: hata != null
          ? KurulumDugmesi(
              metin: tx('Yeniden dene'),
              bas: () => c.ajanlariKur([ad]),
            )
          : suruyor
          ? SuruyorYazisi(tx('Kuruluyor'))
          : !kuruldu
          ? null
          : girisli
          ? TamamYazisi(tx('Hazır'))
          : KurulumDugmesi(
              metin: tx('Giriş yap'),
              vurgulu: ad != 'opencode',
              // Kuruldu ama köprünün listesi henüz tazelenmedi.
              bas: a?['kurulu'] != true
                  ? null
                  : () async {
                      await girisPenceresi(context, _y!, ad);
                      if (mounted) await _y?.yenile();
                    },
            ),
    );
  }
}

/// "Bilgisayarımda" ve "Bu cihazda" kartları.
class _Secenek extends StatelessWidget {
  const _Secenek({
    required this.simge,
    required this.baslik,
    required this.metin,
    required this.maddeler,
    required this.dugme,
    required this.uzat,
    required this.bas,
    this.vurgulu = false,
  });
  final IconData simge;
  final String baslik, metin, dugme;
  final List<String> maddeler;
  final VoidCallback bas;
  final bool vurgulu, uzat;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Material(
      color: r.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: r.outlineVariant, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: r.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(simge, size: 24, color: r.onPrimaryContainer),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    baslik,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(metin, style: const TextStyle(fontSize: 16, height: 1.45)),
            const SizedBox(height: 14),
            for (final m in maddeler)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 7, right: 11),
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: r.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        m,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.4,
                          color: r.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (uzat) const Spacer(),
            const SizedBox(height: 14),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: vurgulu ? null : r.primaryContainer,
                foregroundColor: vurgulu ? null : r.onPrimaryContainer,
                padding: const EdgeInsets.symmetric(vertical: 17),
                textStyle: dugmeYazisi(context, 16.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              onPressed: bas,
              child: Text(dugme),
            ),
          ],
        ),
      ),
    );
  }
}
