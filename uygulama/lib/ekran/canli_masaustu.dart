import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'dosyalar.dart';
import '../arayuz/tam_ekran.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/indirme.dart';
import '../servis/indirme_iptali.dart';
import '../servis/ayarlar.dart';
import '../servis/dosya_disari.dart';
import '../servis/kilit.dart';
import '../servis/kopru_istemci.dart';
import '../servis/paylasim.dart';
import '../servis/uzak_akis.dart';
import '../servis/uzak_medya.dart';
import '../servis/yerel_dosya.dart';

/// Köprüye tek istek: `canli_masaustu_kare`, `canli_masaustu_girdi`…
typedef UzakIstek = Future<Map<String, dynamic>> Function(
  String op,
  Map<String, dynamic> arg,
);

/// Masaüstü kullanılabilen makineler (kimlik, ad): sohbetlerin makinesi hangisi
/// olursa olsun hepsi. Etkin olan başta.
List<(String, String)> uzakMasaustleri(Calisma c) => [
  if (c.profil != null && c.yetenek('canli_girdi'))
    (c.etkinMakine, c.kopruEtiketi),
  for (final m in c.arkaMakineler.values)
    if (m.id != 'yerel' &&
        m.baglanti == BaglantiDurumu.bagli &&
        m.yetenekler.contains('canli_girdi'))
      (m.id, m.ad),
];

bool uzakMasaustuVar(Calisma c) => uzakMasaustleri(c).isNotEmpty;

/// Bir makine varsa sormadan o, birkaçsa seçtirir; vazgeçilirse null.
Future<(String, String)?> makineSec(
  BuildContext context,
  List<(String, String)> makineler,
  IconData simge,
) async {
  if (makineler.length < 2) return makineler.firstOrNull;
  return showModalBottomSheet<(String, String)>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final m in makineler)
            ListTile(
              leading: Icon(simge),
              title: Text(m.$2),
              onTap: () => Navigator.pop(context, m),
            ),
        ],
      ),
    ),
  );
}

/// Tek dokunuş: bir makine varsa doğrudan açılır, birkaçsa sorulur. Uygulama
/// kilidi Atölye'yi zaten korur; burada yeniden sorulmaz.
Future<void> uzakMasaustunuAc(BuildContext context, Calisma c) async {
  final secilen = await makineSec(
    context,
    uzakMasaustleri(c),
    Icons.desktop_windows_outlined,
  );
  if (secilen == null) return;
  if (!context.mounted) return;
  // Her istekte o anki bağlantı: kopup yeniden kurulunca kendiliğinden sürer.
  KopruIstemci istemci() => secilen.$1 == c.etkinMakine
      ? c.istemci
      : c.arkaMakineler[secilen.$1]?.istemci ?? c.istemci;
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => CanliMasaustu(
        baslik: secilen.$2,
        ayarlar: c.ayarlar,
        iste: (op, arg) => istemci().iste(op, arg),
        dosyaAdresi: (yol, boyut) =>
            c.dosyaAdresi(yol, boyut: boyut, makineId: secilen.$1),
        dosyalar:
            c.yetenekliMakineler('dosyalar').any((m) => m.$1 == secilen.$1)
            ? DosyaKoprusu(
                ac: (context) => dosyalariAc(context, c, makine: secilen.$1),
                gonder: (p) => _indirilenlereGonder(c, secilen.$1, p),
                al: (l) => c.aktarimlar.al(secilen.$1, secilen.$2, l),
              )
            : null,
      ),
    ),
  );
}

/// Uzak masaüstünün Dosyalar sayfasına ve aktarımlara açılan yolu. Köprüsü
/// eski bilgisayarda yoktur; orada eski, küçük aktarım kullanılır.
class DosyaKoprusu {
  const DosyaKoprusu({
    required this.ac,
    required this.gonder,
    required this.al,
  });
  final Future<void> Function(BuildContext context) ac;
  final Future<void> Function(Paylasim p) gonder;
  final Future<void> Function(
    List<({String yol, String ad, bool klasor, int boyut})> ogeler,
  )
  al;
}

Future<void> _indirilenlereGonder(Calisma c, String makine, Paylasim p) async {
  final r = await c.makineIste(makine, 'dosyalar_yerler');
  await c.aktarimlar.paylasilaniGonder(
    makine,
    c.makineAdi(makine),
    r['indirilenler'] as String,
    p,
  );
}

/// Klavyeden gelen metnin öncekinden farkı: önce kaç harf silinecek, sonra ne
/// yazılacak (öneri ya da düzeltme sözcüğün ortasını da değiştirebilir).
(int, String) yaziFarki(String eski, String yeni) {
  final a = eski.characters.toList(), b = yeni.characters.toList();
  var n = 0;
  while (n < a.length && n < b.length && a[n] == b[n]) {
    n++;
  }
  return (a.length - n, b.skip(n).join());
}

/// Bilgisayara gönderilecek bir dosya.
typedef GidenDosya = ({String ad, int boyut, Stream<List<int>> Function() oku});

/// Dosyayı [boy] baytlık parçalara böler; son parça işaretlidir (boş dosyada
/// tek, boş parça).
Stream<(Uint8List, bool)> dosyaParcalari(
  Stream<List<int>> kaynak, {
  int boy = 1 << 20,
}) async* {
  Uint8List? hazir;
  var biriken = BytesBuilder(copy: false);
  await for (final p in kaynak) {
    var i = 0;
    while (i < p.length) {
      final n = math.min(boy - biriken.length, p.length - i);
      biriken.add(p.sublist(i, i + n));
      i += n;
      if (biriken.length == boy) {
        if (hazir != null) yield (hazir, false);
        hazir = biriken.takeBytes();
        biriken = BytesBuilder(copy: false);
      }
    }
  }
  if (biriken.isNotEmpty || hazir == null) {
    if (hazir != null) yield (hazir, false);
    hazir = biriken.takeBytes();
  }
  yield (hazir, true);
}

/// Köprünün makinesinin masaüstü, canlı: telefondan görülür ve kullanılır.
///
/// Dokunma kipi: dokun = tıkla, kaydır = kaydır, basılı tut = sağ tık, basılı
/// tutup çek = sürükle, iki parmak = yakınlaştır ve gez. Fare kipi: ekran bir
/// dokunmatik yüzeydir (küçük düğmeler için). Yazılan her harf anında gider.
class CanliMasaustu extends StatefulWidget {
  const CanliMasaustu({
    super.key,
    required this.baslik,
    required this.iste,
    this.dosyaAdresi,
    this.dosyalar,
    this.ayarlar,
  });
  final String baslik;

  /// Kalite seçimi ve ilk açılış ipucu burada hatırlanır.
  final Ayarlar? ayarlar;
  final UzakIstek iste;

  /// Köprünün teslim klasöründeki bir dosyanın indirme adresi.
  final DosyaAdresi Function(String yol, int? boyut)? dosyaAdresi;

  final DosyaKoprusu? dosyalar;

  @override
  State<CanliMasaustu> createState() => CanliMasaustuState();
}

enum _Hareket { yok, bekle, imlec, kaydir, uzun, surukle, iki, bitti }

