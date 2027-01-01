import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../dil/dil.dart';
import '../../model/is_durumu.dart';
import '../tema.dart';
import 'agac_sahnesi.dart';
import 'akis_sahnesi.dart';
import 'ebru_sahnesi.dart';
import 'fabrika_sahnesi.dart';
import 'foto_sahne.dart';

/// Çalışma alanının animasyonları. Kullanıcı ekranın üstünden ya da
/// Ayarlar'dan seçer; hepsi aynı canlı işleri gösterir.
enum SahneTuru {
  agac(Icons.park_outlined, 'assets/sahne/agac_ana.webp'),
  fabrika(
    Icons.precision_manufacturing_outlined,
    'assets/sahne/fabrika_ana.webp',
  ),
  ebru(Icons.local_florist_outlined, 'assets/sahne/ebru_ana.webp'),
  sehir(Icons.apartment_rounded, 'assets/sahne/sehir_ana.webp'),
  akis(Icons.account_tree_outlined, 'assets/sahne/akis_ana.webp');

  const SahneTuru(this.simge, this.resim);
  final IconData simge;

  /// Seçim kartındaki küçük resim.
  final String resim;

  String get ad => switch (this) {
    agac => tx('Ağaç'),
    fabrika => tx('Fabrika'),
    ebru => tx('Ebru'),
    sehir => tx('Şehir'),
    akis => tx('İş akışı'),
  };

  String get aciklama => switch (this) {
    agac => tx('Her proje bir ağaç, her ajan dalını büyüten bir kuş'),
    fabrika => tx('Robot kolları işi tuğla tuğla kurar'),
    ebru => tx('Her iş suda açılan bir çiçek'),
    sehir => tx('Her iş, ilerledikçe yükselen bir bina'),
    akis => tx('Ajanlar arasında akan işler ve dosyalar'),
  };

  static SahneTuru bul(String ad) =>
      values.where((x) => x.name == ad).firstOrNull ?? agac;

  /// Sahneyi kurar; fotoğraflı olan yüklenirken beklenir.
  Future<SahneOyunu> kur() async => switch (this) {
    agac => await AgacOyunu.yukle(),
    fabrika => FabrikaOyunu(),
    ebru => EbruOyunu(),
    sehir => await FotoOyunu.yukle(),
    akis => AkisOyunu(),
  };
}

/// Sahnede ajanın rengi: onaylanan fotoğraflardaki ışıklar.
Color sahneRengi(String ajan) => switch (ajan) {
  'claude' => const Color(0xFFFF7A2E),
  'codex' => const Color(0xFF2EE26B),
  'agy' => const Color(0xFF3D7BFF),
  'gemini' => const Color(0xFFA45CFF),
  'opencode' => const Color(0xFFF2D04A),
  'kendi' => const Color(0xFF35D0D6),
  _ => Tema.ajanRengi(ajan),
};

const sahneZemini = Color(0xFF030304);
const bekleyenRenk = Color(0xFFFFB547);
const hataRengi = Color(0xFFFF5A5A);

String halAdi(IsHali h) => switch (h) {
  IsHali.calisiyor => tx('çalışıyor'),
  IsHali.dusunuyor => tx('düşünüyor'),
  IsHali.bekliyor => tx('izin bekliyor'),
  IsHali.hata => tx('takıldı'),
  IsHali.bitti => tx('bitti'),
};

/// Sahnedeki bir işin ekrandaki yeri (adını yazmak ve dokunmak için).
class IsYeri {
  const IsYeri(this.is_, this.etiket, this.alan);
  final AjanIsi is_;
  final Offset etiket;
  final Rect alan;
}

/// Bir sahnenin canlı hâli: işleri alır, zamanla ilerler, çizer.
abstract class SahneOyunu extends ChangeNotifier {
  IsTablosu tablo = IsTablosu.bos;
  double zaman = 0;

  /// Üstteki düğmelerin kapladığı yükseklik; çizim ona girmesin.
  double ustPay = 0;

  /// Alttaki izin kartının kapladığı yükseklik.
  double altPay = 0;

  /// İşlerin adı yazılsın mı.
  bool etiketler = true;

  /// Kullanıcının dokunduğu iş: kamera ona yaklaşır.
  String? secili;

  /// Tablo değişti, yerleşim daha hesaplanmadı: çizimden önce ilerletilir.
  bool taze = false;

  @mustCallSuper
  void ver(IsTablosu t) {
    tablo = t;
    taze = true;
  }

  void ilerle(double dt, Size boyut);
  void ciz(Canvas canvas, Size boyut);

  /// Bir şey hareket ediyor mu; etmiyorsa kare sayısı düşer (pil).
  bool get canli => tablo.isler.any((x) => x.hal != IsHali.bitti);

  /// Hiçbir iş sürmezken iki kare arası (mikrosaniye).
  int get bosAra => 120000;
  List<IsYeri> yerler(Size boyut);

  void surukle(Offset d, double olcek, Offset nokta, Size boyut) {}
  void birak() {}
  void yenile() => notifyListeners();
}

