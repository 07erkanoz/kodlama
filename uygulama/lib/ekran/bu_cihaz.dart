import 'dart:async';

import 'package:flutter/material.dart';

import '../arayuz/ayar_parcalari.dart';
import '../arayuz/kurulum_parcalari.dart';
import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/cihaz_dosyasi.dart';
import '../servis/kopru_istemci.dart';
import '../servis/termux.dart';
import '../servis/yerel_motor.dart';
import 'arac_secimi.dart';
import 'tailscale_ekle.dart';
import 'terminal_sayfasi.dart';
import 'yerel_kurulum.dart';

/// Ayarlar › Cihazlar'da bu cihazın sayfasını açan satır; cihaz Atölye'nin
/// içindeki Linux'u çalıştıramıyorsa yalnız [makine] satırı.
class BuCihazSatiri extends StatefulWidget {
  const BuCihazSatiri({super.key, required this.calisma, required this.makine});
  final Calisma calisma;
  final Widget makine;

  @override
  State<BuCihazSatiri> createState() => _BuCihazSatiriState();
}

class _BuCihazSatiriState extends State<BuCihazSatiri> {
  bool _destek = false;

  @override
  void initState() {
    super.initState();
    widget.calisma.yerelMotor.destekleniyor().then((v) {
      if (mounted) setState(() => _destek = v);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.calisma;
    final r = Theme.of(context).colorScheme;
    return Column(
      children: [
        if (c.yerelVar) widget.makine,
        if (_destek)
          AyarSatiri(
            simge: Icon(
              Icons.tablet_android_rounded,
              size: 21,
              color: r.onSurfaceVariant,
            ),
            baslik: c.yerelVar
                ? tx('Bu cihazdaki köprü')
                : tx('Ajanları bu cihaza da kur'),
            aciklama: c.linuxta
                ? tx('Ajanlar burada da çalışır. Linux, yedek, depolama')
                : c.termuxta
                ? tx('Köprü Termux\'ta çalışıyor')
                : tx(
                    'Şimdi yalnız bilgisayarlarına bağlanıyorsun; ikisi birlikte çalışır',
                  ),
            sag: ayarOku,
            dokun: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BuCihazEkrani(calisma: c),
              ),
            ),
          ),
      ],
    );
  }
}