class CanliMasaustuState extends State<CanliMasaustu>
    with WidgetsBindingObserver {
  static const _basiliTut = Duration(milliseconds: 420);
  static const _kayma = 12.0; // bu kadar oynayan parmak dokunma sayılmaz
  static const _tekerAdimi = 26.0; // piksel başına bir teker adımı

  /// Son seçilen kip uygulama açık kaldıkça hatırlanır.
  static bool _sonFareKipi = false;

  // --- görüntü
  ui.Image? _kare;
  double _oran = 16 / 9;
  String? _im; // elimizdeki karenin işareti: ekran değişmediyse veri gelmez
  String? _hata;
  bool _lifeosKapali = false;
  bool _durduruldu = false; // masadaki kişi "Durdur"a bastı
  bool _kilitliPc = false;
  bool _yeni =
      false; // motor parça, pano ve monitör biliyor (lifeos 0.1.0-307+)
  bool _kopuk = false; // bağlantı koptu: son görüntü soluk durur, kendisi döner
  bool _ipucu = false;

  /// Bilgisayarın ekranları ve gösterilen (null: hepsi). Yerleri masaüstünün 0…1'i.
  List<Map<String, dynamic>> _ekranlar = const [];
  Map<String, dynamic>? _ekranYeri;

  /// 'oto': bağlantıya göre · 'net' · 'tasarruf'
  late String _kalite = widget.ayarlar?.uzakKalite ?? 'oto';
  bool _calisiyor = true, _onde = true;
  int _duzey = 2; // görüntü düzeyi: bağlantının hızına göre iner çıkar
  bool _netlestir = false; // ekran duruldu: bir kez en net hâli istenir
  static const _duzeyler = [(0.5, 42), (0.75, 52), (1.0, 60), (1.0, 72)];

  // --- akış: bilgisayar hattın hızını ölçer, görüntüyü istenmeden sürer
  UzakAkis? _akis;
  bool _akisYok = false; // bu bilgisayar bilmiyor: kareler tek tek istenir
  int? _akisVideosu; // dokunun açıldığı kodlayıcı
  bool _videoOrtulu = false; // parçalar tamamlandı, video altta bekliyor

  // --- video: çok şey oynarken (kaydırma, film) parça parça görüntünün yerine
  bool _videoVar = false; // bu bilgisayar verir ve bu telefon çözer
  bool _videoda = false, _videoDustu = false, _videoSursun = false;
  bool _videoCozulmuyor = false; // çözücü üst üste düştü: yeniden denenmez
  int _cozucuDusus = 0;
  int? _doku;
  final _gelenler = <(int, int)>[]; // son görüntüler: (an, bayt)
  final _saat = Stopwatch()..start();

  // --- ses
  bool _sesVar = false, _sesDonuyor = false;
  late bool _ses = widget.ayarlar?.uzakSes ?? false;

  // --- dosya aktarımı: (ne yapılıyor, oran)
  (String, double)? _aktarim;
  bool _aktarimDur = false;
  Indirme? _indirme;

  // --- görünüm (yakınlaştırma)
  Size _alan = Size.zero;
  double _yakin = 1;
  Offset _kay = Offset.zero;

  // --- dokunma
  final _parmaklar = <int, Offset>{};
  _Hareket _hareket = _Hareket.yok;
  Timer? _tutma;
  Offset _bas = Offset.zero, _onceki = Offset.zero;
  double _tekerDikey = 0, _tekerYatay = 0;
  double _ikiAra = 1, _ikiYakin = 1;
  Offset _ikiOrta = Offset.zero, _ikiKay = Offset.zero;
  bool? _ikiTeker; // fare kipinde iki parmak: kaydırma mı, yakınlaştırma mı
  (DateTime, Offset)? _sonDokunma;
  int _fareDugmesi = 0;

  bool _fareKipi = _sonFareKipi;
  Offset _imlec = const Offset(.5, .5); // görünen ekranın 0…1'i
  Offset _sonTik = const Offset(.5, .5); // klavye açılınca burası görünsün
  Timer? _tutunma; // sürüklerken duran parmak: düğme basılı kalsın

  // --- girdi kuyruğu: biri yoldayken gelenler birikir, sırası bozulmaz
  final _kuyruk = <List<Object>>[];
  bool _gidiyor = false;
  bool _birakTekrar = false;

  // --- klavye
  static const _bekci = '​'; // boş alanda da "geri sil" duyulsun
  final _yazi = TextEditingController(text: _bekci);
  final _yaziOdak = FocusNode();
  bool _klavye = false;
  final _basiliTuslar = <String>{}; // ctrl, alt, shift, super

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    unawaited(KilitAraci.ekraniAcikTut(true));
    _ipucu = widget.ayarlar?.uzakIpucu ?? false;
    if (UzakMedya.destekleniyor) {
      UzakMedya.hataDinle((neden) {
        // Uygulama arkaya geçti: çözücü sağlam, dönünce yeniden açılır.
        _videoDustu = true;
        if (neden != 'yuzey') _cozucuDustu();
        _akis?.dur();
      });
    }
    Paylasim.birakilanlar = _birakilanlar;
    unawaited(_hazirla());
    unawaited(_goruntuDongusu());
  }

  /// Ekranları ve kilidi sorar, uyuyan ekranı uyandırır. Eski motor bilmez:
  /// onunla da eskisi gibi çalışılır.
  Future<void> _hazirla({bool yeniden = false}) async {
    try {
      final d = await widget.iste('canli_masaustu_durum', {
        if (yeniden) 'yeniden': true,
      });
      if (!mounted) return;
      setState(() {
        _yeni = true;
        _durduruldu = false;
        if (yeniden) _hata = null;
        _kilitliPc = d['kilitli'] == true;
        _videoVar = d['video'] == true && UzakMedya.destekleniyor;
        _sesVar = d['ses'] == true && UzakMedya.destekleniyor;
        _ekranlar = [
          for (final e in (d['ekranlar'] as List?) ?? const [])
            (e as Map).cast<String, dynamic>(),
        ];
      });
      unawaited(_sesDongusu());
      await widget.iste('canli_masaustu_uyandir', const {});
    } catch (_) {}
  }

  @override
  void dispose() {
    _calisiyor = false;
    _aktarimDur = true;
    _akis?.dur();
    _indirme?.durdur();
    if (UzakMedya.destekleniyor) UzakMedya.hataDinle(null);
    if (Paylasim.birakilanlar == _birakilanlar) Paylasim.birakilanlar = null;
    if (_doku case final d?) unawaited(UzakMedya.videoKapat(d));
    _tutunma?.cancel();
    unawaited(KilitAraci.ekraniAcikTut(false));
    if (_hareket == _Hareket.surukle || _fareDugmesi != 0) _birak();
    _tutma?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(sistemCubuklariniUygula());
    _kare?.dispose();
    _yazi.dispose();
    _yaziOdak.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // Arka planda görüntü istenmez (pil, veri). Bölünmüş ekranda odak öteki
    // uygulamadayken (inactive) masaüstü görünür kalır.
    _onde = s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
    if (!_onde) _akis?.dur();
  }

  // ------------------------------------------------------------- görüntü

  (int, int) _istenen() {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    final tam = _sigdir().width * _yakin * dpr;
    final duzey = switch (_kalite) {
      'net' => _duzeyler.length - 1,
      'tasarruf' => math.min(1, _duzey),
      _ => _duzey,
    };
    final (olcek, kalite) = _netlestir && !_yeni && _kalite != 'tasarruf'
        ? (1.0, 82)
        : _duzeyler[duzey];
    // Birkaç sabit boy: yakınlaştırırken her karede yeni boy istenmesin
    final en = [
      640,
      960,
      1280,
      1600,
      1920,
      2560,
    ].firstWhere((e) => e >= tam * olcek * .92, orElse: () => 2560);
    return (en, kalite);
  }

  Future<void> _goruntuDongusu() async {
    await Future<void>.delayed(Duration.zero); // MediaQuery hazır olsun
    while (_calisiyor && mounted) {
      if (!_onde || _lifeosKapali || _durduruldu) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        continue;
      }
      final (en, kalite) = _istenen();
      final saat = Stopwatch()..start();
      try {
        if (!_akisYok) {
          await _akisIzle();
          continue;
        }
        final r = await widget.iste('canli_masaustu_kare', {
          'en': en,
          'kalite': kalite,
          'son': ?_im,
          'bekle': 1000,
          'parca': true,
          if (_kalite == 'tasarruf') 'net': false,
          if (_ekranYeri != null) 'ekran': _ekranYeri!['ad'],
        });
        if (!mounted) return;
        if (_doku != null && r['ayni'] == true) _videoyuKaldir();
        if (r['ayni'] == true) {
          if (!_netlestir) _netlestir = true;
        } else if (r['parcalar'] is List) {
          final boyut = await _parcalariKoy([r]);
          if (!mounted) return;
          _videoyuKaldir();
          if (_hareketli(boyut)) {
            do {
              await _videoIzle();
            } while (_videoSursun && mounted);
            continue;
          }
          // Hız yalnız aktarımdan: durgun ekranda bekleme ve küçük parçalar bir şey söylemez.
          final ms =
              saat.elapsedMilliseconds -
              ((r['bekledi'] as num?)?.toInt() ?? 0) -
              ((r['uretim'] as num?)?.toInt() ?? 0);
          if (boyut > 40000) {
            if (ms > 400 && _duzey > 0) _duzey--;
            if (ms < 150 && _duzey < _duzeyler.length - 1) _duzey++;
          }
        } else {
          final onceki = _im?.split('-').first;
          _im = r['im'] as String?;
          if (_im?.split('-').first != onceki) _netlestir = false;
          _kareyiKoy(
            await decodeImageFromList(base64Decode(r['veri'] as String)),
          );
          if (!mounted) return;
          final ms = saat.elapsedMilliseconds;
          if (ms > 450 && _duzey > 0) _duzey--;
          if (ms < 130 && _duzey < _duzeyler.length - 1) _duzey++;
        }
        if (_hata != null || _kopuk) {
          setState(() {
            _hata = null;
            _kopuk = false;
          });
        }
      } catch (e) {
        if (!mounted) return;
        final ayrinti = e is KopruHatasi ? e.ayrinti : null;
        setState(() {
          _lifeosKapali = ayrinti?['lifeos_kapali'] == true;
          _durduruldu = ayrinti?['durduruldu'] == true;
          _kopuk = !_lifeosKapali && !_durduruldu && baglantiHatasi('$e');
          _hata = _kopuk ? tx('Bağlantı koptu, yeniden bağlanılıyor…') : '$e';
        });
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
  }

  /// Bilgisayarın sürdüğü akış; kalite ya da ekran değişince, uygulama arkaya
  /// geçince biter ve [_goruntuDongusu] yeniden açar.
  Future<void> _akisIzle() async {
    _videoDustu = false;
    final akis = _akis = UzakAkis(
      iste: widget.iste,
      isle: _akistanGelen,
      en: _akisEni,
      video: () => UzakMedya.destekleniyor && !_videoCozulmuyor,
    );
    try {
      _akisYok = !await akis.calis(
        kalite: _kalite,
        ekran: _ekranYeri?['ad'] as String?,
      );
    } on KopruHatasi catch (e) {
      // Eski motor ya da LifeOS dışı: "bilinmeyen işlem". Kapalıysa,
      // durdurulduysa, kilitliyse ya da hat koptuysa söylenir.
      if (akis.surdu ||
          !akis.baslatilamadi ||
          e.ayrinti != null ||
          baglantiHatasi('$e')) {
        rethrow;
      }
      _akisYok = true;
    } finally {
      _akis = null;
      _akisVideosu = null;
      _videoda = false;
      if (_videoDustu) _videoyuKaldir();
    }
  }

  /// Masaüstünün ekrandaki boyu; netliği hatta göre bilgisayar seçer.
  int _akisEni() {
    if (!mounted) return 1280;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    final tam = _sigdir().width * _yakin * dpr;
    return const [
      640,
      960,
      1280,
      1600,
      1920,
      2560,
    ].firstWhere((e) => e >= tam * .92, orElse: () => 2560);
  }

  Future<void> _akistanGelen(List<Map<String, dynamic>> gelenler) async {
    var parcalar = <Map<String, dynamic>>[];
    Future<void> koy() async {
      if (parcalar.isEmpty) return;
      final p = parcalar;
      parcalar = [];
      // Bütün masaüstü yeniden geldiyse ondan öncekiler çizilmez.
      final bas = p.lastIndexWhere((r) => r['tam'] == true);
      await _parcalariKoy(bas > 0 ? p.sublist(bas) : p);
    }

    for (final r in gelenler) {
      if (!mounted) return;
      switch (r['tur']) {
        case 'parca':
          parcalar.add(r);
          if (r['gizli'] != true && _doku != null && !_videoOrtulu) {
            await koy();
            if (mounted) setState(() => _videoOrtulu = true);
          }
        case 'video':
          await koy();
          await _akisVideo(r);
        case 'goster':
          await koy();
          if (mounted) setState(() => _videoOrtulu = true);
      }
    }
    await koy();
    if (mounted && (_kopuk || _hata != null)) {
      setState(() {
        _kopuk = false;
        _hata = null;
      });
    }
  }

  Future<void> _akisVideo(Map<String, dynamic> r) async {
    try {
      if (_akisVideosu != r['v'] || _doku == null) {
        _videoda = false;
        _videoyuKaldir();
        final doku = await UzakMedya.videoAc(
          (r['genislik'] as num).toInt(),
          (r['yukseklik'] as num).toInt(),
        );
        if (!mounted) return unawaited(UzakMedya.videoKapat(doku));
        _doku = doku;
        _videoda = true;
        _videoOrtulu = true;
        _akisVideosu = r['v'] as int?;
      }
      await _kareleriVer(_doku!, r['kareler'] as List);
      if (_videoOrtulu && mounted) setState(() => _videoOrtulu = false);
    } on PlatformException {
      _cozucuDustu();
      _videoDustu = true;
      _akis?.dur();
    } on MissingPluginException {
      _videoCozulmuyor = _videoDustu = true;
      _akis?.dur();
    }
  }

  /// Çözücü bir kez takıldıysa görüntü bütün ekrandan, yeni çözücüyle sürer.
  /// Üçüncüde bu telefonda videodan vazgeçilir, parçalarla gidilir.
  void _cozucuDustu() {
    if (++_cozucuDusus >= 3) {
      _videoVar = false;
      _videoCozulmuyor = true;
    }
  }

  static const _enCokKare = 6;

  /// Kareleri çözücüye verir ve o yetişene dek bekler: yanıt işlenmiş
  /// sayılmadıkça bilgisayar yavaşlar, görüntü telefonda birikip bayatlamaz.
  Future<void> _kareleriVer(int doku, List<dynamic> kareler) async {
    var bekleyen = 0;
    for (final k in kareler.cast<List<dynamic>>()) {
      bekleyen = await UzakMedya.videoKare(
        doku,
        base64Decode(k[1] as String),
        k[0] == true,
      );
    }
    final saat = Stopwatch()..start();
    while (bekleyen > _enCokKare && mounted && !_videoDustu) {
      if (saat.elapsedMilliseconds > 2500) {
        throw PlatformException(code: 'takildi');
      }
      await Future<void>.delayed(const Duration(milliseconds: 15));
      bekleyen = await UzakMedya.videoBekleyen(doku);
    }
  }

  /// Bir buçuk saniyedir büyük parçalar art arda geliyor: kaydırma ya da film.
  bool _hareketli(int boyut) {
    if (!_videoVar) return false;
    final an = _saat.elapsedMilliseconds;
    _gelenler
      ..add((an, boyut))
      ..removeWhere((g) => an - g.$1 > 1500);
    return _gelenler.length >= 4 &&
        _gelenler.fold(0, (t, g) => t + g.$2) > 300000;
  }

  /// Hareket sürdükçe video gösterir; durulunca döner, parçalar en net hâli
  /// getirir. O ana dek videonun son karesi ekranda kalır.
  Future<void> _videoIzle() async {
    _gelenler.clear();
    _videoSursun = _videoDustu = false;
    int istenen() => math.min(1920, _istenen().$1);
    final en = istenen();
    final yer = _ekranYeri;
    String? id;
    try {
      final b = await widget.iste('canli_masaustu_video_baslat', {
        'en': en,
        'kalite': _kalite,
        if (yer != null) 'ekran': yer['ad'],
      });
      id = b['id'] as String;
      if (!mounted) return;
      final doku = await UzakMedya.videoAc(
        (b['genislik'] as num).toInt(),
        (b['yukseklik'] as num).toInt(),
      );
      if (!mounted) return unawaited(UzakMedya.videoKapat(doku));
      _videoyuKaldir();
      setState(() {
        _doku = doku;
        _videoda = true;
      });
      while (mounted && _onde && !_videoDustu && _ekranYeri == yer) {
        final r = await widget.iste('canli_masaustu_video_al', {
          'id': id,
          'bekle': 1000,
        });
        if (!mounted || r['bitti'] == true) return;
        await _kareleriVer(doku, r['kareler'] as List);
        if (_kopuk || _hata != null) {
          setState(() {
            _kopuk = false;
            _hata = null;
          });
        }
        if (((r['sakin'] as num?) ?? 0) > 1.2) return;
        // Yakınlaştırıldı: daha büyük görüntüyle baştan
        if (istenen() > en * 1.2) {
          _videoSursun = true;
          return;
        }
      }
    } on PlatformException {
      _videoVar = false; // bu telefon çözemiyor: parçalarla sürülür
    } on MissingPluginException {
      _videoVar = false;
    } on KopruHatasi catch (e) {
      if (e.ayrinti != null || baglantiHatasi('$e')) rethrow;
      _videoVar = false;
    } finally {
      _videoda = false;
      if (_videoDustu) _videoyuKaldir();
      if (id != null) {
        unawaited(
          widget
              .iste('canli_masaustu_video_dur', {'id': id})
              .catchError((_) => const <String, dynamic>{}),
        );
      }
    }
  }

  void _videoyuKaldir() {
    final d = _doku;
    if (d == null || _videoda) return;
    _doku = null;
    if (mounted) setState(() {});
    unawaited(UzakMedya.videoKapat(d).catchError((_) {}));
  }

  Future<void> _sesDongusu() async {
    if (_sesDonuyor || !_sesVar) return;
    _sesDonuyor = true;
    String? id;
    var acik = false;
    try {
      while (_ses && _calisiyor && mounted) {
        try {
          if (!_onde || _durduruldu || _lifeosKapali) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
            continue;
          }
          if (id == null) {
            id =
                (await widget.iste('canli_masaustu_ses_baslat', const {}))['id']
                    as String;
            await UzakMedya.sesAc();
            acik = true;
          }
          if (!await _sesAl(id)) id = null;
        } on KopruHatasi catch (e) {
          id = null;
          if (!baglantiHatasi('$e') && e.ayrinti == null) {
            if (mounted) setState(() => _ses = false);
            _soyle(tx('Ses alınamadı: {e}', {'e': e}));
          }
          await Future<void>.delayed(const Duration(seconds: 2));
        } on Exception catch (e) {
          if (mounted) setState(() => _ses = false);
          _soyle(tx('Ses alınamadı: {e}', {'e': e}));
        }
      }
    } finally {
      _sesDonuyor = false;
      if (acik) unawaited(UzakMedya.sesKapat().catchError((_) {}));
      if (id != null) {
        unawaited(
          widget
              .iste('canli_masaustu_ses_dur', {'id': id})
              .catchError((_) => const <String, dynamic>{}),
        );
      }
    }
  }

  /// Ses paketleri; sıra numarası veren bilgisayarda üç istek birden yolda
  /// olur, yoksa uzak hatta gidiş dönüş kadar sessizlik girerdi.
  Future<bool> _sesAl(String id) async {
    final erken = <int, List<String>>{};
    int? sira;
    var bitti = false;
    Future<Map<String, dynamic>> al() =>
        widget.iste('canli_masaustu_ses_al', {'id': id, 'bekle': 1000});
    Future<void> koy(Map<String, dynamic> r) async {
      if (r['bitti'] == true) {
        bitti = true;
        return;
      }
      final p = (r['paketler'] as List).cast<String>();
      final s = r['sira'];
      if (s is! int) {
        if (p.isNotEmpty) {
          await UzakMedya.sesPaketleri([for (final x in p) base64Decode(x)]);
        }
        return;
      }
      erken[s] = p;
      var son = sira ?? s - 1;
      final hazir = <String>[];
      while (erken.containsKey(son + 1)) {
        hazir.addAll(erken.remove(++son)!);
      }
      sira = son;
      if (hazir.isNotEmpty) {
        await UzakMedya.sesPaketleri([for (final x in hazir) base64Decode(x)]);
      }
    }

    bool surer() =>
        !bitti && _ses && _calisiyor && mounted && _onde && !_durduruldu;
    final ilk = await al();
    await koy(ilk);
    Future<void> dongu() async {
      while (surer()) {
        await koy(await al());
      }
    }

    await Future.wait([
      for (var i = 0; i < (ilk['sira'] is int ? 3 : 1); i++) dongu(),
    ]);
    return !bitti;
  }

  void _sesDegis() {
    setState(() => _ses = !_ses);
    widget.ayarlar?.uzakSes = _ses;
    if (_ses) {
      _soyle(tx('Bilgisayarın sesi telefonunda.'));
      unawaited(_sesDongusu());
    }
  }

  // ------------------------------------------------------------- dosyalar

  void _birakilanlar(Paylasim p) {
    if (p.dosyalar.isEmpty) {
      if (p.metin.isNotEmpty) _yaz(p.metin);
      return;
    }
    if (widget.dosyalar case final d?) {
      _soyle(tx("Bilgisayarın İndirilenler klasörüne gidiyor."));
      unawaited(d.gonder(p).catchError((Object e) => _soyle('$e')));
      return;
    }
    unawaited(
      _dosyaGonder([
        for (final d in p.dosyalar)
          (ad: d.asilAd, boyut: d.boyut, oku: () => yerelDosyaAkisi(d.yol)),
      ]),
    );
  }

  Future<void> _dosyaMenusu() async {
    if (widget.dosyalar case final d?) return d.ac(context);
    final s = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (v, simge, ad, alt) in [
              (
                'dosya',
                Icons.upload_file_outlined,
                tx('Dosya gönder'),
                tx('Bilgisayarın İndirilenler klasörüne konur'),
              ),
              (
                'resim',
                Icons.photo_outlined,
                tx('Fotoğraf ya da video gönder'),
                tx('Bilgisayarın İndirilenler klasörüne konur'),
              ),
              if (widget.dosyaAdresi != null)
                (
                  'al',
                  Icons.download_outlined,
                  tx('Bilgisayardan dosya al'),
                  tx('Önce bilgisayarda dosyayı seçip Kopyala\'ya bas'),
                ),
            ])
              ListTile(
                leading: Icon(simge),
                title: Text(ad),
                subtitle: Text(alt),
                onTap: () => Navigator.pop(context, v),
              ),
          ],
        ),
      ),
    );
    if (s == null || !mounted) return;
    try {
      switch (s) {
        case 'dosya':
          final l = await FilePicker.pickFiles();
          await _dosyaGonder([
            for (final f in l)
              (
                ad: f.name,
                boyut: await f.length() ?? 0,
                oku: f.readAsByteStream,
              ),
          ]);
        case 'resim':
          final l = await ImagePicker().pickMultipleMedia();
          await _dosyaGonder([
            for (final f in l)
              (ad: f.name, boyut: await f.length(), oku: f.openRead),
          ]);
        case 'al':
          final r = await widget.iste('canli_masaustu_pano_al', const {});
          final d = (r['dosyalar'] as List?) ?? const [];
          if (d.isEmpty) {
            return _soyle(
              tx('Önce bilgisayarda dosyayı seçip Kopyala\'ya bas.'),
            );
          }
          await _dosyaAl(d);
      }
    } catch (e) {
      _soyle('$e');
    }
  }

  static int _gonderim = 0;

  /// Dosyalar bilgisayarın İndirilenler klasörüne gider; panoya da konur, klasöre
  /// yapıştırınca oraya taşınmış olur.
  Future<void> _dosyaGonder(List<GidenDosya> dosyalar) async {
    if (dosyalar.isEmpty || !mounted) return;
    if (_aktarim != null) return _soyle(tx('Önceki aktarım sürüyor.'));
    _aktarimDur = false;
    final toplam = math.max(1, dosyalar.fold(0, (t, d) => t + d.boyut));
    final an = DateTime.now().microsecondsSinceEpoch;
    var giden = 0, panoda = false;
    String? klasor;
    try {
      for (final (i, d) in dosyalar.indexed) {
        final ne = dosyalar.length == 1
            ? tx('{ad} gönderiliyor', {'ad': d.ad})
            : tx('{ad} gönderiliyor ({n}/{t})', {
                'ad': d.ad,
                'n': i + 1,
                't': dosyalar.length,
              });
        setState(() => _aktarim = (ne, giden / toplam));
        final id = 'dosya-$an-${_gonderim++}';
        var sira = 0;
        await for (final (veri, son) in dosyaParcalari(d.oku())) {
          if (_aktarimDur || !mounted) return;
          final r = await widget.iste('dosya_parcasi', {
            'id': id,
            'grup': 'grup-$an',
            'ad': d.ad,
            'sira': sira++,
            'veri': base64Encode(veri),
            if (son) 'son': true,
            if (son && i == dosyalar.length - 1) 'panoya': true,
          });
          if (!mounted) return;
          giden += veri.length;
          setState(() => _aktarim = (ne, math.min(1, giden / toplam)));
          klasor = r['klasor'] as String? ?? klasor;
          panoda = r['panoda'] == true;
        }
      }
      _soyle(
        panoda
            ? tx(
                '{k} klasörüne kondu; istediğin klasörde Yapıştır da diyebilirsin.',
                {'k': klasor},
              )
            : tx('Bilgisayarda {k} klasörüne kondu.', {'k': klasor}),
      );
      _panoBilgisayarda = panoda;
    } catch (e) {
      _soyle(tx('Dosya gönderilemedi: {e}', {'e': e}));
    } finally {
      _aktarim = null;
      if (mounted) setState(() {});
    }
  }

  /// Az önce gönderilen dosya bilgisayarın panosunda: sıradaki Yapıştır,
  /// telefonun panosunu değil onu yapıştırır.
  bool _panoBilgisayarda = false;

  Future<void> _dosyaAl(List<dynamic> dosyalar) async {
    if (widget.dosyalar case final d?) {
      try {
        await d.al([
          for (final h in dosyalar.cast<Map>())
            (
              yol: '${h['yol']}',
              ad: '${h['ad']}',
              klasor: h['klasor'] == true,
              boyut: (h['boyut'] as num?)?.toInt() ?? 0,
            ),
        ]);
        return _soyle(
          tx('İndirilenler klasörüne iniyor.'),
          dugme: (tx('Göster'), () => unawaited(d.ac(context))),
        );
      } catch (e) {
        return _soyle('$e');
      }
    }
    final adres = widget.dosyaAdresi;
    if (adres == null || !mounted) return;
    if (_aktarim != null) return _soyle(tx('Önceki aktarım sürüyor.'));
    try {
      for (final (i, h) in dosyalar.indexed) {
        final d = (h as Map).cast<String, dynamic>();
        final ad = '${d['ad']}', yol = '${d['yol']}';
        final ne = tx('{ad} alınıyor ({n}/{t})', {
          'ad': ad,
          'n': i + 1,
          't': dosyalar.length,
        });
        setState(() => _aktarim = (ne, 0));
        final dosya = _indirme = Indirmeler.al(
          'masaustu|$yol',
          ad,
          boyut: (d['boyut'] as num?)?.toInt(),
        );
        void dinle() {
          if (mounted) setState(() => _aktarim = (ne, dosya.oran ?? 0));
        }

        dosya.addListener(dinle);
        final String inen;
        try {
          if (!Paylasim.destekleniyor) {
            await baskaUygulamadaAc(
              adres(yol, dosya.boyut),
              ad,
              anahtar: dosya.anahtar,
              boyut: dosya.boyut,
            );
            continue;
          }
          inen = await Indirmeler.indir(dosya, adres(yol, dosya.boyut));
        } finally {
          dosya.removeListener(dinle);
        }
        await Paylasim.indirilenlere(inen, ad);
        if (!mounted) return;
      }
      if (Paylasim.destekleniyor) {
        _soyle(tx('Telefonunun İndirilenler klasörüne kondu.'));
      }
    } on IndirmeIptal {
      // kullanıcı durdurdu
    } catch (e) {
      _soyle(tx('Dosya alınamadı: {e}', {'e': e}));
    } finally {
      _indirme = null;
      _aktarim = null;
      if (mounted) setState(() {});
    }
  }

  Widget _aktarimSeridi(ColorScheme r) => Material(
    color: r.surface,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _aktarim!.$1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                LinearProgressIndicator(value: _aktarim!.$2),
              ],
            ),
          ),
          IconButton(
            tooltip: tx('Durdur'),
            onPressed: () {
              _aktarimDur = true;
              _indirme?.durdur();
            },
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    ),
  );

  /// Bağlantının kendisi mi koptu (kendiliğinden düzelir), yoksa bilgisayar mı
  /// bir şey söyledi.
  static bool baglantiHatasi(String e) =>
      e.contains(tx('bağlı değil')) ||
      e.contains(tx('bağlantı koptu')) ||
      e.contains(tx('köprü yanıt vermedi'));

  void _kareyiKoy(ui.Image kare) {
    if (!mounted) return kare.dispose();
    final eski = _kare;
    setState(() {
      _kare = kare;
      _oran = kare.width / kare.height;
    });
    eski?.dispose();
  }

  /// Değişen parçaları elimizdeki görüntünün üstüne koyar; gelen veriyi (bayt)
  /// döner. Parça küçültülmüş gelmiş olabilir: boyu ayrıca yazar.
  Future<int> _parcalariKoy(List<Map<String, dynamic>> yanitlar) async {
    final son = yanitlar.last;
    final w = (son['genislik'] as num).toInt(),
        h = (son['yukseklik'] as num).toInt();
    final parcalar = [
      for (final r in yanitlar)
        ...(r['parcalar'] as List).cast<List<dynamic>>(),
    ];
    final boyut = parcalar.fold(0, (t, p) => t + (p[2] as String).length);
    final cozulen = List<ui.Image?>.filled(parcalar.length, null);
    // Aynı anda en çok dördü açılır: yetişemeyen telefonda çözülmüş resimler
    // belleği doldurmasın.
    var sirada = 0;
    Future<void> coz() async {
      while (sirada < parcalar.length) {
        final i = sirada++;
        cozulen[i] = await decodeImageFromList(
          base64Decode(parcalar[i][2] as String),
        );
      }
    }

    try {
      await Future.wait([for (var i = 0; i < 4; i++) coz()]);
    } catch (_) {
      for (final r in cozulen) {
        r?.dispose();
      }
      rethrow;
    }
    double sayi(List<dynamic> p, int i, num yoksa) =>
        ((p.length > i ? p[i] as num : yoksa)).toDouble();
    final resimler = [
      for (final (i, p) in parcalar.indexed)
        (
          cozulen[i]!,
          Rect.fromLTWH(
            sayi(p, 0, 0),
            sayi(p, 1, 0),
            sayi(p, 3, cozulen[i]!.width),
            sayi(p, 4, cozulen[i]!.height),
          ),
        ),
    ];
    final kayit = ui.PictureRecorder();
    final tuval = Canvas(kayit);
    final eski = _kare;
    if (yanitlar.first['tam'] != true && eski != null) {
      tuval.drawImage(eski, Offset.zero, Paint());
    }
    for (final (resim, yer) in resimler) {
      final asil = Size(resim.width.toDouble(), resim.height.toDouble());
      tuval.drawImageRect(
        resim,
        Offset.zero & asil,
        yer,
        Paint()
          ..filterQuality = asil == yer.size
              ? FilterQuality.none
              : FilterQuality.medium,
      );
    }
    final cizim = kayit.endRecording();
    final yeni = await cizim.toImage(w, h);
    cizim.dispose();
    for (final (resim, _) in resimler) {
      resim.dispose();
    }
    _im = son['im'] as String?;
    _kareyiKoy(yeni);
    return boyut;
  }

  void _ekranSec(Map<String, dynamic>? e) => setState(() {
    _ekranYeri = e;
    _im = null;
    _yakin = 1;
    _kay = Offset.zero;
    _imlec = _sonTik = const Offset(.5, .5);
    _akis?.dur();
  });

  void _kaliteSec(String v) {
    widget.ayarlar?.uzakKalite = v;
    setState(() {
      _kalite = v;
      if (v == 'oto') _duzey = 2;
    });
    _akis?.dur();
  }

  Future<void> _kontroluAc() async {
    try {
      await widget.iste('canli_masaustu_ac', const {});
      if (mounted) {
        setState(() {
          _lifeosKapali = false;
          _hata = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  // ------------------------------------------------------------- yerleşim

  Size _sigdir() {
    if (_alan.isEmpty) return const Size(1, 1);
    return _alan.width / _alan.height > _oran
        ? Size(_alan.height * _oran, _alan.height)
        : Size(_alan.width, _alan.width / _oran);
  }

  /// Masaüstünün ekrandaki yeri.
  Rect get resimYeri {
    final s = _sigdir() * _yakin;
    return Rect.fromCenter(
      center: _alan.center(Offset.zero) + _kay,
      width: s.width,
      height: s.height,
    );
  }

  void _sinirla() {
    _yakin = _yakin.clamp(1.0, 6.0);
    final s = _sigdir() * _yakin;
    final x = math.max(0.0, (s.width - _alan.width) / 2);
    final y = math.max(0.0, (s.height - _alan.height) / 2);
    _kay = Offset(_kay.dx.clamp(-x, x), _kay.dy.clamp(-y, y));
  }

  Offset _masaustunde(Offset ekran) {
    final r = resimYeri;
    return Offset(
      ((ekran.dx - r.left) / r.width).clamp(0.0, 1.0),
      ((ekran.dy - r.top) / r.height).clamp(0.0, 1.0),
    );
  }

  /// Fare kipinde yakınken görünüm imleci izler.
  void _imleciIzle() {
    final r = resimYeri;
    final p = r.topLeft + Offset(_imlec.dx * r.width, _imlec.dy * r.height);
    final guvenli = (Offset.zero & _alan).deflate(
      math.min(60, _alan.shortestSide / 4),
    );
    _kay += Offset(
      p.dx < guvenli.left
          ? guvenli.left - p.dx
          : p.dx > guvenli.right
          ? guvenli.right - p.dx
          : 0,
      p.dy < guvenli.top
          ? guvenli.top - p.dy
          : p.dy > guvenli.bottom
          ? guvenli.bottom - p.dy
          : 0,
    );
    _sinirla();
  }

  /// [nokta] (görünen ekranın 0…1'i) parmağın ve klavyenin üstünde kalacak
  /// biçimde yaklaşır.
  void _yaklas(Offset nokta, double yakin) {
    _yakin = math.max(_yakin, yakin);
    final s = _sigdir() * _yakin;
    _kay = Offset((.5 - nokta.dx) * s.width, (.5 - nokta.dy) * s.height);
    _sinirla();
  }

  // ------------------------------------------------------------- girdi

  void _yolla(List<List<Object>> olaylar) {
    for (final o in olaylar) {
      // Yoldayken biriken ardışık hareketlerin yalnız sonuncusu gider
      if (o.first == 'tasi' &&
          _kuyruk.isNotEmpty &&
          _kuyruk.last.first == 'tasi') {
        _kuyruk.last = o;
      } else {
        _kuyruk.add(o);
      }
    }
    if (!_gidiyor) unawaited(_bosalt());
  }

  /// Girdiler gönderilir. Akış varken yanıt beklenmez (her biri bir gidiş dönüş
  /// sürerdi): birkaçı birden yolda olur, köprü numaralarına göre işler.
  ///
  /// Hat koparsa yanıtı gelmeyen paketler numaralarıyla yeniden gider; köprü
  /// işlediğini ikinci kez işlemez. Kopma uzun sürerse gitmezler: geç kalan
  /// tıklama başka bir şeye basardı.
  Future<void> _bosalt() async {
    _gidiyor = true;
    try {
      while (_kuyruk.isNotEmpty || _yolda.any((p) => p.dondu)) {
        if (_yolda.any((p) => p.dondu)) {
          if (!await _yenidenYolla()) continue;
        }
        if (_kuyruk.isEmpty) continue;
        final n = math.min(100, _kuyruk.length);
        final p = _Paket(++_paketNo, _kuyruk.sublist(0, n));
        _kuyruk.removeRange(0, n);
        _yolda.add(p);
        final is_ = _paketYolla(p);
        if (_akis?.surdu != true) {
          await is_;
          continue;
        }
        unawaited(is_);
        while (_yolda.length >= _enCokYolda && !_yolda.any((p) => p.dondu)) {
          await (_yer = Completer<void>()).future;
        }
      }
    } finally {
      _gidiyor = false;
    }
  }

  static const _enCokYolda = 8;
  static const _girdiOmru = Duration(seconds: 5);
  final _girdiKimligi =
      '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 30)}';
  int _paketNo = 0;
  int _girdiYaniti = 0; // işlendiği bilinen son paket
  bool _numaraBilir = false; // köprü yinelenen paketi tanıyor (0.69+)
  final _yolda = <_Paket>[];
  Completer<void>? _yer;

  Future<void> _paketYolla(_Paket p) async {
    p.dondu = false;
    try {
      final r = await widget.iste('canli_masaustu_girdi', {
        'olaylar': p.olaylar,
        'akis': _girdiKimligi,
        'sira': p.no,
      });
      if (r['sira'] is int) _numaraBilir = true;
      _girdiYaniti = math.max(_girdiYaniti, p.no);
      _birakTekrar = false;
      _yolda.remove(p);
    } catch (e) {
      final ulasmadi = (e is KopruHatasi && e.ulasmadi) || baglantiHatasi('$e');
      if (ulasmadi) {
        p.dondu = true;
      } else {
        // Bilgisayar reddetti: yeniden gönderilmez, sonrakiler sürer.
        _yolda.remove(p);
        _birakanlar([p]);
        if (mounted && p.no > _girdiYaniti) setState(() => _hata = '$e');
      }
    }
    if (_yer case final y? when !y.isCompleted) y.complete();
    if (p.dondu && !_gidiyor) unawaited(_bosalt());
  }

  /// Kopan hattın geri getirdiği paketler. true: hat açık, sırayla sürülür.
  Future<bool> _yenidenYolla() async {
    // Aynı hattaki ötekiler de dönsün: sıra bozulmasın.
    for (var i = 0; i < 20 && _yolda.any((p) => !p.dondu); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final donen = _yolda.where((p) => p.dondu).toList();
    if (donen.isEmpty) return true;
    final eski =
        !_numaraBilir || !mounted || donen.first.saat.elapsed > _girdiOmru;
    if (eski) {
      _yolda.removeWhere(donen.contains);
      final yazilan = [...donen, _Paket(0, List.of(_kuyruk))];
      // Arada basılanlar da eskidi. Numara bilmeyen köprüde yalnız dönenler
      // düşer: işlenip işlenmedikleri bilinmez, iki kez tıklanmasın.
      if (_numaraBilir) _kuyruk.clear();
      _birakanlar(_numaraBilir ? yazilan : donen);
      return true;
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    for (final p in donen) {
      await _paketYolla(p);
      if (p.dondu) return false;
    }
    return true;
  }

  /// Düşen paketlerdeki bırakmalar bir kez daha gönderilir: düğme basılı kalmasın.
  void _birakanlar(List<_Paket> dusenler) {
    final birak = {
      for (final p in dusenler)
        for (final o in p.olaylar)
          if (o.first == 'birak') o[1],
    };
    if (birak.isEmpty || _birakTekrar) {
      _birakTekrar = false;
      return;
    }
    _birakTekrar = true;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 700), () {
        _yolla([
          for (final b in birak) ['birak', b],
        ]);
      }),
    );
  }

  List<Object> _tasi(Offset p) {
    _imlec = p;
    // Tek monitör görünüyorsa nokta onun içindedir; bilgisayar bütün masaüstünü bilir.
    double yer(String ad, double yoksa) =>
        (_ekranYeri?[ad] as num?)?.toDouble() ?? yoksa;
    return [
      'tasi',
      _yuvarla(yer('x', 0) + p.dx * yer('g', 1)),
      _yuvarla(yer('y', 0) + p.dy * yer('y2', 1)),
    ];
  }

  static double _yuvarla(double v) => (v * 100000).round() / 100000;

  void _tikla(Offset p, [String dugme = 'sol']) {
    _sonTik = p;
    if (_ipucu) _ipucunuKapat();
    _yolla([
      _tasi(p),
      ['bas', dugme],
      ['birak', dugme],
    ]);
  }

  void _birak() {
    _tutunma?.cancel();
    _tutunma = null;
    _yolla([
      ['birak', 'sol'],
    ]);
  }

  void _ipucunuKapat() {
    widget.ayarlar?.uzakIpucu = false;
    setState(() => _ipucu = false);
  }

  void _tus(String tus) {
    final d = [
      for (final t in ['ctrl', 'alt', 'shift', 'super'])
        if (_basiliTuslar.contains(t)) t,
    ];
    _yolla([
      [
        'tus',
        [...d, tus == '+' ? 'plus' : tus].join('+'),
      ],
    ]);
    if (d.isNotEmpty) setState(_basiliTuslar.clear);
  }

  void _yaz(String metin) {
    if (metin.isEmpty) return;
    if (_basiliTuslar.isNotEmpty && metin.characters.length == 1) {
      return _tus(metin == ' ' ? 'space' : metin);
    }
    _yolla([
      ['yaz', metin],
    ]);
  }

  void _yaziDegisti(String yeni) {
    final (sil, ekle) = yaziFarki(_oncekiYazi, yeni);
    if (sil > 0) {
      _yolla([
        for (var i = 0; i < sil; i++) ['tus', 'backspace'],
      ]);
    }
    _yaz(ekle);
    _oncekiYazi = yeni;
    if (yeni.isEmpty || yeni.length > 300) _yaziyiSifirla();
  }

  String _oncekiYazi = _bekci;

  void _yaziyiSifirla() {
    _oncekiYazi = _bekci;
    _yazi.value = const TextEditingValue(
      text: _bekci,
      selection: TextSelection.collapsed(offset: 1),
    );
  }

  void _klavyeDegis() {
    setState(() {
      _klavye = !_klavye;
      // Telefon dikeyken masaüstü küçücük: son dokunulan yere (yazı alanına) yaklaş.
      if (_klavye && _sigdir().width < 700 && _yakin < 1.8) _yaklas(_sonTik, 2);
    });
    if (_klavye) {
      _yaziyiSifirla();
      _yaziOdak.requestFocus();
    } else {
      _yaziOdak.unfocus();
      _basiliTuslar.clear();
    }
  }

  void _soyle(String m, {(String, VoidCallback)? dugme}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(m),
          duration: Duration(seconds: dugme == null ? 2 : 6),
          persist: false,
          action: dugme == null
              ? null
              : SnackBarAction(label: dugme.$1, onPressed: dugme.$2),
          // Alttaki düğmelerin üstünü kapatmasın.
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 72),
        ),
      );
  }

  /// Bilgisayarda seçili olanı kopyalar ve telefonun panosuna getirir.
  Future<void> _kopyala({bool terminal = false}) async {
    _tus(terminal ? 'ctrl+shift+c' : 'ctrl+c');
    _panoBilgisayarda = false;
    if (!_yeni) return;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    try {
      final r = await widget.iste('canli_masaustu_pano_al', {
        if (widget.dosyalar != null) 'yerinde': true,
      });
      final metin = r['metin'] as String? ?? '';
      final dosyalar = (r['dosyalar'] as List?) ?? const [];
      if (dosyalar.isNotEmpty && widget.dosyaAdresi != null) {
        return _soyle(
          tx('{n} dosya kopyalandı.', {'n': dosyalar.length}),
          dugme: (tx('Telefona al'), () => unawaited(_dosyaAl(dosyalar))),
        );
      }
      if (metin.isEmpty) return _soyle(tx('Bilgisayarın panosunda yazı yok.'));
      await Clipboard.setData(ClipboardData(text: metin));
      _soyle(tx('Kopyalandı; telefonunda da yapıştırabilirsin.'));
    } catch (e) {
      _soyle('$e');
    }
  }

  /// Telefonun panosundakini bilgisayarda imlecin olduğu yere yapıştırır;
  /// telefonda yazı yoksa bilgisayarın kendi panosunu.
  Future<void> _yapistir({bool terminal = false}) async {
    if (_panoBilgisayarda) {
      _panoBilgisayarda = false;
      return _tus('ctrl+v');
    }
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final metin = d?.text ?? '';
    if (metin.isEmpty) return _tus(terminal ? 'ctrl+shift+v' : 'ctrl+v');
    if (!_yeni) {
      return _yolla([
        ['yaz', metin],
      ]);
    }
    try {
      await widget.iste('canli_masaustu_pano_yaz', {
        'metin': metin,
        'yapistir': true,
        if (terminal) 'terminal': true,
      });
    } catch (e) {
      _soyle('$e');
    }
  }

  // ------------------------------------------------------------- gerçek klavye

  static final _ozelTuslar = {
    LogicalKeyboardKey.escape: 'esc',
    LogicalKeyboardKey.tab: 'tab',
    LogicalKeyboardKey.arrowLeft: 'left',
    LogicalKeyboardKey.arrowRight: 'right',
    LogicalKeyboardKey.arrowUp: 'up',
    LogicalKeyboardKey.arrowDown: 'down',
    LogicalKeyboardKey.home: 'home',
    LogicalKeyboardKey.end: 'end',
    LogicalKeyboardKey.pageUp: 'pageup',
    LogicalKeyboardKey.pageDown: 'pagedown',
    LogicalKeyboardKey.delete: 'delete',
    LogicalKeyboardKey.insert: 'insert',
    LogicalKeyboardKey.printScreen: 'printscreen',
    LogicalKeyboardKey.enter: 'enter',
    LogicalKeyboardKey.numpadEnter: 'enter',
    LogicalKeyboardKey.backspace: 'backspace',
    LogicalKeyboardKey.f1: 'f1',
    LogicalKeyboardKey.f2: 'f2',
    LogicalKeyboardKey.f3: 'f3',
    LogicalKeyboardKey.f4: 'f4',
    LogicalKeyboardKey.f5: 'f5',
    LogicalKeyboardKey.f6: 'f6',
    LogicalKeyboardKey.f7: 'f7',
    LogicalKeyboardKey.f8: 'f8',
    LogicalKeyboardKey.f9: 'f9',
    LogicalKeyboardKey.f10: 'f10',
    LogicalKeyboardKey.f11: 'f11',
    LogicalKeyboardKey.f12: 'f12',
  };

  /// Takılı ya da Bluetooth klavye (ve bilgisayardaki Atölye): tuşlar ve
  /// kısayollar olduğu gibi gider.
  KeyEventResult _gercekTus(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    final tus = _ozelTuslar[e.logicalKey], harf = e.character;
    final yazilabilir =
        harf != null && harf.isNotEmpty && harf.codeUnitAt(0) >= 32;
    // AltGr (Windows'ta Ctrl+Alt) bir harf üretir: kısayol değil, yazıdır.
    final altGr =
        yazilabilir &&
        k.isAltPressed &&
        harf != e.logicalKey.keyLabel.toLowerCase();
    final kisayol =
        !altGr && (k.isControlPressed || k.isAltPressed || k.isMetaPressed);
    final on = [
      if (k.isControlPressed) 'ctrl',
      if (k.isAltPressed) 'alt',
      if (k.isMetaPressed) 'super',
      if (k.isShiftPressed) 'shift',
    ];
    if (tus != null) {
      // Telefon klavyesi açıkken silme ve Enter'ı yazı alanı bildirir.
      if (_klavye && on.isEmpty && (tus == 'backspace' || tus == 'enter')) {
        return KeyEventResult.ignored;
      }
      _tus([...on, tus].join('+'));
      return KeyEventResult.handled;
    }
    if (kisayol) {
      final ad = e.logicalKey.keyLabel.toLowerCase();
      if (ad.characters.length != 1) return KeyEventResult.ignored;
      _tus([...on, ad == '+' ? 'plus' : ad].join('+'));
      return KeyEventResult.handled;
    }
    if (_klavye || !yazilabilir) return KeyEventResult.ignored;
    _yaz(harf);
    return KeyEventResult.handled;
  }

  // ------------------------------------------------------------- dokunma

  void _indi(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse) {
      _fareDugmesi = e.buttons;
      return _yolla([
        _tasi(_masaustunde(e.localPosition)),
        ['bas', _fareAdi(e.buttons)],
      ]);
    }
    _parmaklar[e.pointer] = e.localPosition;
    if (_parmaklar.length == 1) {
      _hareket = _Hareket.bekle;
      _bas = _onceki = e.localPosition;
      _tekerDikey = _tekerYatay = 0;
      _tutma?.cancel();
      _tutma = Timer(_basiliTut, () {
        if (_hareket != _Hareket.bekle) return;
        _hareket = _Hareket.uzun;
        _onceki = _parmaklar.values.firstOrNull ?? _bas;
        HapticFeedback.mediumImpact();
      });
    } else if (_parmaklar.length == 2 && _hareket != _Hareket.surukle) {
      _tutma?.cancel();
      _hareket = _Hareket.iki;
      final p = _parmaklar.values.toList();
      _ikiAra = math.max(1, (p[0] - p[1]).distance);
      _ikiOrta = _onceki = (p[0] + p[1]) / 2;
      _ikiYakin = _yakin;
      _ikiKay = _kay;
      _ikiTeker = null;
      _tekerDikey = _tekerYatay = 0;
    }
  }

  void _oynadi(PointerMoveEvent e) {
    if (e.kind == PointerDeviceKind.mouse) {
      return _yolla([_tasi(_masaustunde(e.localPosition))]);
    }
    if (!_parmaklar.containsKey(e.pointer)) return;
    _parmaklar[e.pointer] = e.localPosition;
    final p = e.localPosition;
    switch (_hareket) {
      case _Hareket.bekle:
        if ((p - _bas).distance < _kayma) return;
        _tutma?.cancel();
        _onceki = p;
        if (_fareKipi) {
          _hareket = _Hareket.imlec;
        } else {
          _hareket = _Hareket.kaydir;
          _yolla([_tasi(_masaustunde(_bas))]);
        }
      case _Hareket.imlec:
        _imleciOynat(p);
      case _Hareket.kaydir:
        _tekerle(p - _onceki);
        _onceki = p;
      case _Hareket.uzun:
        if ((p - _onceki).distance < _kayma / 2) return;
        _hareket = _Hareket.surukle;
        _yolla([
          if (!_fareKipi) _tasi(_masaustunde(_bas)),
          ['bas', 'sol'],
        ]);
        // Parmak durursa bilgisayar "telefon koptu" sanıp düğmeyi bırakmasın.
        _tutunma?.cancel();
        if (_yeni) {
          _tutunma = Timer.periodic(
            const Duration(seconds: 4),
            (_) => _yolla([
              ['tut'],
            ]),
          );
        }
        _surukle(p);
      case _Hareket.surukle:
        _surukle(p);
      case _Hareket.iki:
        if (_parmaklar.length >= 2) _ikiParmak();
      case _Hareket.yok || _Hareket.bitti:
        break;
    }
  }

  void _surukle(Offset p) {
    if (_fareKipi) return _imleciOynat(p);
    _yolla([_tasi(_masaustunde(p))]);
    _onceki = p;
  }

  void _imleciOynat(Offset p) {
    final d = p - _onceki;
    _onceki = p;
    // Hızlı parmak uzağa, yavaş parmak tam noktaya
    final hiz = (0.9 + d.distance / 14).clamp(0.9, 3.0);
    final r = resimYeri;
    setState(() {
      final y = Offset(
        (_imlec.dx + d.dx * hiz / r.width).clamp(0.0, 1.0),
        (_imlec.dy + d.dy * hiz / r.height).clamp(0.0, 1.0),
      );
      _yolla([_tasi(y)]);
      _imleciIzle();
    });
  }

  void _tekerle(Offset d) {
    _tekerDikey -= d.dy;
    _tekerYatay -= d.dx;
    final dikey = _tekerDikey ~/ _tekerAdimi;
    final yatay = _tekerYatay ~/ _tekerAdimi;
    if (dikey == 0 && yatay == 0) return;
    _tekerDikey -= dikey * _tekerAdimi;
    _tekerYatay -= yatay * _tekerAdimi;
    _yolla([
      ['teker', dikey, yatay],
    ]);
  }

  void _ikiParmak() {
    final p = _parmaklar.values.take(2).toList();
    final ara = math.max(1.0, (p[0] - p[1]).distance);
    final orta = (p[0] + p[1]) / 2;
    if (_ikiTeker == null) {
      final acildi = (ara - _ikiAra).abs(), gitti = (orta - _ikiOrta).distance;
      if (acildi < 18 && gitti < _kayma) return;
      // Fare kipinde birlikte kayan iki parmak kaydırır, açılan yakınlaştırır
      _ikiTeker = _fareKipi && gitti > acildi;
      _onceki = orta;
    }
    if (_ikiTeker!) {
      _tekerle(orta - _onceki);
      _onceki = orta;
      return;
    }
    setState(() {
      final merkez = _alan.center(Offset.zero);
      final z = (_ikiYakin * ara / _ikiAra).clamp(1.0, 6.0);
      // Parmakların altındaki nokta parmakların altında kalır
      _kay = orta - merkez - (_ikiOrta - merkez - _ikiKay) * (z / _ikiYakin);
      _yakin = z;
      _sinirla();
    });
  }

  void _kalkti(PointerEvent e) {
    if (e.kind == PointerDeviceKind.mouse) {
      if (_fareDugmesi == 0) return;
      _yolla([
        ['birak', _fareAdi(_fareDugmesi)],
      ]);
      _fareDugmesi = 0;
      return;
    }
    if (_parmaklar.remove(e.pointer) == null) return;
    _tutma?.cancel();
    final iptal = e is PointerCancelEvent;
    switch (_hareket) {
      case _Hareket.bekle when !iptal:
        _dokundu();
      case _Hareket.uzun when !iptal:
        _tikla(_fareKipi ? _imlec : _masaustunde(_bas), 'sag');
      case _Hareket.surukle:
        _birak();
      case _Hareket.iki when !iptal && _ikiTeker == null && _fareKipi:
        _tikla(_imlec, 'sag');
      default:
        break;
    }
    // İki parmaktan kalan tek parmak yeni bir hareket başlatmaz
    _hareket = _parmaklar.isEmpty ? _Hareket.yok : _Hareket.bitti;
  }

  void _dokundu() {
    if (_fareKipi) return _tikla(_imlec);
    var p = _bas;
    final simdi = DateTime.now();
    if (_sonDokunma case (final t, final o)
        when simdi.difference(t).inMilliseconds < 450 &&
            (o - p).distance < 30) {
      p = o; // ikinci dokunuş aynı noktaya: çift tıklama tutsun
    }
    _sonDokunma = (simdi, p);
    _tikla(_masaustunde(p));
  }

  static String _fareAdi(int b) => b & kSecondaryButton != 0
      ? 'sag'
      : b & kMiddleMouseButton != 0
      ? 'orta'
      : 'sol';

  // ------------------------------------------------------------- arayüz

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Focus(
          autofocus: true,
          onKeyEvent: _gercekTus,
          child: LayoutBuilder(
            builder: (context, k) {
              // Yatay telefonda yükseklik az: düğmeler üst çubukta, yazısız.
              final alcak = k.maxHeight < 480 && !_klavye;
              return Column(
                children: [
                  _ustCubuk(r, alcak),
                  if (_hata != null) _hataSeridi(r),
                  if (_kilitliPc && _hata == null) _kilitSeridi(r),
                  if (_aktarim != null) _aktarimSeridi(r),
                  Expanded(child: _ekran()),
                  if (_klavye) _tusSatiri(r),
                  if (!alcak && !_klavye) _altCubuk(r),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// En çok kullanılanlar: (simge, ad, ipucu, basılı mı, iş).
  List<(IconData, String, String, bool, VoidCallback)> get _dugmeler => [
    (
      Icons.keyboard_outlined,
      tx('Klavye'),
      tx('Klavyeyi aç ya da kapat'),
      _klavye,
      _klavyeDegis,
    ),
    (
      _fareKipi ? Icons.mouse : Icons.touch_app_outlined,
      _fareKipi ? tx('Fare') : tx('Dokunma'),
      _fareKipi
          ? tx('Fare kipi: ekran dokunmatik yüzey')
          : tx('Dokunma kipi: dokunduğun yer tıklanır'),
      _fareKipi,
      () {
        setState(() => _sonFareKipi = _fareKipi = !_fareKipi);
        _soyle(
          _fareKipi
              ? tx('Fare: parmağını kaydırınca imleç gider, dokununca tıklar.')
              : tx('Dokunma: dokunduğun yer tıklanır.'),
        );
      },
    ),
    (
      Icons.copy_outlined,
      tx('Kopyala'),
      tx('Seçileni kopyala, telefona getir'),
      false,
      _kopyala,
    ),
    (
      Icons.content_paste,
      tx('Yapıştır'),
      tx('Telefondakini bilgisayara yapıştır'),
      false,
      _yapistir,
    ),
    if (_yeni)
      (
        Icons.attach_file,
        tx('Dosya'),
        tx('Dosya gönder ya da al'),
        false,
        _dosyaMenusu,
      ),
  ];

  Widget _altCubuk(ColorScheme r) => Material(
    color: r.surface,
    child: Row(
      children: [
        for (final (simge, ad, ipucu, basili, is_) in _dugmeler)
          Expanded(
            child: Tooltip(
              message: ipucu,
              child: InkWell(
                onTap: is_,
                child: SizedBox(
                  height: 56,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(simge, color: basili ? r.primary : r.onSurface),
                      Text(
                        ad,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: basili ? r.primary : r.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _ustCubuk(ColorScheme r, bool dugmeler) => SizedBox(
    height: 48,
    child: Material(
      color: r.surface,
      // Dar ekranda (katlı telefon, klavye açıkken) hepsi sığsın.
      child: IconButtonTheme(
        data: IconButtonThemeData(
          style: _alan.width < 560
              ? IconButton.styleFrom(
                  minimumSize: const Size(40, 48),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )
              : null,
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: tx('Geri'),
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(
              child: Text(
                widget.baslik,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (_yakin > 1.01)
              IconButton(
                tooltip: tx('Ekrana sığdır'),
                onPressed: () => setState(() {
                  _yakin = 1;
                  _kay = Offset.zero;
                }),
                icon: const Icon(Icons.zoom_out_map),
              ),
            if (_sesVar)
              IconButton(
                tooltip: _ses
                    ? tx('Bilgisayarın sesini kapat')
                    : tx('Bilgisayarın sesini duy'),
                onPressed: _sesDegis,
                icon: Icon(
                  _ses ? Icons.volume_up : Icons.volume_off_outlined,
                  color: _ses ? r.primary : null,
                ),
              ),
            if (_ekranlar.length > 1)
              PopupMenuButton<int>(
                tooltip: tx('Ekran seç'),
                icon: const Icon(Icons.monitor),
                initialValue: _ekranYeri == null
                    ? -1
                    : _ekranlar.indexOf(_ekranYeri!),
                onSelected: (i) => _ekranSec(i < 0 ? null : _ekranlar[i]),
                itemBuilder: (_) => [
                  PopupMenuItem(value: -1, child: Text(tx('Bütün ekranlar'))),
                  for (final (i, e) in _ekranlar.indexed)
                    PopupMenuItem(
                      value: i,
                      child: Text(
                        tx('{n}. ekran ({ad})', {'n': i + 1, 'ad': e['ad']}),
                      ),
                    ),
                ],
              ),
            if (dugmeler || _klavye)
              for (final (simge, _, ipucu, basili, is_)
                  in _alan.width < 560
                      ? [_dugmeler[0], _dugmeler[2], _dugmeler[3]]
                      : _dugmeler)
                IconButton(
                  tooltip: ipucu,
                  isSelected: basili,
                  onPressed: is_,
                  icon: Icon(simge, color: basili ? r.primary : null),
                ),
            PopupMenuButton<String>(
              tooltip: tx('Diğer'),
              onSelected: _menu,
              itemBuilder: (_) => [
                for (final (v, ad) in [
                  ('super', tx('Başlat menüsü')),
                  ('alt+tab', tx('Pencere değiştir (Alt+Tab)')),
                  ('alt+f4', tx('Pencereyi kapat (Alt+F4)')),
                  ('ctrl+z', tx('Geri al (Ctrl+Z)')),
                  ('t-kopyala', tx('Terminalden kopyala')),
                  ('t-yapistir', tx('Terminale yapıştır')),
                ])
                  PopupMenuItem(value: v, child: Text(ad)),
                const PopupMenuDivider(),
                for (final (v, ad) in [
                  ('oto', tx('Görüntü: kendiliğinden')),
                  ('net', tx('Görüntü: en net')),
                  ('tasarruf', tx('Görüntü: az veri')),
                ])
                  CheckedPopupMenuItem(
                    value: 'kalite-$v',
                    checked: _kalite == v,
                    child: Text(ad),
                  ),
                const PopupMenuDivider(),
                if (_yeni)
                  PopupMenuItem(
                    value: 'kilitle',
                    child: Text(tx('Bilgisayarı kilitle')),
                  ),
                PopupMenuItem(
                  value: 'yardim',
                  child: Text(tx('Nasıl kullanılır')),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  void _menu(String v) {
    if (v.startsWith('kalite-')) return _kaliteSec(v.substring(7));
    switch (v) {
      case 't-kopyala':
        unawaited(_kopyala(terminal: true));
      case 't-yapistir':
        unawaited(_yapistir(terminal: true));
      case 'yardim':
        _yardim();
      case 'kilitle':
        unawaited(() async {
          try {
            await widget.iste('canli_masaustu_kilitle', const {});
            if (mounted) setState(() => _kilitliPc = true);
          } catch (e) {
            _soyle('$e');
          }
        }());
      default:
        _tus(v);
    }
  }

  Widget _kilitSeridi(ColorScheme r) => Material(
    color: r.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              tx('Bilgisayar kilitli: parolanı yazıp Enter\'a bas.'),
              style: TextStyle(color: r.onSecondaryContainer),
            ),
          ),
          if (!_klavye)
            TextButton(onPressed: _klavyeDegis, child: Text(tx('Klavye'))),
          IconButton(
            tooltip: tx('Kapat'),
            onPressed: () => setState(() => _kilitliPc = false),
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    ),
  );

  Widget _hataSeridi(ColorScheme r) => Material(
    color: r.errorContainer,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(_hata!, style: TextStyle(color: r.onErrorContainer)),
          ),
          if (_lifeosKapali)
            FilledButton(
              onPressed: _kontroluAc,
              child: Text(tx('Bilgisayar kontrolünü aç')),
            ),
          if (_durduruldu)
            FilledButton(
              onPressed: () => _hazirla(yeniden: true),
              child: Text(tx('Yeniden bağlan')),
            ),
        ],
      ),
    ),
  );

  Widget _ekran() => LayoutBuilder(
    builder: (context, k) {
      if (k.biggest != _alan) {
        final kisaldi = k.biggest.height < _alan.height - 60;
        _alan = k.biggest;
        _sinirla();
        // Telefonun klavyesi çıktı: yazılan yer altında kalmasın.
        if (_klavye && kisaldi && _yakin > 1) _yaklas(_sonTik, _yakin);
      }
      final yer = resimYeri;
      final kare = _kare;
      return Listener(
        key: const ValueKey('uzak-ekran'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: _indi,
        onPointerMove: _oynadi,
        onPointerUp: _kalkti,
        onPointerCancel: _kalkti,
        onPointerHover: (e) {
          if (e.kind == PointerDeviceKind.mouse) {
            _yolla([_tasi(_masaustunde(e.localPosition))]);
          }
        },
        onPointerSignal: (e) {
          if (e is PointerScrollEvent) _tekerle(-e.scrollDelta / 2);
        },
        child: ClipRect(
          child: Stack(
            children: [
              const SizedBox.expand(),
              if (kare == null)
                const Center(child: CircularProgressIndicator())
              else
                Positioned.fromRect(
                  rect: yer,
                  child: RawImage(
                    image: kare,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.medium,
                    opacity: AlwaysStoppedAnimation(_kopuk ? .4 : 1),
                  ),
                ),
              if (_doku case final d? when !(_akis != null && _videoOrtulu))
                Positioned.fromRect(
                  rect: yer,
                  child: Texture(textureId: d),
                ),
              if (_fareKipi && kare != null)
                Positioned(
                  left: yer.left + _imlec.dx * yer.width - 9,
                  top: yer.top + _imlec.dy * yer.height - 9,
                  child: IgnorePointer(
                    // Görüntü yoldayken de imlecin yeri hemen belli olsun
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: .25),
                        border: Border.all(
                          color: const Color(0xFF6366F1),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_klavye) _gizliYazi(),
              if (_ipucu && kare != null)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 12,
                  child: _ipucuKarti(),
                ),
            ],
          ),
        ),
      );
    },
  );

  /// İlk açılışta bir kez: üç hareket yeter.
  Widget _ipucuKarti() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (simge, ad) in [
                (
                  Icons.touch_app_outlined,
                  tx('Dokun: tıkla · basılı tut: sağ tık'),
                ),
                (Icons.swipe_vertical, tx('Kaydır: sayfa kayar')),
                (Icons.pinch, tx('İki parmak: yakınlaştır ve gez')),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(simge, size: 20),
                      const SizedBox(width: 12),
                      Expanded(child: Text(ad)),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _ipucunuKapat,
                  child: Text(tx('Anladım')),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Telefon klavyesinin yazdığı görünmez alan: her değişiklik anında gider.
  Widget _gizliYazi() => Positioned(
    left: 0,
    top: 0,
    width: 1,
    height: 1,
    child: Opacity(
      opacity: 0,
      child: TextField(
        controller: _yazi,
        focusNode: _yaziOdak,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.visiblePassword,
        textInputAction: TextInputAction.none,
        onChanged: _yaziDegisti,
        onEditingComplete: () {}, // odak kalsın
        onSubmitted: (_) {
          _tus('enter');
          _yaziyiSifirla();
        },
      ),
    ),
  );

  Widget _tusSatiri(ColorScheme r) => Material(
    color: r.surface,
    child: SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        children: [
          for (final (t, ad) in const [
            ('ctrl', 'Ctrl'),
            ('alt', 'Alt'),
            ('shift', 'Shift'),
            ('super', 'Win'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: FilterChip(
                label: Text(ad),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                selected: _basiliTuslar.contains(t),
                onSelected: (v) => setState(
                  () => v ? _basiliTuslar.add(t) : _basiliTuslar.remove(t),
                ),
              ),
            ),
          for (final (t, ad) in [
            ('enter', '⏎'),
            ('esc', 'Esc'),
            ('tab', 'Tab'),
            ('left', '←'),
            ('up', '↑'),
            ('down', '↓'),
            ('right', '→'),
            ('delete', 'Del'),
            ('home', 'Home'),
            ('end', 'End'),
            ('pageup', 'PgUp'),
            ('pagedown', 'PgDn'),
            ('insert', 'Ins'),
            ('printscreen', 'PrtSc'),
            for (var i = 1; i <= 12; i++) ('f$i', 'F$i'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: ActionChip(
                label: Text(ad),
                visualDensity: VisualDensity.compact,
                onPressed: () => _tus(t),
              ),
            ),
        ],
      ),
    ),
  );

  void _yardim() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tx('Nasıl kullanılır')),
      content: SingleChildScrollView(
        child: Text(
          tx(
            'Dokunma kipi\n'
            '• Dokun: tıkla · iki kez dokun: çift tıkla\n'
            '• Parmağını kaydır: sayfayı kaydır\n'
            '• Basılı tut: sağ tık · basılı tutup çek: sürükle\n'
            '• İki parmak: yakınlaştır ve gez\n\n'
            'Fare kipi (küçük düğmeler için)\n'
            '• Parmağını kaydır: imleci götür · dokun: tıkla\n'
            '• Basılı tutup çek: sürükle · iki parmakla dokun: sağ tık\n'
            '• İki parmakla kaydır: sayfayı kaydır · aç: yakınlaştır\n\n'
            'Klavye: yazdığın her harf anında gider. Ctrl, Alt, Shift ve Win '
            'bir sonraki tuşla birlikte basılır.\n\n'
            'Kopyala, bilgisayarda seçili yazıyı telefonuna da getirir. Yapıştır, '
            'telefonundakini bilgisayara yapıştırır. Terminalde Diğer menüsündekileri kullan.\n\n'
            'Dosya: telefondan gönderdiğin bilgisayarın İndirilenler klasörüne konur. Bilgisayardaki '
            'dosyayı seçip Kopyala dersen telefona alabilirsin. Bölünmüş ekranda dosyayı sürükleyip '
            'bilgisayarın üstüne de bırakabilirsin.',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Tamam')),
        ),
      ],
    ),
  );
}

/// Uzak masaüstüne giden bir girdi paketi.
class _Paket {
  _Paket(this.no, this.olaylar);
  final int no;
  final List<List<Object>> olaylar;
  final saat = Stopwatch()..start();

  /// Yanıtı gelmeden hat koptu: işlendi mi bilinmiyor.
  bool dondu = false;
}