/// Seçili sahneyi yükler, canlı tutar ve bırakır. Bellekte yalnız ekrandaki
/// sahnenin fotoğrafları durur.
class SahneGorunumu extends StatefulWidget {
  const SahneGorunumu({
    super.key,
    required this.tur,
    required this.tablo,
    this.dokunuldu,
    this.etiketler = true,
    this.ustPay = 0,
    this.altPay = 0,
  });

  final SahneTuru tur;
  final IsTablosu tablo;
  final void Function(AjanIsi?)? dokunuldu;
  final bool etiketler;
  final double ustPay, altPay;

  @override
  State<SahneGorunumu> createState() => SahneGorunumuState();
}

class SahneGorunumuState extends State<SahneGorunumu>
    with SingleTickerProviderStateMixin {
  SahneOyunu? oyun;
  String? _hata;
  int _no = 0;
  late final _ticker = createTicker(_tik);
  Duration _son = Duration.zero;
  Size _boyut = Size.zero;
  late final AppLifecycleListener _yasam;

  @override
  void initState() {
    super.initState();
    _yasam = AppLifecycleListener(
      onHide: () => _gizle(true),
      onShow: () => _gizle(false),
    );
    SchedulerBinding.instance.addTimingsCallback(_sureler);
    _kur();
  }

  void _gizle(bool g) {
    _gizli = g;
    _bekle?.cancel();
    g ? _ticker.stop() : _uyan();
  }

  /// İki kare arasında ekrandan kare istenmez; yoksa sahne yavaşken bile
  /// telefon saniyede 60-120 kez uyanırdı.
  bool _gizli = false;
  Timer? _bekle;
  void _uyan() {
    if (mounted && !_gizli && !_ticker.isActive) _ticker.start();
  }

  Future<void> _kur() async {
    final no = ++_no;
    _uyan();
    try {
      final o = await widget.tur.kur();
      if (!mounted || no != _no) return o.dispose();
      o.ver(widget.tablo);
      final eski = oyun;
      setState(() {
        oyun = o;
        _hata = null;
      });
      // Eski sahnenin fotoğrafları son karesi çizildikten sonra bırakılır.
      WidgetsBinding.instance.addPostFrameCallback((_) => eski?.dispose());
    } catch (e) {
      if (!mounted || no != _no) return;
      if (oyun == null) _ticker.stop();
      setState(() => _hata = '$e');
    }
  }

  @override
  void didUpdateWidget(SahneGorunumu o) {
    super.didUpdateWidget(o);
    oyun?.ver(widget.tablo);
    if (o.tur != widget.tur) _kur();
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_sureler);
    _yasam.dispose();
    _bekle?.cancel();
    _ticker.dispose();
    oyun?.dispose();
    super.dispose();
  }

  /// Zorlanan cihazda kare sayısı kendiliğinden düşer (30 → 20 → 12).
  double _cizim = 0;
  int _ara = 32000;
  void _sureler(List<FrameTiming> l) {
    for (final x in l) {
      final ms = x.rasterDuration.inMicroseconds / 1000;
      _cizim = _cizim == 0 ? ms : _cizim * .95 + ms * .05;
    }
    _ara = _cizim > 34
        ? 82000
        : _cizim > 18
        ? 49000
        : _cizim < 12
        ? 32000
        : _ara;
  }

  void _tik(Duration _) {
    final o = oyun;
    // Durup yeniden başlayan sayaç sıfırlanır; karenin kendi saati sıfırlanmaz.
    final d = SchedulerBinding.instance.currentFrameTimeStamp;
    if (o == null || _boyut.width < 40 || _boyut.height < 40) {
      _son = d;
      return;
    }
    final sakin = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // Çalışırken 30, boştayken 8 kare: telefon ısınmasın, pil gitmesin.
    final ara = sakin
        ? 120000
        : o.canli
        ? _ara
        : math.max(_ara, o.bosAra);
    final gecen = (d - _son).inMicroseconds;
    if (gecen < ara) return;
    _son = d;
    o
      ..taze = false
      ..ilerle((gecen / 1e6).clamp(0.0, .2), _boyut)
      ..yenile();
    _ticker.stop();
    _bekle?.cancel();
    _bekle = Timer(Duration(microseconds: ara - 10000), _uyan);
  }

  void _dokun(Offset n) {
    final o = oyun;
    if (o == null) return;
    IsYeri? y;
    for (final x in o.yerler(_boyut)) {
      if (x.alan.contains(n) &&
          (y == null ||
              x.alan.width * x.alan.height < y.alan.width * y.alan.height)) {
        y = x;
      }
    }
    final yeni = y == null || o.secili == y.is_.kimlik ? null : y.is_;
    o.secili = yeni?.kimlik;
    widget.dokunuldu?.call(yeni);
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: sahneZemini,
    child: LayoutBuilder(
      builder: (context, k) {
        _boyut = k.biggest;
        // Alçak pencerede payların toplamı sahneye yer bırakmayabilir.
        final h = _boyut.height, t = widget.ustPay + widget.altPay;
        final enAz = math.min(120.0, h * .6);
        final pay = t > 0 && h - t < enAz ? (h - enAz) / t : 1.0;
        sahneYazisi = DefaultTextStyle.of(context).style.fontFamily;
        final o = oyun
          ?..ustPay = widget.ustPay * pay
          ..altPay = widget.altPay * pay
          ..etiketler = widget.etiketler;
        if (o == null) {
          return Center(
            child: _hata == null
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      tx('Animasyon açılamadı: {e}', {'e': _hata}),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
          );
        }
        return Listener(
          onPointerSignal: (e) =>
              GestureBinding.instance.pointerSignalResolver.register(e, (e) {
                if (e is PointerScrollEvent) {
                  o
                    ..surukle(
                      Offset.zero,
                      e.scrollDelta.dy > 0 ? .9 : 1.1,
                      e.localPosition,
                      _boyut,
                    )
                    ..birak();
                }
              }),
          child: GestureDetector(
            onTapUp: (d) => _dokun(d.localPosition),
            onScaleStart: (_) => _olcek = 1,
            onScaleUpdate: (d) {
              o.surukle(
                d.focalPointDelta,
                d.scale / _olcek,
                d.localFocalPoint,
                _boyut,
              );
              _olcek = d.scale;
            },
            onScaleEnd: (_) => o.birak(),
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _Ressam(o, widget.etiketler),
                size: Size.infinite,
              ),
            ),
          ),
        );
      },
    ),
  );

  double _olcek = 1;
}

