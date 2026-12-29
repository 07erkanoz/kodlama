import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/aktarim.dart';
import '../model/calisma.dart';
import '../servis/cihaz_dosyasi.dart';
import '../servis/dosya_disari.dart';
import '../servis/indirme.dart';
import '../servis/indirme_iptali.dart';
import '../servis/kopru_istemci.dart';
import '../servis/paylasim.dart';
import 'dosyalar_parcalari.dart';
import 'onizleme.dart';

/// Dosyalar sayfasının açılabileceği bir makine var mı.
bool dosyalarVar(Calisma c) => c.yetenekliMakineler('dosyalar').isNotEmpty;

/// [makine] verilmezse en son bakılan, o yoksa etkin makine. [gelen]: başka
/// uygulamadan paylaşılanlar; açılan sayfada nereye konacağı seçilir.
Future<void> dosyalariAc(
  BuildContext context,
  Calisma c, {
  String? makine,
  Paylasim? gelen,
}) => Navigator.of(context).push(
  MaterialPageRoute(
    settings: const RouteSettings(name: 'dosyalar'),
    builder: (_) => DosyalarSayfasi(calisma: c, makine: makine, gelen: gelen),
  ),
);

typedef _Yer = ({String tur, String ad, String yol});
typedef _Disk = ({String tur, String ad, String yol, int bos});

/// Taşınacak, kopyalanacak ya da telefondan gelecek ögeler; hedef seçiliyor.
typedef _Tasinan = ({String is_, List<String> yollar, Paylasim? gelen});

/// Bağlı bilgisayarın dosya yöneticisi: gezme, gönderme, alma, taşıma, silme.
class DosyalarSayfasi extends StatefulWidget {
  const DosyalarSayfasi({
    super.key,
    required this.calisma,
    this.makine,
    this.gelen,
    this.iste,
  });
  final Calisma calisma;
  final String? makine;
  final Paylasim? gelen;

  /// Testler köprüsüz çizsin.
  @visibleForTesting
  final Future<Map<String, dynamic>> Function(
    String op,
    Map<String, dynamic> arg,
  )?
  iste;

  @override
  State<DosyalarSayfasi> createState() => DosyalarSayfasiState();
}