/// Ayarlar › Cihazlar › Bu cihaz: Atölye'nin içindeki Tailscale ve Linux.
class BuCihazEkrani extends StatefulWidget {
  const BuCihazEkrani({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<BuCihazEkrani> createState() => _BuCihazEkraniState();
}

class _BuCihazEkraniState extends State<BuCihazEkrani> {
  Calisma get c => widget.calisma.ana;
  YerelMotor get m => c.yerelMotor;
  YerelDurum get d => m.durum;

  Map<String, dynamic>? _ts;
  bool _tsMesgul = false, _baslatiliyor = false, _termuxVar = false;
  ({int linux, int ajanlar, int projeler})? _boyut;
  String? _sonIs;
  Calisma? _y;
  late final _donus = AppLifecycleListener(onResume: _tsBak);

  @override
  void initState() {
    super.initState();
    _donus;
    _sonIs = d.iss;
    c.addListener(_ciz);
    unawaited(_yukle());
  }

  @override
  void dispose() {
    _donus.dispose();
    c.removeListener(_ciz);
    _y?.removeListener(_yCiz);
    c.yereliBirak();
    super.dispose();
  }

  Future<void> _yukle() async {
    await m.yenile();
    unawaited(_tsBak());
    unawaited(_boyutBak());
    final t = await Termux.kurulu();
    if (mounted) setState(() => _termuxVar = t);
  }

  Future<void> _tsBak() async {
    final ts = await c.tsIc();
    if (mounted) setState(() => _ts = ts);
  }

  Future<void> _boyutBak() async {
    if (!d.kurulu) return;
    try {
      final b = await m.boyutlar();
      if (mounted) setState(() => _boyut = b);
    } catch (_) {}
  }

  void _yCiz() {
    if (mounted) setState(() {});
  }

  void _ciz() {
    if (!mounted) return;
    if (c.linuxta && d.kopruAcik && d.iss != 'silme') {
      final y = c.yerelCalisma;
      if (!identical(y, _y)) {
        _y?.removeListener(_yCiz);
        _y = y;
        if (!identical(y, c)) y.addListener(_yCiz);
      }
    }
    final biten = _sonIs;
    _sonIs = d.iss;
    if (biten != null && d.iss == null) unawaited(_isBitti(biten));
    setState(() {});
  }

  String _eksikler() => d.okunamayan.isEmpty
      ? ''
      : '\n${tx('Okunamadığı için gelmeyen dosya: {n} ({l})', {'n': d.okunamayan.length, 'l': d.okunamayan.take(3).join(', ')})}';

  Future<void> _isBitti(String biten) async {
    final tamam = d.hata == null;
    switch (biten) {
      case 'guncelleme' when tamam:
        await _ajanlariGuncelle();
      case 'yedek' when tamam:
        _bildir(tx('Projelerin ve sohbetlerin yedeklendi.'));
      case 'tasima' when tamam:
        _bildir(
          tx('Termux\'tan {p} proje ve {s} sohbet geldi.', {
                'p': d.gelenler?.length ?? 0,
                's': d.gelenSohbet,
              }) +
              _eksikler(),
        );
        await _y?.yenile();
      case 'geri' when tamam:
        final g = [
          ...?d.gelenler,
          if (d.gelenSohbet > 0) tx('{n} sohbet', {'n': d.gelenSohbet}),
        ];
        _bildir(
          g.isEmpty
              ? tx('Yedekte yeni bir şey yoktu.')
              : tx('Geri yüklendi: {l}', {'l': g.join(', ')}) + _eksikler(),
        );
        await _y?.yenile();
      case 'silme' when tamam:
        _kaldirildi();
        return;
    }
    await _boyutBak();
  }

  void _bildir(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _dene(Future<void> Function() is_) async {
    try {
      await is_();
    } catch (e) {
      _bildir('$e');
    }
  }

  // --- işler

  Future<void> _tsCik() async {
    setState(() => _tsMesgul = true);
    await _dene(() => c.tsIc('cik'));
    await _tsBak();
    if (mounted) setState(() => _tsMesgul = false);
  }

  Future<void> _tsGir() async {
    await showDialog<bool>(
      context: context,
      builder: (_) => TailscaleEklePenceresi(calisma: c, yalnizGiris: true),
    );
    await _tsBak();
  }

  Future<void> _baslat() async {
    setState(() => _baslatiliyor = true);
    await _dene(() async {
      await m.baslat(anahtar: c.ayarlar.token);
      await m.yenile();
    });
    if (mounted) setState(() => _baslatiliyor = false);
  }

  Future<void> _aracEkle() async {
    final kurulu = d.kuruluAlanlar.toSet();
    final l = await Navigator.of(context).push<Set<String>>(
      MaterialPageRoute(
        builder: (_) => AracSecimi(
          // Kurulamamış olanlar seçili gelir
          secili: d.alanlar.toSet().difference(kurulu),
          kurulu: kurulu,
          dugme: tx('Kur'),
        ),
      ),
    );
    if (l == null || l.isEmpty) return;
    await _dene(
      () =>
          m.kur(anahtar: c.ayarlar.token, alanlar: {...kurulu, ...l}.toList()),
    );
  }

  Future<void> _ajanlariGuncelle() async {
    final y = _y;
    if (y == null) return;
    await y.yenile();
    final eski = [
      for (final a in y.ajanlar)
        if (a['kurulu'] == true && a['yeni_surum'] != null) a['ad'] as String,
    ];
    if (eski.isNotEmpty) await y.sunucuyaKur('', eski);
  }

  Future<void> _terminal() async {
    final y = _y ?? c.yerelCalisma;
    if (y.baglanti != BaglantiDurumu.bagli) {
      return _bildir(tx('Linux çalışmıyor; önce başlat.'));
    }
    if (y.kok == null) await y.yenile();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TerminalSayfasi(calisma: y, cwd: y.kok ?? '~'),
      ),
    );
  }

  Future<void> _geriYukle() => _dene(() async {
    final s = await CihazDosyalari.sec(SecimTuru.dosya);
    final adres = s?.dosyalar.firstOrNull?.kaynak;
    if (adres != null) await m.geriYukle(adres);
  });

  Future<void> _kaldir() async {
    final evet = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Linux kaldırılsın mı?')),
        content: Text(
          tx(
            'Linux ve ajanlar silinir; geri alınamaz. Projelerin ve bu '
            'cihazdaki sohbetlerin önce Belgeler/Atölye klasörüne yedeklenir; '
            'yedeklenemezse hiçbir şey silinmez.',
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
    if (evet == true) await _dene(m.kaldir);
  }

  void _kaldirildi() {
    _y?.removeListener(_yCiz);
    _y = null;
    _boyut = null;
    // Motor ve makine geçişini Calisma yapar; ekran kapalıyken de.
    _bildir(tx('Linux kaldırıldı.'));
    // Bağlı bilgisayar da yoksa ilk kurulum ekranı açılır.
    if (c.makinesiz && mounted) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  Future<void> _kur() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (x) => YerelKurulum(
          calisma: c,
          ekle: true,
          ilk: d.kurulu || d.yarim || d.iss == 'kurulum'
              ? YerelAdim.kurulum
              : c.termuxta
              ? YerelAdim.gecis
              : YerelAdim.secim,
          bitti: () => Navigator.of(x).pop(),
        ),
      ),
    );
    await _yukle();
  }

  /// Linux duruyor; köprü yeniden Termux'takidir.
  Future<void> _termuxaDon() => _dene(() async {
    await m.durdur();
    await c.yerelMotorSec('termux');
    await c.baslat();
    _bildir(tx('Köprü yeniden Termux\'ta.'));
  });

  Future<void> _termuxtan() => _dene(() async {
    if (!await Termux.komutIzniVar() && !await Termux.komutIzniIste()) {
      return _bildir(tx('Termux\'takileri getirmek için istenen izni ver.'));
    }
    await m.termuxtan();
  });

  Future<void> _linuxaGec() => _dene(() async {
    await c.yerelMotorSec('linux');
    await c.baslat();
  });

  // --- görünüm

  static String _zaman(DateTime t) {
    final n = DateTime.now();
    final gun = DateTime(
      n.year,
      n.month,
      n.day,
    ).difference(DateTime(t.year, t.month, t.day)).inDays;
    final dk = '${t.minute}'.padLeft(2, '0');
    final saat = Dil.ingilizce
        ? '${(t.hour + 11) % 12 + 1}:$dk ${t.hour < 12 ? 'am' : 'pm'}'
        : '${'${t.hour}'.padLeft(2, '0')}.$dk';
    final ad = gun <= 0
        ? tx('bugün')
        : gun == 1
        ? tx('dün')
        : kisaTarih(t);
    return '$ad $saat';
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tx('Bu cihazdaki köprü'),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
      ),
      body: ayarSayfasi(context, [
        ayarNotu(
          context,
          tx(
            'Köprü, ajanların çalıştığı yerdir. Bilgisayarlarındaki ve bu '
            'cihazdaki köprü birlikte çalışır; sohbetlerde aralarında geçersin.',
          ),
        ),
        _tailscale(r),
        if (!c.linuxta) _linuxYok(r),
        if (c.linuxta) ..._linux(r),
      ]),
    );
  }

  Icon _s(ColorScheme r, IconData i, {Color? renk}) =>
      Icon(i, size: 21, color: renk ?? r.onSurfaceVariant);

  Widget _noktali(bool acik, Widget? dugme, {bool bekliyor = false}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      AyarNoktasi(acik: acik, bekliyor: bekliyor),
      if (dugme != null) ...[const SizedBox(width: 12), dugme],
    ],
  );

  Widget _tailscale(ColorScheme r) {
    final bagli = _ts?['bagli'] == true;
    return AyarGrubu('Tailscale', [
      AyarSatiri(
        simge: _s(r, Icons.hub_outlined),
        baslik: bagli ? tx('Bağlı') : tx('Giriş yapılmadı'),
        aciklama: tx(
          'Bu cihazı bilgisayarlarına bağlayan güvenli, ücretsiz ağ; her '
          'yerden ulaşırsın',
        ),
        sag: bagli
            ? _noktali(
                true,
                AyarDugmesi(
                  Dil.ingilizce ? tx('Çıkış yap') : 'Çık',
                  _tsMesgul ? null : _tsCik,
                ),
              )
            : AyarDugmesi(tx('Gir'), _tsGir),
      ),
    ]);
  }

  Widget _linuxYok(ColorScheme r) => AyarGrubu('Linux', [
    AyarSatiri(
      simge: _s(r, Icons.tablet_android_rounded),
      baslik: d.kurulu ? tx('Kurulu, kullanılmıyor') : tx('Kurulu değil'),
      aciklama: c.termuxta
          ? tx('Hâlâ Termux kullanılıyor; projelerini buraya geçir')
          : tx('Kurarsan ajanlar bu cihazda da çalışır'),
      sag: d.kurulu
          ? AyarDugmesi(tx('Kullan'), _linuxaGec)
          : AyarDugmesi(c.termuxta ? tx('Geçir') : tx('Kur'), _kur),
    ),
  ]);

  List<Widget> _linux(ColorScheme r) {
    final iss = d.iss;
    final bos = iss == null;
    final kuruluyor = !d.kopruAcik && (iss == 'kurulum' || d.yarim);
    final aracHatasi = d.hataIsi == 'kurulum' && d.hataAdimi == 'arac';
    final guncel = _y?.sunucuKurulum['']?.calisiyor == true;
    final yeni = [
      for (final a in _y?.ajanlar ?? const <Map<String, dynamic>>[])
        if (a['kurulu'] == true && a['yeni_surum'] != null)
          ajanAdi(a['ad'] as String),
    ];
    final b = _boyut;
    String gb(int n) => YerelMotor.boyutYazisi(n);
    final hata = d.hata;
    return [
      AyarGrubu('Linux', [
        AyarSatiri(
          simge: _s(r, Icons.tablet_android_rounded),
          baslik: kuruluyor
              ? tx('Kuruluyor')
              : d.kopruAcik
              ? calisiyorYazisi
              : _baslatiliyor || d.kopru == 'aciliyor'
              ? tx('Açılıyor')
              : tx('Duruyor'),
          aciklama: hata != null && (d.hataIsi == 'kopru' || kuruluyor)
              ? hata
              : tx('Atölye açılınca kendiliğinden başlar'),
          aciklamaRengi: hata != null && (d.hataIsi == 'kopru' || kuruluyor)
              ? r.error
              : null,
          sag: kuruluyor
              ? AyarDugmesi(tx('Aç'), _kur)
              : d.kopruAcik
              ? _noktali(
                  true,
                  AyarDugmesi(tx('Durdur'), bos ? () => _dene(m.durdur) : null),
                )
              : _noktali(
                  false,
                  AyarDugmesi(
                    tx('Başlat'),
                    _baslatiliyor || d.kopru == 'aciliyor' ? null : _baslat,
                  ),
                  bekliyor: _baslatiliyor || d.kopru == 'aciliyor',
                ),
        ),
        AyarSatiri(
          simge: _s(r, Icons.brightness_3_rounded),
          baslik: tx('Ekran kapalıyken sürsün'),
          aciklama: tx('Yalnız bir ajan çalışırken; iş bitince durur'),
          sag: ayarAnahtari(d.ekran, (v) => _dene(() => m.ayar('ekran', v))),
        ),
        AyarSatiri(
          simge: _s(r, Icons.system_update_rounded),
          baslik: tx('Güncellemeler'),
          aciklama: iss == 'guncelleme' || guncel
              ? tx('Güncelleniyor…')
              : hata != null && d.hataIsi == 'guncelleme'
              ? hata
              : yeni.isNotEmpty
              ? tx('Yeni sürüm var: {l}', {'l': yeni.join(', ')})
              : d.denetim == null
              ? tx('Linux ve ajanları birlikte günceller')
              : tx('Linux ve ajanlar güncel'),
          aciklamaRengi: hata != null && d.hataIsi == 'guncelleme'
              ? r.error
              : null,
          sag: AyarDugmesi(
            tx('Denetle'),
            bos && !guncel && d.kurulu ? () => _dene(m.guncelle) : null,
          ),
        ),
        AyarSatiri(
          simge: _s(r, Icons.terminal_rounded),
          baslik: tx('Terminal'),
          aciklama: tx('Linux komut satırını aç'),
          sag: ayarOku,
          dokun: _terminal,
        ),
        AyarSatiri(
          simge: _s(r, Icons.handyman_outlined),
          baslik: tx('Geliştirme araçları'),
          aciklama: iss == 'kurulum' && d.kopruAcik
              ? tx('Kuruluyor: {l}', {
                  'l': aracAdlari([?d.kurulanAlan]),
                })
              : aracHatasi
              ? hata
              : d.kuruluAlanlar.isEmpty
              ? tx('Web, Python, Java, Go, veritabanı ve ötekiler')
              : tx('Kurulu: {l}', {'l': aracAdlari(d.kuruluAlanlar)}),
          aciklamaRengi: aracHatasi && bos ? r.error : null,
          sag: AyarDugmesi(tx('Ekle'), bos && d.kopruAcik ? _aracEkle : null),
        ),
        if (_termuxVar &&
            d.tasima == 'oldu' &&
            d.tasimaEksik.isEmpty &&
            iss != 'tasima')
          AyarSatiri(
            simge: _s(r, Icons.delete_sweep_outlined),
            baslik: tx('Termux\'u kaldırabilirsin'),
            aciklama: tx(
              'Projelerin ve sohbetlerin artık burada. Önce bir bak, sonra '
              'açılan sayfada Kaldır\'a dokun',
            ),
            sag: AyarDugmesi(tx('Aç'), Termux.termuxAyarlariniAc),
          )
        else if (_termuxVar) ...[
          AyarSatiri(
            simge: _s(r, Icons.move_down_rounded),
            baslik: tx('Termux\'takileri getir'),
            aciklama: iss == 'tasima'
                ? [tx('Getiriliyor…'), ?d.ayrinti].join(' ')
                : d.tasima == 'hata'
                ? d.tasimaHatasi ?? tx('Getirilemedi.')
                : d.tasimaEksik.isNotEmpty
                ? tx(
                    'Ötekiler geldi; {n} dosya Termux\'ta okunamadı: {l}. '
                    'Termux\'u kaldırmadan önce bunlara bak ya da yeniden getir',
                    {
                      'n': d.tasimaEksik.length,
                      'l': d.tasimaEksik.take(3).join(', '),
                    },
                  )
                : tx(
                    'Projeler, sohbetler ve ajan girişleri; Termux\'takiler '
                    'silinmez',
                  ),
            aciklamaRengi:
                iss != 'tasima' &&
                    (d.tasima == 'hata' || d.tasimaEksik.isNotEmpty)
                ? r.error
                : null,
            sag: AyarDugmesi(tx('Getir'), bos ? _termuxtan : null),
          ),
          AyarSatiri(
            simge: _s(r, Icons.undo_rounded),
            baslik: tx('Termux\'taki köprüye dön'),
            aciklama: tx('Bu Linux silinmez; istediğinde yine geçersin'),
            sag: ayarOku,
            dokun: bos ? _termuxaDon : null,
          ),
        ],
      ]),
      AyarGrubu(tx('Projelerin ve sohbetlerin yedeği'), [
        AyarSatiri(
          simge: _s(r, Icons.save_outlined),
          baslik: tx('Her gün yedekle'),
          aciklama: d.yedekHatasi != null
              ? tx('Son yedek alınamadı: {e}', {'e': d.yedekHatasi})
              : d.sonYedek == null
              ? tx('Henüz yedek yok')
              : tx('Son yedek: {z} · {b}', {
                  'z': _zaman(d.sonYedek!),
                  'b': gb(d.sonYedekBoyu),
                }),
          aciklamaRengi: d.yedekHatasi != null ? r.error : null,
          sag: ayarAnahtari(d.yedek, (v) => _dene(() => m.ayar('yedek', v))),
        ),
        AyarSatiri(
          simge: _s(r, Icons.folder_outlined),
          baslik: tx('Yedeğin yeri'),
          aciklama: tx('Belgeler/Atölye'),
          sag: AyarDugmesi(
            iss == 'yedek' ? tx('Yedekleniyor…') : tx('Şimdi yedekle'),
            bos && d.kurulu ? () => _dene(m.yedekle) : null,
          ),
        ),
        AyarSatiri(
          simge: _s(r, Icons.restore_rounded),
          baslik: tx('Yedekten geri yükle'),
          aciklama: iss == 'geri'
              ? tx('Geri yükleniyor…')
              : d.hataIsi == 'geri'
              ? hata
              : null,
          aciklamaRengi: iss != 'geri' && d.hataIsi == 'geri' ? r.error : null,
          sag: ayarOku,
          dokun: bos && d.kurulu ? _geriYukle : null,
        ),
      ]),
      ayarNotu(
        context,
        tx(
          'Linux, projeler ve sohbetler Atölye\'nin içinde durur: uygulama silinirse '
          'onlar da silinir, yedek kalır.',
        ),
      ),
      AyarGrubu(tx('Depolama'), [
        AyarSatiri(
          simge: _s(r, Icons.pie_chart_outline_rounded),
          baslik: b == null
              ? tx('Hesaplanıyor…')
              : tx('{b} kullanılıyor', {
                  'b': gb(b.linux + b.ajanlar + b.projeler),
                }),
          aciklama: b == null
              ? null
              : tx('Linux {a} · ajanlar {b} · projeler {c}', {
                  'a': gb(b.linux),
                  'b': gb(b.ajanlar),
                  'c': gb(b.projeler),
                }),
        ),
        AyarSatiri(
          simge: _s(r, Icons.delete_outline_rounded, renk: r.error),
          baslik: tx('Linux\'u kaldır'),
          aciklama: iss == 'silme'
              ? tx('Kaldırılıyor…')
              : d.hataIsi == 'silme'
              ? hata
              : tx(
                  'Önce projelerin ve sohbetlerin yedeklenir; bilgisayarların etkilenmez',
                ),
          aciklamaRengi: iss != 'silme' && d.hataIsi == 'silme'
              ? r.error
              : null,
          sag: ayarOku,
          dokun: bos ? _kaldir : null,
        ),
      ]),
    ];
  }
}
