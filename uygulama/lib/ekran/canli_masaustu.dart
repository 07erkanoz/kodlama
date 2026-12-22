import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../arayuz/tam_ekran.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/kilit.dart';
import '../servis/kopru_istemci.dart';

/// Köprüye tek istek: `canli_masaustu_kare`, `canli_masaustu_girdi`…
typedef UzakIstek = Future<Map<String, dynamic>> Function(
  String op,
  Map<String, dynamic> arg,
);

/// Uzak masaüstünün açılabileceği yer: başka bir makinenin köprüsüne bağlıyken.
bool uzakMasaustuVar(Calisma c) => c.yetenek('canli_girdi') && c.profil != null;

Future<void> uzakMasaustunuAc(BuildContext context, Calisma c) async {
  final izin =
      await (Kilit.ornek?.dogrula(tx('Uzak masaüstünü aç')) ??
          Future.value(true));
  if (!izin || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => CanliMasaustu(
        baslik: c.kopruEtiketi,
        iste: (op, arg) => c.istemci.iste(op, arg),
      ),
    ),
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

/// Köprünün makinesinin masaüstü, canlı: telefondan görülür ve kullanılır.
///
/// Dokunma kipi: dokun = tıkla, kaydır = kaydır, basılı tut = sağ tık, basılı
/// tutup çek = sürükle, iki parmak = yakınlaştır ve gez. Fare kipi: ekran bir
/// dokunmatik yüzeydir (küçük düğmeler için). Yazılan her harf anında gider.
class CanliMasaustu extends StatefulWidget {
  const CanliMasaustu({super.key, required this.baslik, required this.iste});
  final String baslik;
  final UzakIstek iste;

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
  bool _calisiyor = true, _onde = true;
  int _duzey = 2; // görüntü düzeyi: bağlantının hızına göre iner çıkar
  bool _netlestir = false; // ekran duruldu: bir kez en net hâli istenir
  static const _duzeyler = [(0.5, 42), (0.75, 52), (1.0, 60), (1.0, 72)];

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
  Offset _imlec = const Offset(.5, .5); // masaüstünün 0…1'i

  // --- girdi kuyruğu: biri yoldayken gelenler birikir, sırası bozulmaz
  final _kuyruk = <List<Object>>[];
  bool _gidiyor = false;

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
    unawaited(_goruntuDongusu());
  }

  @override
  void dispose() {
    _calisiyor = false;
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
  }

  // ------------------------------------------------------------- görüntü

  (int, int) _istenen() {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    final tam = _sigdir().width * _yakin * dpr;
    final (olcek, kalite) = _netlestir ? (1.0, 82) : _duzeyler[_duzey];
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
      if (!_onde || _lifeosKapali) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        continue;
      }
      final (en, kalite) = _istenen();
      final saat = Stopwatch()..start();
      try {
        final r = await widget.iste('canli_masaustu_kare', {
          'en': en,
          'kalite': kalite,
          'son': ?_im,
          'bekle': 1000,
        });
        if (!mounted) return;
        if (r['ayni'] == true) {
          if (!_netlestir) _netlestir = true;
        } else {
          final onceki = _im?.split('-').first;
          _im = r['im'] as String?;
          if (_im?.split('-').first != onceki) _netlestir = false;
          final kare = await decodeImageFromList(
            base64Decode(r['veri'] as String),
          );
          if (!mounted) {
            kare.dispose();
            return;
          }
          final eski = _kare;
          setState(() {
            _kare = kare;
            _oran = kare.width / kare.height;
          });
          eski?.dispose();
          final ms = saat.elapsedMilliseconds;
          if (ms > 450 && _duzey > 0) _duzey--;
          if (ms < 130 && _duzey < _duzeyler.length - 1) _duzey++;
        }
        if (_hata != null) setState(() => _hata = null);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _hata = '$e';
          _lifeosKapali =
              e is KopruHatasi && e.ayrinti?['lifeos_kapali'] == true;
        });
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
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

  Future<void> _bosalt() async {
    _gidiyor = true;
    while (_kuyruk.isNotEmpty) {
      final n = math.min(100, _kuyruk.length);
      final paket = _kuyruk.sublist(0, n);
      _kuyruk.removeRange(0, n);
      try {
        await widget.iste('canli_masaustu_girdi', {'olaylar': paket});
      } catch (e) {
        _kuyruk.clear();
        if (mounted) setState(() => _hata = '$e');
      }
    }
    _gidiyor = false;
  }

  List<Object> _tasi(Offset p) {
    _imlec = p;
    return ['tasi', _yuvarla(p.dx), _yuvarla(p.dy)];
  }

  static double _yuvarla(double v) => (v * 100000).round() / 100000;

  void _tikla(Offset p, [String dugme = 'sol']) => _yolla([
    _tasi(p),
    ['bas', dugme],
    ['birak', dugme],
  ]);

  void _birak() => _yolla([
    ['birak', 'sol'],
  ]);

  void _tus(String tus) {
    final d = [
      for (final t in ['ctrl', 'alt', 'shift', 'super'])
        if (_basiliTuslar.contains(t)) t,
    ];
    _yolla([
      [
        'tus',
        [...d, tus].join('+'),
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
    setState(() => _klavye = !_klavye);
    if (_klavye) {
      _yaziyiSifirla();
      _yaziOdak.requestFocus();
    } else {
      _yaziOdak.unfocus();
      _basiliTuslar.clear();
    }
  }

  Future<void> _panoyuYaz() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (d?.text case final t? when t.isNotEmpty) {
      _yolla([
        ['yaz', t],
      ]);
    }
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
        child: Column(
          children: [
            _ustCubuk(r),
            if (_hata != null) _hataSeridi(r),
            Expanded(child: _ekran()),
            if (_klavye) _tusSatiri(r),
          ],
        ),
      ),
    );
  }

  Widget _ustCubuk(ColorScheme r) => SizedBox(
    height: 46,
    child: Material(
      color: r.surface,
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
          IconButton(
            tooltip: _fareKipi
                ? tx('Fare kipi: ekran dokunmatik yüzey')
                : tx('Dokunma kipi: dokunduğun yer tıklanır'),
            isSelected: _fareKipi,
            onPressed: () => setState(() {
              _sonFareKipi = _fareKipi = !_fareKipi;
            }),
            icon: const Icon(Icons.touch_app_outlined),
            selectedIcon: Icon(Icons.mouse, color: r.primary),
          ),
          IconButton(
            tooltip: tx('Klavye'),
            isSelected: _klavye,
            onPressed: _klavyeDegis,
            icon: const Icon(Icons.keyboard_outlined),
            selectedIcon: Icon(Icons.keyboard, color: r.primary),
          ),
          PopupMenuButton<String>(
            tooltip: tx('Diğer'),
            onSelected: (v) => switch (v) {
              'pano' => unawaited(_panoyuYaz()),
              'yardim' => _yardim(),
              _ => _tus(v),
            },
            itemBuilder: (_) => [
              for (final (v, ad) in [
                ('super', tx('Başlat menüsü')),
                ('alt+tab', tx('Pencere değiştir (Alt+Tab)')),
                ('alt+f4', tx('Pencereyi kapat (Alt+F4)')),
                ('ctrl+c', tx('Kopyala (Ctrl+C)')),
                ('ctrl+v', tx('Yapıştır (Ctrl+V)')),
                ('ctrl+z', tx('Geri al (Ctrl+Z)')),
                ('pano', tx('Telefondaki panoyu yaz')),
                ('yardim', tx('Nasıl kullanılır')),
              ])
                PopupMenuItem(value: v, child: Text(ad)),
            ],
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
        ],
      ),
    ),
  );

  Widget _ekran() => LayoutBuilder(
    builder: (context, k) {
      if (k.biggest != _alan) {
        _alan = k.biggest;
        _sinirla();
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
                  ),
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
            ],
          ),
        ),
      );
    },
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
            'bir sonraki tuşla birlikte basılır.',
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