class DosyalarSayfasiState extends State<DosyalarSayfasi>
    with WidgetsBindingObserver {
  Calisma get c => widget.calisma;
  Aktarimlar get aktarimlar => c.aktarimlar;

  /// Uygulama açık kaldıkça son bakılan yer hatırlanır.
  static String? _sonMakine;
  static final _sonYer = <String, String>{};

  @visibleForTesting
  static void unut() {
    _sonMakine = null;
    _sonYer.clear();
  }

  /// Çöp kutusunun yol yerine geçen adı.
  static const _cop = ':cop';

  late String _makine;
  String? _yol;
  String _ev = '', _indirilenler = '';
  List<_Yer> _yerler = const [];
  List<_Disk> _diskler = const [];
  List<UzakOge>? _ogeler;
  int _toplam = 0;
  String? _hata;
  bool _bekliyor = false;
  int _istekNo = 0;
  final _gecmis = <String>[];
  final _kayma = ScrollController();

  final _secili = <String>{};
  _Tasinan? _tasinan;

  bool _araniyor = false, _aramaEksik = false, _aramaBekliyor = false;
  final _aranan = TextEditingController();
  Timer? _aramaSayaci;
  List<UzakOge>? _bulunan;

  /// Bilgisayarın içinde süren taşıma ya da kopyalama.
  ({String id, String makine, bool tasi, double? oran})? _is;

  /// Açılmak ya da paylaşılmak için inen dosya.
  Indirme? _acilan;
  bool _uzerinde = false;

  StreamSubscription? _abone;
  Aktarim? _sonBiten;
  Timer? _bitenSayaci;

  bool get _yerelMasaustu => !telefonda && _makine == 'yerel';
  bool get _copte => _yol == _cop;
  List<UzakOge> get _gorunen =>
      (_araniyor ? _bulunan : _ogeler) ?? const <UzakOge>[];
  List<UzakOge> get _secilenler => [
    for (final o in _gorunen)
      if (_secili.contains(_kimlik(o))) o,
  ];
  static String _kimlik(UzakOge o) => o.kimlik ?? o.yol;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final olan = [for (final m in c.yetenekliMakineler('dosyalar')) m.$1];
    final istenen = widget.makine ?? _sonMakine;
    _makine = istenen != null && (olan.contains(istenen) || olan.isEmpty)
        ? istenen
        // Telefonun kendi köprüsünden önce bilgisayarlar.
        : olan.where((m) => m != 'yerel').firstOrNull ??
              olan.firstOrNull ??
              c.etkinMakine;
    if (widget.gelen case final g?) {
      _tasinan = (is_: 'gonder', yollar: const [], gelen: g);
    }
    _abone = aktarimlar.sonlanan.listen(_aktarimBitti);
    _oncekiBirakilan = Paylasim.birakilanlar;
    Paylasim.birakilanlar = _birakilanlar;
    Paylasim.birakmaHedefi = _birakmaHedefi;
    Paylasim.uzerinde = (v) => mounted ? setState(() => _uzerinde = v) : null;
    unawaited(_makineyeGec(_makine));
  }

  void Function(Paylasim)? _oncekiBirakilan;

  /// Bırakıldığı an açık olan klasör: dosyalara bakılırken gezilse de oraya.
  void Function(Paylasim) _birakmaHedefi() {
    final makine = _makine;
    final hedef = _copte || _yol == null ? _indirilenler : _yol!;
    return (p) => _birakilaniGonder(p, makine, hedef);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Paylasim.birakilanlar == _birakilanlar) {
      Paylasim.birakilanlar = _oncekiBirakilan;
      Paylasim.birakmaHedefi = null;
      Paylasim.uzerinde = null;
    }
    _abone?.cancel();
    _bitenSayaci?.cancel();
    _aramaSayaci?.cancel();
    _aranan.dispose();
    _kayma.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_yukle(sessiz: true));
  }

  Future<Map<String, dynamic>> _iste(
    String op, [
    Map<String, dynamic> arg = const {},
    String? makine,
  ]) =>
      widget.iste?.call('dosyalar_$op', arg) ??
      c.makineIste(makine ?? _makine, 'dosyalar_$op', arg);

  void _soyle(String m, {SnackBarAction? eylem}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(m),
          action: eylem,
          persist: false,
          duration: Duration(seconds: eylem == null ? 3 : 7),
        ),
      );
  }

  /// Hatayı gösterir; olduysa sonucu döner.
  Future<T?> _dene<T>(Future<T> Function() yap) async {
    try {
      return await yap();
    } catch (e) {
      _soyle('$e');
      return null;
    }
  }

  // --- gezme

  Future<void> _makineyeGec(String id) async {
    setState(() {
      _makine = _sonMakine = id;
      _yol = null;
      _ogeler = null;
      _hata = null;
      _yerler = const [];
      _diskler = const [];
      _gecmis.clear();
      _secili.clear();
      _aramayiKapat();
      // Seçilenler önceki bilgisayarda: orada kalır.
      if (_tasinan?.gelen == null) _tasinan = null;
    });
    final no = ++_istekNo;
    try {
      final r = await _iste('yerler');
      if (!mounted || no != _istekNo) return;
      setState(() => _yerleriAl(r));
      await _git(_sonYer[id] ?? _indirilenler, gecmise: false);
    } catch (e) {
      if (mounted && no == _istekNo) setState(() => _hata = '$e');
    }
  }

  void _yerleriAl(Map<String, dynamic> r) {
    _ev = r['ev'] as String;
    _indirilenler = r['indirilenler'] as String;
    _yerler = [
      for (final y in (r['yerler'] as List).cast<Map>())
        (
          tur: y['tur'] as String,
          ad: tx(y['ad'] as String),
          yol: y['tur'] == 'cop' ? _cop : y['yol'] as String,
        ),
    ];
    _diskler = [
      for (final d in (r['diskler'] as List).cast<Map>())
        (
          tur: d['tur'] as String,
          ad: tx(d['ad'] as String),
          yol: d['yol'] as String,
          bos: (d['bos'] as num).toInt(),
        ),
    ];
  }

  Future<void> _git(String yol, {bool gecmise = true}) async {
    if (yol == _yol && !_araniyor) return _yukle();
    setState(() {
      if (gecmise && _yol != null && _yol != yol) _gecmis.add(_yol!);
      _yol = yol;
      _ogeler = null;
      _hata = null;
      _secili.clear();
      _aramayiKapat();
    });
    if (_kayma.hasClients) _kayma.jumpTo(0);
    await _yukle();
  }

  Future<void> _yukle({bool sessiz = false}) async {
    final yol = _yol;
    if (yol == null) {
      if (!sessiz) await _makineyeGec(_makine);
      return;
    }
    final no = ++_istekNo;
    if (!sessiz) setState(() => _bekliyor = true);
    try {
      final r = yol == _cop
          ? await _iste('cop')
          : await _iste('listele', {
              'yol': yol,
              'sirala': c.ayarlar.dosyaSirala,
              'gizliler': c.ayarlar.dosyaGizliler,
            });
      if (!mounted || no != _istekNo) return;
      setState(() {
        final gercek = r['yol'] as String? ?? yol;
        _yol = gercek;
        if (gercek != _cop) _sonYer[_makine] = gercek;
        _ogeler = [
          for (final d in (r['ogeler'] as List).cast<Map>()) UzakOge(d, gercek),
        ];
        _toplam = (r['toplam'] as num?)?.toInt() ?? _ogeler!.length;
        if (!_araniyor) {
          final var_ = {for (final o in _ogeler!) _kimlik(o)};
          _secili.removeWhere((x) => !var_.contains(x));
        }
        _hata = null;
        _bekliyor = false;
      });
    } catch (e) {
      if (!mounted || no != _istekNo) return;
      // Son bakılan klasör artık yok: İndirilenler'e dön.
      if (_ogeler == null &&
          yol != _indirilenler &&
          _gecmis.isEmpty &&
          _sonYer.remove(_makine) != null) {
        return _git(_indirilenler, gecmise: false);
      }
      setState(() {
        _bekliyor = false;
        if (_ogeler == null) _hata = '$e';
      });
      if (_ogeler != null && !sessiz) _soyle('$e');
    }
  }

  Future<void> _yenile() async {
    final r = await _dene(() => _iste('yerler'));
    if (r != null && mounted) setState(() => _yerleriAl(r));
    await _yukle();
  }

  /// Telefonun geri hareketi: seçim, arama, önceki klasör, sonra çıkış.
  void _geri() {
    if (_secili.isNotEmpty) {
      setState(_secili.clear);
    } else if (_araniyor) {
      setState(_aramayiKapat);
    } else if (_gecmis.isNotEmpty) {
      final y = _gecmis.removeLast();
      unawaited(_git(y, gecmise: false));
    } else if (_tasinan != null && widget.gelen == null) {
      setState(() => _tasinan = null);
    }
  }

  bool get _cikilir =>
      _secili.isEmpty &&
      !_araniyor &&
      _gecmis.isEmpty &&
      (_tasinan == null || widget.gelen != null);

  // --- arama

  void _aramayiKapat() {
    _araniyor = _aramaBekliyor = _aramaEksik = false;
    _aranan.clear();
    _bulunan = null;
    _aramaSayaci?.cancel();
    _secili.clear();
  }

  void _aramaDegisti(String s) {
    _aramaSayaci?.cancel();
    _aramaSayaci = Timer(const Duration(milliseconds: 350), () => _ara());
  }

  Future<void> _ara({String? nerede}) async {
    final s = _aranan.text.trim();
    if (s.isEmpty) return setState(() => _bulunan = null);
    setState(() => _aramaBekliyor = true);
    try {
      final r = await _iste('ara', {
        'yol': nerede ?? (_copte ? _ev : _yol),
        'sorgu': s,
        'gizliler': c.ayarlar.dosyaGizliler,
      });
      if (!mounted || !_araniyor || s != _aranan.text.trim()) return;
      setState(() {
        _bulunan = [
          for (final d in (r['ogeler'] as List).cast<Map>()) UzakOge(d, ''),
        ];
        _aramaEksik = r['eksik'] == true;
        _aramaBekliyor = false;
        _secili.clear();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _aramaBekliyor = false);
      _soyle('$e');
    }
  }

  // --- açma

  DosyaAdresi _adres(String yol) =>
      () => aktarimlar.adres(_makine, yol);

  Uri? _kucukAdres(String yol, int en) {
    final i = c.makineIstemcisi(_makine);
    return i == null || i.durum.value != BaglantiDurumu.bagli
        ? null
        : i.kucukAdresi(yol, en);
  }

  void _sec(UzakOge o) {
    // Alttaki bildirim seçim düğmelerini örtmesin.
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    setState(() {
      final k = _kimlik(o);
      if (!_secili.remove(k)) _secili.add(k);
    });
  }

  Future<void> _dokun(UzakOge o) async {
    if (_secili.isNotEmpty) return _sec(o);
    if (_copte) return _sec(o);
    if (o.klasor) return _git(o.yol);
    if (_tasinan != null) return;
    if (_yerelMasaustu) {
      await _dene(() => launchUrl(Uri.file(o.yol)));
      return;
    }
    final resim = resimMi(o.ad);
    if (uzakOnizlenir(o.ad)) {
      final l = resim
          ? [
              for (final x in _gorunen)
                if (!x.klasor && resimMi(x.ad)) x,
            ]
          : [o];
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DosyaGorunumu(
            ogeler: l,
            ilk: l.indexOf(o),
            makine: _makine,
            adres: _adres,
            al: (x) => _al([x]),
            paylas: telefonda ? (x) => _paylas([x]) : null,
          ),
        ),
      );
      return;
    }
    await _inipYap(
      [o],
      (_) => baskaUygulamadaAc(
        _adres(o.yol),
        o.ad,
        anahtar: o.anahtar(_makine),
        boyut: o.boyut,
      ),
    );
  }

  /// Dosyaları önbelleğe indirir (altta ilerlemesi görünür), sonra [yap].
  Future<void> _inipYap(
    List<UzakOge> l,
    Future<void> Function(List<String> yollar) yap,
  ) async {
    _acilan?.durdur();
    try {
      final yollar = <String>[];
      for (final o in l) {
        final i = Indirmeler.al(o.anahtar(_makine), o.ad, boyut: o.boyut);
        setState(() => _acilan = i);
        yollar.add(await Indirmeler.indir(i, _adres(o.yol)));
        if (!mounted || _acilan != i) return;
      }
      setState(() => _acilan = null);
      await yap(yollar);
    } on IndirmeIptal {
      // kullanıcı vazgeçti
    } catch (e) {
      _soyle(tx('Açılamadı: {e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _acilan = null);
    }
  }

  // --- gönderme ve alma

  Future<void> _gonder() async {
    final tur = !telefonda
        ? SecimTuru.dosya
        : await showModalBottomSheet<SecimTuru>(
            context: context,
            showDragHandle: true,
            builder: (context) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (t, simge, ad) in [
                    (
                      SecimTuru.medya,
                      Icons.photo_library_outlined,
                      tx('Fotoğraf ve video'),
                    ),
                    (
                      SecimTuru.dosya,
                      Icons.insert_drive_file_outlined,
                      tx('Dosya'),
                    ),
                    (SecimTuru.klasor, Icons.folder_outlined, tx('Klasör')),
                  ])
                    ListTile(
                      leading: Icon(simge),
                      title: Text(ad),
                      onTap: () => Navigator.pop(context, t),
                    ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          );
    // Seçici açıkken başka klasöre geçilemez; yine de o anki klasör saklanır.
    final hedef = _yol, makine = _makine;
    if (tur == null || hedef == null) return;
    final s = await _dene(() => CihazDosyalari.sec(tur));
    if (s != null) await _yolla(makine, hedef, s);
  }

  Future<void> _yolla(String makine, String hedef, Secilenler s) async {
    await _dene(() => aktarimlar.gonder(makine, c.makineAdi(makine), hedef, s));
    if (s.klasor != null && mounted) unawaited(_yukle(sessiz: true));
  }

  /// Sayfanın üstüne bırakılanlar açık klasöre gider.
  void _birakilanlar(Paylasim p) => _birakmaHedefi()(p);

  Future<void> _birakilaniGonder(
    Paylasim p,
    String makine,
    String hedef,
  ) async {
    await _dene(
      () => aktarimlar.paylasilaniGonder(makine, c.makineAdi(makine), hedef, p),
    );
    if (mounted) unawaited(_yukle(sessiz: true));
  }

  Future<void> _al(List<UzakOge> l) async {
    final eksik = await _dene(
      () => aktarimlar.al(_makine, c.makineAdi(_makine), [
        for (final o in l)
          (yol: o.yol, ad: o.ad, klasor: o.klasor, boyut: o.boyut),
      ]),
    );
    if (!mounted || eksik == null) return;
    setState(_secili.clear);
    if (eksik) {
      _soyle(tx('Klasörde çok fazla dosya var; ilk 20.000 dosya alınıyor.'));
    }
  }

  Future<void> _paylas(List<UzakOge> l) async {
    setState(_secili.clear);
    await _inipYap(
      l,
      (yollar) => SharePlus.instance.share(
        ShareParams(files: [for (final y in yollar) XFile(y)]),
      ),
    );
  }

  void _aktarimBitti(Aktarim a) {
    if (!mounted) return;
    if (a.gonder && a.makine == _makine) unawaited(_yukle(sessiz: true));
    _bitenSayaci?.cancel();
    setState(() => _sonBiten = a);
    _bitenSayaci = Timer(const Duration(seconds: 12), () {
      if (mounted) setState(() => _sonBiten = null);
    });
  }

  // --- düzenleme

  Future<String?> _adSor(String baslik, String dugme, [String ilk = '']) async {
    final k = TextEditingController(text: ilk);
    // Uzantı seçilmesin: yalnız ad değişsin.
    final n = ilk.lastIndexOf('.');
    k.selection = TextSelection(
      baseOffset: 0,
      extentOffset: n > 0 ? n : ilk.length,
    );
    final r = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(baslik),
        content: TextField(
          controller: k,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, k.text),
            child: Text(dugme),
          ),
        ],
      ),
    );
    // Kapanma animasyonu bitmeden atılırsa alan hata verir.
    Future<void>.delayed(const Duration(seconds: 1), k.dispose);
    return r?.trim().isEmpty ?? true ? null : r!.trim();
  }

  Future<void> _yeniKlasor() async {
    final ad = await _adSor(tx('Yeni klasör'), tx('Oluştur'));
    if (ad == null) return;
    final r = await _dene(() => _iste('klasor', {'yol': _yol, 'ad': ad}));
    if (r != null) await _yukle(sessiz: true);
  }

  Future<void> _adlandir(UzakOge o) async {
    final ad = await _adSor(tx('Adını değiştir'), tx('Değiştir'), o.ad);
    if (ad == null || ad == o.ad) return;
    final r = await _dene(() => _iste('adlandir', {'yol': o.yol, 'ad': ad}));
    if (r == null || !mounted) return;
    setState(_secili.clear);
    await (_araniyor ? _ara() : _yukle(sessiz: true));
  }

  /// [makine]: onay sorulurken başka bilgisayara geçilse de ilk istenen.
  Future<void> _sil(
    List<UzakOge> l, {
    bool kalici = false,
    String? makine,
  }) async {
    makine ??= _makine;
    final Map<String, dynamic> r;
    try {
      r = await _iste('sil', {
        'yollar': [for (final o in l) o.yol],
        if (kalici) 'kalici': true,
      }, makine);
    } catch (e) {
      _soyle('$e');
      return _yukle(sessiz: true);
    }
    if (!mounted) return;
    final copsuz = {...(r['copsuz'] as List? ?? const []).cast<String>()};
    if (r['hata'] == null) {
      setState(() {
        final giden = {for (final o in l) o.yol}..removeAll(copsuz);
        _bulunan?.removeWhere((o) => giden.contains(o.yol));
        _secili.clear();
      });
    }
    if (copsuz.isNotEmpty) {
      if (await _sor(
        tx('Kalıcı olarak silinsin mi?'),
        tx('Bu diskin çöp kutusu yok: {n} öge silinirse geri alınamaz.', {
          'n': copsuz.length,
        }),
        tx('Kalıcı sil'),
      )) {
        return _sil(
          [
            for (final o in l)
              if (copsuz.contains(o.yol)) o,
          ],
          kalici: true,
          makine: makine,
        );
      }
      if (!mounted || copsuz.length == l.length) return;
    }
    final cop = r['cop'] as List? ?? const [];
    final n = (r['silinen'] as num? ?? l.length).toInt();
    _soyle(
      r['hata'] as String? ??
          (kalici
              ? tx('{n} öge silindi', {'n': n})
              : tx('{n} öge çöp kutusuna atıldı', {'n': n})),
      eylem: cop.isEmpty
          ? null
          : SnackBarAction(
              label: tx('Geri al'),
              onPressed: () async {
                await _dene(
                  () => _iste('cop_geri', {'kimlikler': cop}, makine),
                );
                if (mounted) await _yukle(sessiz: true);
              },
            ),
    );
    await _yukle(sessiz: true);
  }

  Future<bool> _sor(String baslik, String metin, String dugme) async =>
      mounted &&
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
                  child: Text(dugme),
                ),
              ],
            ),
          ) ==
          true;

  Future<void> _copGeri(List<UzakOge> l) async {
    final r = await _dene(
      () => _iste('cop_geri', {
        'kimlikler': [for (final o in l) o.kimlik],
      }),
    );
    if (r == null || !mounted) return;
    setState(_secili.clear);
    _soyle(tx('{n} öge eski yerine kondu', {'n': l.length}));
    await _yukle(sessiz: true);
  }

  Future<void> _copSil(List<UzakOge>? l) async {
    final n = l?.length ?? _toplam;
    if (n == 0 ||
        !await _sor(
          l == null
              ? tx('Çöp kutusu boşaltılsın mı?')
              : tx('Kalıcı olarak silinsin mi?'),
          tx('{n} öge bilgisayardan silinir, geri alınamaz.', {'n': n}),
          l == null ? tx('Boşalt') : tx('Kalıcı sil'),
        )) {
      return;
    }
    final r = await _dene(
      () => _iste(
        'cop_sil',
        l == null
            ? {'hepsi': true}
            : {
                'kimlikler': [for (final o in l) o.kimlik],
              },
      ),
    );
    if (!mounted) return;
    if (r?['hata'] case final String h) _soyle(h);
    setState(_secili.clear);
    await _yukle(sessiz: true);
  }

  void _tasimayaBasla(bool tasi) => setState(() {
    _tasinan = (
      is_: tasi ? 'tasi' : 'kopyala',
      yollar: [for (final o in _secilenler) o.yol],
      gelen: null,
    );
    _secili.clear();
    if (_araniyor) _aramayiKapat();
  });

  Future<void> _buraya() async {
    final t = _tasinan!, hedef = _yol!;
    if (t.is_ == 'gonder') {
      setState(() => _tasinan = null);
      await _dene(
        () => aktarimlar.paylasilaniGonder(
          _makine,
          c.makineAdi(_makine),
          hedef,
          t.gelen!,
        ),
      );
      return;
    }
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final makine = _makine;
    final tasi = t.is_ == 'tasi';
    try {
      var r = await _iste('is', {
        'id': id,
        'tur': t.is_,
        'yollar': t.yollar,
        'hedef': hedef,
      }, makine);
      if (mounted) setState(() => _tasinan = null);
      while (r['bitti'] != true) {
        if (!mounted) return; // iş bilgisayarda sürer
        final top = (r['toplam'] as num).toInt();
        setState(
          () => _is = (
            id: id,
            makine: makine,
            tasi: tasi,
            oran: top > 0 ? (r['yapilan'] as num) / top : null,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        try {
          r = await _iste('is', {'id': id}, makine);
        } on KopruHatasi catch (e) {
          if (!e.ulasmadi) rethrow; // bağlantı koptu: iş sürüyor, yine sor
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
      if (r['durduruldu'] == true) {
        _soyle(tx('Durduruldu'));
      } else if (r['hata'] != null) {
        _soyle('${r['hata']}');
      } else {
        final n = (r['yollar'] as List).length;
        _soyle(
          [
            tasi
                ? tx('{n} öge taşındı', {'n': n})
                : tx('{n} öge kopyalandı', {'n': n}),
            if ((r['korunan'] as num? ?? 0) > 0)
              tx('anahtar klasörleri alınmadı'),
            if ((r['kalan'] as num? ?? 0) > 0)
              tx('taşınırken değişenler eski yerinde kaldı'),
          ].join(' · '),
        );
      }
    } catch (e) {
      _soyle('$e');
    }
    if (!mounted) return;
    setState(() => _is = null);
    await _yukle(sessiz: true);
  }

  // --- çizim

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return PopScope(
      canPop: _cikilir,
      onPopInvokedWithResult: (oldu, _) {
        if (!oldu) _geri();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_secili.isNotEmpty || _araniyor || _tasinan != null) _geri();
          },
          const SingleActivator(LogicalKeyboardKey.f5): _yenile,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
              setState(() => _araniyor = true),
          if (_secili.isNotEmpty && !_araniyor && !_copte)
            const SingleActivator(LogicalKeyboardKey.delete): () =>
                _sil(_secilenler),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: SafeArea(
              child: ListenableBuilder(
                listenable: c,
                builder: (context, _) => LayoutBuilder(
                  builder: (context, k) => Stack(
                    children: [
                      k.maxWidth >= 700 ? _genis(r) : _dar(r),
                      if (_uzerinde)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Container(
                              margin: const EdgeInsets.all(8),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: r.primaryContainer.withValues(alpha: .8),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: r.primary, width: 2),
                              ),
                              child: Text(
                                tx('Bırak, buraya gönderilsin'),
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: r.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _dar(ColorScheme r) => Column(
    children: [
      if (_secili.isNotEmpty)
        _secimCubugu(r)
      else if (_araniyor)
        _aramaCubugu(r)
      else
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
          child: Row(
            children: [
              _cikis(),
              Text(
                tx('Dosyalar'),
                style: Theme.of(context).appBarTheme.titleTextStyle,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _makineSecici(r),
                ),
              ),
              _araDugmesi(),
              _menu(),
            ],
          ),
        ),
      Divider(height: 1, color: r.outlineVariant),
      if (!_araniyor) ...[
        SizedBox(
          height: 54,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            children: [
              for (final y in _darYerler)
                _cip(r, _yerSimgesi(y.tur), y.ad, y.yol),
            ],
          ),
        ),
        _yolSatiri(r, 0),
      ],
      Expanded(child: _icerik(r, false)),
      _altCubuklar(r, false),
    ],
  );

  Widget _genis(ColorScheme r) => Row(
    children: [
      SizedBox(
        width: 250,
        child: Material(
          color: r.surfaceContainerLow,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
                child: Row(
                  children: [
                    _cikis(),
                    Text(
                      tx('Dosyalar'),
                      style: Theme.of(context).appBarTheme.titleTextStyle,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _makineSecici(r),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 8),
                  children: [
                    if (_yerler.isNotEmpty) _baslik(r, tx('Yerler')),
                    for (final y in _yerler)
                      _yerSatiri(r, _yerSimgesi(y.tur), y.ad, y.yol),
                    if (_diskler.isNotEmpty) _baslik(r, tx('Diskler')),
                    for (final d in _diskler)
                      _yerSatiri(
                        r,
                        _yerSimgesi(d.tur),
                        d.ad,
                        d.yol,
                        ek: tx('{b} boş', {'b': dosyaBoyutu(d.bos)}),
                      ),
                  ],
                ),
              ),
              _panelAktarimlari(r),
            ],
          ),
        ),
      ),
      VerticalDivider(width: 1, color: r.outlineVariant),
      Expanded(
        child: Column(
          children: [
            if (_secili.isNotEmpty)
              _secimCubugu(r)
            else if (_araniyor)
              _aramaCubugu(r),
            _yolSatiri(r, 4),
            Expanded(child: _icerik(r, true)),
            _altCubuklar(r, true),
          ],
        ),
      ),
    ],
  );

  Widget _cikis() => IconButton(
    tooltip: tx('Kapat'),
    onPressed: () => Navigator.of(context).pop(),
    icon: const Icon(Icons.arrow_back),
  );

  Widget _araDugmesi() => IconButton(
    tooltip: tx('Ara'),
    onPressed: _yol == null ? null : () => setState(() => _araniyor = true),
    icon: const Icon(Icons.search),
  );

  /// Dar ekranda yerler ve diskler tek sırada; en çok kullanılan başta.
  List<({String tur, String ad, String yol})> get _darYerler => [
    for (final y in _yerler)
      if (y.tur != 'ev' && y.tur != 'cop') y,
    for (final y in _yerler)
      if (y.tur == 'ev') y,
    for (final d in _diskler) (tur: d.tur, ad: d.ad, yol: d.yol),
    for (final y in _yerler)
      if (y.tur == 'cop') y,
  ];

  static IconData _yerSimgesi(String tur) => switch (tur) {
    'ev' => Icons.home_outlined,
    'indirilenler' => Icons.download_outlined,
    'masaustu' => Icons.desktop_windows_outlined,
    'belgeler' => Icons.description_outlined,
    'resimler' => Icons.image_outlined,
    'projeler' => Icons.code,
    'cop' => Icons.delete_outline,
    'usb' => Icons.usb,
    'ag' => Icons.lan_outlined,
    'telefon' => Icons.smartphone,
    _ => Icons.storage,
  };

  /// Açık klasörün içinde bulunduğu en yakın yer ya da disk.
  String? get _seciliYer {
    final y = _yol;
    if (y == null || _araniyor) return null;
    String? en;
    for (final p in [
      for (final x in _yerler) x.yol,
      for (final d in _diskler) d.yol,
    ]) {
      if (_icinde(y, p) && p.length > (en?.length ?? -1)) en = p;
    }
    return en;
  }

  static bool _icinde(String yol, String kok) =>
      yol == kok ||
      yol.startsWith(
        kok.endsWith(yolAyraci(kok)) ? kok : '$kok${yolAyraci(kok)}',
      );

  Widget _makineSecici(ColorScheme r) {
    final olan = {for (final m in c.yetenekliMakineler('dosyalar')) m.$1};
    final bagli = olan.contains(_makine) || widget.iste != null;
    return PopupMenuButton<String>(
      tooltip: tx('Bilgisayar seç'),
      position: PopupMenuPosition.under,
      onSelected: (m) => m == _makine ? null : _makineyeGec(m),
      itemBuilder: (_) => [
        for (final m in c.makineListesi)
          PopupMenuItem(
            value: m.$1,
            enabled: olan.contains(m.$1),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _nokta(olan.contains(m.$1) ? r.tertiary : r.outline),
                const SizedBox(width: 10),
                Text(m.$2),
                if (!olan.contains(m.$1)) ...[
                  const SizedBox(width: 10),
                  Text(
                    c.makineIstemcisi(m.$1)?.durum.value == BaglantiDurumu.bagli
                        ? tx('köprüsü eski')
                        : tx('bağlı değil'),
                    style: TextStyle(fontSize: 12, color: r.outline),
                  ),
                ],
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        decoration: BoxDecoration(
          color: r.surfaceContainer,
          border: Border.all(color: r.outlineVariant),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _nokta(bagli ? r.tertiary : r.outline),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                c.makineAdi(_makine),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: r.onSurface,
                ),
              ),
            ),
            Icon(Icons.expand_more, size: 18, color: r.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  static Widget _nokta(Color renk) => Container(
    width: 7,
    height: 7,
    decoration: BoxDecoration(color: renk, shape: BoxShape.circle),
  );

  Widget _menu() => PopupMenuButton<String>(
    tooltip: tx('Diğer'),
    icon: const Icon(Icons.more_vert),
    iconColor:
        Theme.of(context).appBarTheme.iconTheme?.color ??
        Theme.of(context).colorScheme.onSurfaceVariant,
    onSelected: (v) {
      switch (v) {
        case 'klasor':
          _yeniKlasor();
        case 'yenile':
          _yenile();
        case 'gizli':
          c.ayarlar.dosyaGizliler = !c.ayarlar.dosyaGizliler;
          _yukle();
        case 'aktarimlar':
          aktarimlariAc(context, aktarimlar);
        case 'bosalt':
          _copSil(null);
      }
    },
    itemBuilder: (_) => [
      if (_copte)
        PopupMenuItem(
          value: 'bosalt',
          enabled: _toplam > 0,
          child: Text(tx('Çöp kutusunu boşalt')),
        )
      else
        PopupMenuItem(value: 'klasor', child: Text(tx('Yeni klasör'))),
      PopupMenuItem(value: 'yenile', child: Text(tx('Yenile'))),
      if (!_copte)
        CheckedPopupMenuItem(
          value: 'gizli',
          checked: c.ayarlar.dosyaGizliler,
          child: Text(tx('Gizli dosyaları göster')),
        ),
      PopupMenuItem(value: 'aktarimlar', child: Text(tx('Aktarımlar'))),
    ],
  );

  Widget _cip(ColorScheme r, IconData simge, String ad, String yol) {
    final secili = _seciliYer == yol;
    final renk = secili ? r.onPrimaryContainer : r.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: secili ? r.primaryContainer : r.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(
            color: secili ? r.primary.withValues(alpha: .5) : r.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _git(yol),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              children: [
                Icon(simge, size: 17, color: renk),
                const SizedBox(width: 6),
                Text(
                  ad,
                  style: TextStyle(
                    fontSize: 13,
                    color: secili ? r.onPrimaryContainer : r.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _baslik(ColorScheme r, String m) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 3),
    child: Text(
      m,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
        color: r.onSurfaceVariant,
      ),
    ),
  );

  Widget _yerSatiri(
    ColorScheme r,
    IconData simge,
    String ad,
    String yol, {
    String? ek,
  }) {
    final secili = _seciliYer == yol;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Material(
        color: secili ? r.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _git(yol),
          child: SizedBox(
            height: 38,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Icon(
                    simge,
                    size: 19,
                    color: secili ? r.onPrimaryContainer : r.onSurfaceVariant,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      ad,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: secili ? r.onPrimaryContainer : r.onSurface,
                      ),
                    ),
                  ),
                  if (ek != null)
                    Text(
                      ek,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: r.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 'Ev › Resimler › Tatil': (ad, yol).
  List<(String, String)> get _kirintilar {
    final y = _yol;
    if (y == null) return const [];
    if (y == _cop) return [(tx('Çöp kutusu'), _cop)];
    var kok = (ad: '/', yol: '/');
    if (_ev.isNotEmpty && _icinde(y, _ev)) {
      kok = (ad: tx('Ev'), yol: _ev);
    } else {
      for (final d in _diskler) {
        if (_icinde(y, d.yol) &&
            (kok.yol == '/' || d.yol.length > kok.yol.length)) {
          kok = (ad: d.ad, yol: d.yol);
        }
      }
    }
    final out = [(kok.ad, kok.yol)];
    var yol = kok.yol;
    for (final p in y.substring(kok.yol.length).split(RegExp(r'[/\\]'))) {
      if (p.isEmpty) continue;
      yol = yolBirlestir(yol, p);
      // «Downloads» klasörü listede «İndirilenler» diye anılır.
      out.add((_yerler.where((x) => x.yol == yol).firstOrNull?.ad ?? p, yol));
    }
    return out;
  }

  static List<(String, String)> get _siralar => [
    ('yeni', tx('En yeni')),
    ('ad', tx('Ada göre')),
    ('boyut', tx('En büyük')),
    ('tur', tx('Türüne göre')),
  ];

  Widget _yolSatiri(ColorScheme r, double ust) {
    final l = _kirintilar;
    final izgara = c.ayarlar.dosyaIzgara;
    final genis = ust > 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(10, ust, 6, ust / 2),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 40,
              child: Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true, // derin klasörde bulunulan yer görünsün
                  child: Row(
                    children: [
                      for (final (i, (ad, yol)) in l.indexed) ...[
                        if (i > 0)
                          Icon(
                            Icons.chevron_right,
                            size: 17,
                            color: r.onSurfaceVariant,
                          ),
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: i == l.length - 1 ? null : () => _git(yol),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              i == 0 ? 6 : 0,
                              10,
                              0,
                              10,
                            ),
                            child: Text(
                              ad,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: i == l.length - 1
                                    ? FontWeight.w500
                                    : null,
                                color: i == l.length - 1
                                    ? r.onSurface
                                    : r.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (!_copte)
            PopupMenuButton<String>(
              tooltip: tx('Sırala'),
              position: PopupMenuPosition.under,
              onSelected: (v) {
                setState(() => c.ayarlar.dosyaSirala = v);
                _yukle();
              },
              itemBuilder: (_) => [
                for (final (v, ad) in _siralar)
                  CheckedPopupMenuItem(
                    value: v,
                    checked: v == c.ayarlar.dosyaSirala,
                    child: Text(ad),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _siralar
                              .where((x) => x.$1 == c.ayarlar.dosyaSirala)
                              .firstOrNull
                              ?.$2 ??
                          '',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: r.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.arrow_downward,
                      size: 15,
                      color: r.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          IconButton(
            tooltip: izgara ? tx('Liste') : tx('Izgara'),
            onPressed: () => setState(() => c.ayarlar.dosyaIzgara = !izgara),
            visualDensity: VisualDensity.compact,
            icon: Icon(
              izgara ? Icons.view_list_outlined : Icons.grid_view,
              size: izgara ? 20 : 19,
            ),
          ),
          if (genis && _secili.isEmpty && !_araniyor) ...[
            _araDugmesi(),
            _menu(),
          ],
        ],
      ),
    );
  }

  Widget _secimCubugu(ColorScheme r) {
    final l = _secilenler;
    final renk = r.onPrimaryContainer;
    final boyut = l.fold(0, (t, o) => t + o.boyut);
    return Container(
      color: r.primaryContainer,
      padding: const EdgeInsets.fromLTRB(4, 3, 8, 3),
      child: Row(
        children: [
          IconButton(
            tooltip: tx('Seçimi bırak'),
            onPressed: () => setState(_secili.clear),
            icon: Icon(Icons.close, color: renk),
          ),
          Text(
            tx('{n} seçildi', {'n': l.length}),
            maxLines: 1,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: renk,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              boyut == 0 ? '' : dosyaBoyutu(boyut),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: renk.withValues(alpha: .75),
              ),
            ),
          ),
          if (l.length == 1 && !_copte)
            IconButton(
              tooltip: tx('Adını değiştir'),
              onPressed: () => _adlandir(l.single),
              icon: Icon(
                Icons.drive_file_rename_outline,
                size: 21,
                color: renk,
              ),
            ),
          TextButton(
            onPressed: () =>
                setState(() => _secili.addAll(_gorunen.map(_kimlik))),
            child: Text(tx('Hepsini seç'), style: TextStyle(color: renk)),
          ),
        ],
      ),
    );
  }

  Widget _aramaCubugu(ColorScheme r) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 2, 12, 6),
    child: Row(
      children: [
        IconButton(
          tooltip: tx('Aramayı kapat'),
          onPressed: () => setState(_aramayiKapat),
          icon: const Icon(Icons.arrow_back),
        ),
        Expanded(
          child: TextField(
            controller: _aranan,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: _aramaDegisti,
            onSubmitted: (_) => _ara(),
            decoration: InputDecoration(
              isDense: true,
              hintText: tx('{k} içinde ara', {
                'k': _kirintilar.lastOrNull?.$1 ?? '',
              }),
              suffixIcon: _aramaBekliyor
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _bos(ColorScheme r, IconData simge, String metin, [Widget? alt]) =>
      Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(simge, size: 40, color: r.outline),
              const SizedBox(height: 12),
              Text(
                metin,
                textAlign: TextAlign.center,
                style: TextStyle(color: r.onSurfaceVariant),
              ),
              if (alt != null) ...[const SizedBox(height: 14), alt],
            ],
          ),
        ),
      );

  Widget _icerik(ColorScheme r, bool genis) {
    final Widget govde;
    if (_araniyor && _bulunan == null) {
      govde = const SizedBox.expand();
    } else if (!_araniyor && _hata != null) {
      govde = _bos(
        r,
        Icons.cloud_off_outlined,
        _hata!,
        FilledButton.tonal(onPressed: _yukle, child: Text(tx('Yeniden dene'))),
      );
    } else if (!_araniyor && _ogeler == null) {
      govde = const Center(child: CircularProgressIndicator());
    } else if (_gorunen.isEmpty) {
      govde = _araniyor
          ? _bos(
              r,
              Icons.search_off,
              tx('Burada bulunamadı.'),
              _yol == _ev
                  ? null
                  : FilledButton.tonal(
                      onPressed: () => _ara(nerede: _ev),
                      child: Text(tx('Bütün ev klasöründe ara')),
                    ),
            )
          : _bos(
              r,
              _copte ? Icons.delete_outline : Icons.folder_open,
              _copte ? tx('Çöp kutusu boş.') : tx('Bu klasör boş.'),
            );
    } else {
      govde = c.ayarlar.dosyaIzgara ? _izgara(r, genis) : _liste(r);
    }
    final gonderilir =
        _secili.isEmpty &&
        !_araniyor &&
        !_copte &&
        _tasinan == null &&
        _ogeler != null &&
        !_yerelMasaustu;
    return Stack(
      children: [
        Positioned.fill(
          child: _araniyor
              ? govde
              : RefreshIndicator(onRefresh: _yenile, child: govde),
        ),
        if (_bekliyor && _ogeler != null)
          const Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (gonderilir)
          Positioned(
            right: 14,
            bottom: 12,
            child: FloatingActionButton.extended(
              onPressed: _gonder,
              elevation: 3,
              backgroundColor: r.primary,
              foregroundColor: r.onPrimary,
              icon: const Icon(Icons.upload),
              label: Text(
                tx('Buraya gönder'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
      ],
    );
  }

  /// Listenin sonundaki not: gösterilmeyen varsa.
  String? get _sonNot => _araniyor
      ? (_aramaEksik
            ? tx('Arama uzun sürdü; hepsi bu olmayabilir. Daha belirgin yaz.')
            : null)
      : _toplam > (_ogeler?.length ?? 0)
      ? tx('{t} ögenin ilk {n} tanesi gösteriliyor.', {
          't': _toplam,
          'n': _ogeler!.length,
        })
      : null;

  String _altYazi(UzakOge o) {
    if (_araniyor || _copte) {
      final y = _araniyor ? o.yol : o.asil!;
      final ust = y.substring(0, y.length - o.ad.length - 1);
      final kisa = _ev.isNotEmpty && _icinde(ust, _ev)
          ? '${tx('Ev')}${ust.substring(_ev.length)}'
          : ust;
      return _copte ? '${goreliZaman(o.zaman)} · $kisa' : kisa;
    }
    return [
      if (!o.klasor)
        dosyaBoyutu(o.boyut)
      else if (o.sayi != null)
        o.sayi == 0
            ? tx('boş')
            : o.sayi == 1
            ? tx('1 öge')
            : tx('{n} öge', {'n': o.sayi! >= 2000 ? '2000+' : o.sayi}),
      if (o.zaman > 0) goreliZaman(o.zaman),
    ].join(' · ');
  }

  Widget _liste(ColorScheme r) {
    final l = _gorunen, not = _sonNot;
    return ListView.builder(
      controller: _kayma,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 84),
      itemCount: l.length + (not == null ? 0 : 1),
      itemBuilder: (_, i) {
        if (i == l.length) return _notYazisi(r, not!);
        final o = l[i], secili = _secili.contains(_kimlik(o));
        return ListTile(
          key: ValueKey(_kimlik(o)),
          minTileHeight: 62,
          selected: secili,
          selectedTileColor: r.primary.withValues(alpha: .12),
          selectedColor: r.onSurface,
          onTap: () => _dokun(o),
          onLongPress: _tasinan == null ? () => _sec(o) : null,
          leading: SizedBox(
            width: 44,
            height: 44,
            child: Stack(
              fit: StackFit.expand,
              children: [
                DosyaKaresi(o, makine: _makine, adres: _kucukAdres),
                if (secili)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: r.primary.withValues(alpha: .85),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.check, color: r.onPrimary),
                  ),
              ],
            ),
          ),
          title: Text(
            o.ad,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14.5),
          ),
          subtitle: Text(
            _altYazi(o),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: r.onSurfaceVariant),
          ),
          trailing: _secili.isNotEmpty || _copte || _tasinan != null
              ? null
              : o.klasor
              ? Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Icon(
                    Icons.chevron_right,
                    size: 20,
                    color: r.onSurfaceVariant,
                  ),
                )
              : _yerelMasaustu
              ? null
              : IconButton(
                  tooltip: cihazaAlYazisi(),
                  onPressed: () => _al([o]),
                  icon: const Icon(Icons.download_outlined, size: 21),
                ),
        );
      },
    );
  }

  Widget _notYazisi(ColorScheme r, String m) => Padding(
    padding: const EdgeInsets.all(16),
    child: Text(
      m,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 12.5, color: r.onSurfaceVariant),
    ),
  );

  Widget _izgara(ColorScheme r, bool genis) => LayoutBuilder(
    builder: (_, k) {
      final l = _gorunen, not = _sonNot;
      final sutun = k.maxWidth < 620 ? 3 : (k.maxWidth / 190).floor();
      final en = ((k.maxWidth / sutun) * MediaQuery.devicePixelRatioOf(context))
          .round();
      return CustomScrollView(
        controller: _kayma,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 84),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: sutun,
                mainAxisSpacing: 8,
                crossAxisSpacing: 10,
                childAspectRatio: genis ? 1.09 : .92,
              ),
              itemCount: l.length,
              itemBuilder: (_, i) => _karo(r, l[i], en < 240 ? 192 : 384),
            ),
          ),
          if (not != null) SliverToBoxAdapter(child: _notYazisi(r, not)),
        ],
      );
    },
  );

  Widget _karo(ColorScheme r, UzakOge o, int en) {
    final secili = _secili.contains(_kimlik(o));
    return InkWell(
      key: ValueKey(_kimlik(o)),
      borderRadius: BorderRadius.circular(10),
      onTap: () => _dokun(o),
      onLongPress: _tasinan == null ? () => _sec(o) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                DosyaKaresi(
                  o,
                  makine: _makine,
                  adres: _kucukAdres,
                  en: en,
                  simgeBoyu: 38,
                  yuvarlak: 10,
                ),
                if (secili)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: r.primary.withValues(alpha: .22),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: r.primary, width: 2.5),
                    ),
                  ),
                if (_secili.isNotEmpty)
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: secili
                            ? r.primary
                            : Colors.black.withValues(alpha: .28),
                        border: secili
                            ? null
                            : Border.all(color: Colors.white, width: 1.5),
                      ),
                      child: secili
                          ? Icon(Icons.check, size: 15, color: r.onPrimary)
                          : null,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            o.ad,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5),
          ),
        ],
      ),
    );
  }

  // --- alt çubuklar

  Widget _altCubuk(ColorScheme r, EdgeInsets bosluk, Widget icerik) =>
      Container(
        decoration: BoxDecoration(
          color: r.surfaceContainerLow,
          border: Border(top: BorderSide(color: r.outlineVariant)),
        ),
        padding: bosluk,
        child: icerik,
      );

  Widget _altCubuklar(ColorScheme r, bool genis) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (_acilan case final i?)
        _altCubuk(
          r,
          const EdgeInsets.fromLTRB(16, 9, 6, 9),
          ListenableBuilder(
            listenable: i,
            builder: (_, _) => _isSatiri(
              r,
              Icons.arrow_downward,
              i.ad,
              tx('Açılıyor'),
              i.oran,
              () {
                i.durdur();
                setState(() => _acilan = null);
              },
            ),
          ),
        ),
      if (_is case final i?)
        _altCubuk(
          r,
          const EdgeInsets.fromLTRB(16, 9, 6, 9),
          _isSatiri(
            r,
            i.tasi ? Icons.drive_file_move_outline : Icons.copy_outlined,
            i.tasi ? tx('Taşınıyor') : tx('Kopyalanıyor'),
            c.makineAdi(i.makine),
            i.oran,
            () => _dene(() => _iste('is', {'id': i.id, 'dur': true}, i.makine)),
          ),
        ),
      if (_secili.isNotEmpty)
        _secimIsleri(r)
      else if (_tasinan != null)
        _hedefCubugu(r)
      else if (!genis)
        ListenableBuilder(
          listenable: aktarimlar,
          builder: (_, _) => _aktarimSeridi(r),
        ),
    ],
  );

  Widget _isSatiri(
    ColorScheme r,
    IconData simge,
    String ad,
    String alt,
    double? oran,
    VoidCallback vazgec,
  ) => Row(
    children: [
      Icon(simge, size: 18, color: r.primary),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ad,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: oran,
                minHeight: 4,
                backgroundColor: r.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              [alt, if (oran != null) yuzde(oran)].join(' · '),
              style: TextStyle(fontSize: 11.5, color: r.onSurfaceVariant),
            ),
          ],
        ),
      ),
      const SizedBox(width: 6),
      IconButton(
        tooltip: tx('Vazgeç'),
        onPressed: vazgec,
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.close, size: 20),
      ),
    ],
  );

  Widget _aktarimSeridi(ColorScheme r) {
    final l = _gosterilecekler;
    if (l.isEmpty) return const SizedBox.shrink();
    return InkWell(
      onTap: () => aktarimlariAc(context, aktarimlar),
      child: _altCubuk(
        r,
        const EdgeInsets.fromLTRB(16, 11, 6, 10),
        AktarimSatiri(a: l.first, aktarimlar: aktarimlar, ek: l.length - 1),
      ),
    );
  }

  /// Süren, duran ve hatalı aktarımlar; hiçbiri yoksa az önce biten.
  List<Aktarim> get _gosterilecekler {
    final l = [
      for (final a in aktarimlar.liste)
        if (a.hal != AktarimHali.bitti) a,
    ]..sort((a, b) => a.hal.index.compareTo(b.hal.index));
    final son = _sonBiten;
    if (l.isEmpty && son != null && aktarimlar.liste.contains(son)) l.add(son);
    return l;
  }

  Widget _panelAktarimlari(ColorScheme r) => ListenableBuilder(
    listenable: aktarimlar,
    builder: (context, _) {
      final l = _gosterilecekler;
      if (l.isEmpty) return const SizedBox.shrink();
      return InkWell(
        onTap: () => aktarimlariAc(context, aktarimlar),
        child: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: r.outlineVariant)),
          ),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l.length > 3
                    ? tx('Aktarımlar ({n})', {'n': l.length})
                    : tx('Aktarımlar'),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: r.onSurfaceVariant,
                ),
              ),
              for (final (i, a) in l.take(3).indexed) ...[
                SizedBox(height: i == 0 ? 9 : 11),
                AktarimSatiri(
                  a: a,
                  aktarimlar: aktarimlar,
                  dugmeler: false,
                  kisa: true,
                ),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _secimIsleri(ColorScheme r) => LayoutBuilder(
    builder: (context, k) => _secimDugmeleri(
      r,
      k.maxWidth >= 520 * MediaQuery.textScalerOf(context).scale(10) / 10,
      k.maxWidth - 24 - 4 * 46,
    ),
  );

  /// [bol]: düğmeler rahat sığıyor, sağa yaslanır.
  Widget _secimDugmeleri(ColorScheme r, bool bol, double asilEn) {
    final l = _secilenler;
    Widget is_(IconData s, String ad, VoidCallback? yap) {
      final d = InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: yap,
        child: Opacity(
          opacity: yap == null ? .4 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(s, size: 21, color: r.onSurfaceVariant),
                const SizedBox(height: 3),
                Text(
                  ad,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: r.onSurface),
                ),
              ],
            ),
          ),
        ),
      );
      return bol ? SizedBox(width: 66, child: d) : Expanded(child: d);
    }

    Widget asil(IconData s, String ad, VoidCallback yap) => ConstrainedBox(
      constraints: BoxConstraints(maxWidth: asilEn),
      child: FilledButton.icon(
        onPressed: l.isEmpty ? null : yap,
        icon: Icon(s, size: 20),
        label: Text(
          ad,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
    );
    return _altCubuk(
      r,
      const EdgeInsets.fromLTRB(12, 9, 6, 9),
      Row(
        children: [
          if (_copte)
            asil(Icons.restore, tx('Geri al'), () => _copGeri(l))
          else if (!_yerelMasaustu)
            asil(Icons.download, cihazaAlYazisi(), () => _al(l)),
          if (bol || _copte) const Spacer() else const SizedBox(width: 6),
          if (_copte)
            TextButton.icon(
              onPressed: () => _copSil(l),
              icon: const Icon(Icons.delete_forever_outlined, size: 20),
              label: Text(tx('Kalıcı sil')),
            )
          else ...[
            if (telefonda)
              is_(
                Icons.share_outlined,
                tx('Paylaş'),
                l.any((o) => o.klasor) ? null : () => _paylas(l),
              ),
            is_(
              Icons.drive_file_move_outline,
              tx('Taşı'),
              () => _tasimayaBasla(true),
            ),
            is_(
              Icons.copy_outlined,
              tx('Kopyala'),
              () => _tasimayaBasla(false),
            ),
            is_(Icons.delete_outline, tx('Sil'), () => _sil(l)),
          ],
        ],
      ),
    );
  }

  Widget _hedefCubugu(ColorScheme r) {
    final t = _tasinan!;
    final n = t.yollar.length + (t.gelen?.dosyalar.length ?? 0);
    return _altCubuk(
      r,
      const EdgeInsets.fromLTRB(16, 9, 12, 9),
      Row(
        children: [
          Expanded(
            child: Text(
              switch (t.is_) {
                'tasi' => tx('{n} öge: taşınacağı klasörü aç', {'n': n}),
                'kopyala' => tx('{n} öge: kopyalanacağı klasörü aç', {'n': n}),
                _ => tx('{n} dosya: gönderileceği klasörü aç', {'n': n}),
              },
              maxLines: 2,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          TextButton(
            onPressed: () => widget.gelen != null && t.is_ == 'gonder'
                ? Navigator.of(context).pop()
                : setState(() => _tasinan = null),
            child: Text(tx('Vazgeç')),
          ),
          const SizedBox(width: 4),
          FilledButton(
            onPressed: _yol == null || _copte || _is != null ? null : _buraya,
            child: Text(switch (t.is_) {
              'tasi' => tx('Buraya taşı'),
              'kopyala' => tx('Buraya kopyala'),
              _ => tx('Buraya gönder'),
            }),
          ),
        ],
      ),
    );
  }
}