class _Ressam extends CustomPainter {
  _Ressam(this.o, this.etiketler) : super(repaint: o);
  final SahneOyunu o;
  final bool etiketler;

  @override
  void paint(Canvas canvas, Size size) {
    // Avuç içi kadar pencerede yerleşim hesaplanamaz.
    if (size.width < 40 || size.height < 40) return;
    if (o.zaman == 0 || o.taze) {
      o
        ..taze = false
        ..ilerle(.001, size);
    }
    canvas.clipRect(Offset.zero & size);
    o.ciz(canvas, size);
    if (etiketler && o is FotoOyunu) {
      for (final y in o.yerler(size)) {
        etiketCiz(canvas, size, y.is_, y.etiket);
      }
    }
  }

  @override
  bool shouldRepaint(_Ressam eski) =>
      eski.o != o || eski.etiketler != etiketler;
}

/// Uygulamada seçili yazı tipi; sahnedeki yazılar da onunla çizilir.
String? sahneYazisi;

final _yazilar = <String, TextPainter>{};
var _eskiYazilar = <TextPainter>[];

/// Kısa yazıların ölçüsü her karede yeniden hesaplanmasın.
TextPainter yazi(String m, TextStyle s, {double en = 220, int satir = 1}) {
  final k =
      '$m|${s.color?.toARGB32()}|${s.fontSize}|${s.fontWeight}|$en|$sahneYazisi';
  if (_yazilar.length > 200) {
    // Bu karede kullanılanlar hâlâ elde olabilir: bir tur sonra bırakılır.
    for (final x in _eskiYazilar) {
      x.dispose();
    }
    _eskiYazilar = [..._yazilar.values];
    _yazilar.clear();
  }
  return _yazilar[k] ??= TextPainter(
    text: TextSpan(
      text: m,
      style: s.copyWith(fontFamily: sahneYazisi),
    ),
    textDirection: TextDirection.ltr,
    maxLines: satir,
    ellipsis: '…',
  )..layout(maxWidth: math.max(1, en));
}

const _golge = [
  Shadow(blurRadius: 3, color: Colors.black),
  Shadow(blurRadius: 12, color: Colors.black),
];

/// Ajanın adı ve ne durumda olduğu; fotoğrafı kapatmayan küçük yazı.
void etiketCiz(Canvas c, Size boyut, AjanIsi x, Offset n) {
  final renk = x.hal == IsHali.bekliyor
      ? bekleyenRenk
      : x.hal == IsHali.hata
      ? hataRengi
      : sahneRengi(x.ajan);
  final ust = yazi(
    x.baslik,
    const TextStyle(
      color: Colors.white,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      shadows: _golge,
    ),
    en: 150,
  );
  final alt = yazi(
    '${x.proje} · ${halAdi(x.hal)}',
    TextStyle(
      color: x.hal == IsHali.bekliyor || x.hal == IsHali.hata
          ? renk
          : const Color(0xFFD9D9DE),
      fontSize: 11,
      shadows: _golge,
    ),
    en: 170,
  );
  final en = (ust.width + 12) > alt.width ? ust.width + 12 : alt.width;
  if (n.dx < -40 || n.dx > boyut.width + 40) return;
  final double sol = (n.dx - en / 2).clamp(
    8.0,
    math.max(8.0, boyut.width - en - 8),
  );
  final double y = n.dy.clamp(8.0, math.max(8.0, boyut.height - 40));
  c.drawCircle(Offset(sol + 3.5, y + 8), 3.5, Paint()..color = renk);
  ust.paint(c, Offset(sol + 12, y));
  alt.paint(c, Offset(sol, y + 17));
}
