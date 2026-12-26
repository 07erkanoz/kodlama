import 'dart:async';
import 'dart:math' as math;

/// Uzak masaüstünün kesintisiz görüntüsü (LifeOS'ta `ekran_akis.py`).
///
/// Her kareyi ayrı ayrı istemek uzak hatta kare başına bir gidiş dönüş demekti.
/// Burada köprüde hep [bilet] kadar istek bekler; ne gönderileceğine (parça,
/// video) hattın hızını ölçen bilgisayar karar verir. Her istek son işlenen
/// yanıtın numarasını taşır: bilgisayar hattı bununla ölçer.
class UzakAkis {
  UzakAkis({
    required this.iste,
    required this.isle,
    required this.en,
    required this.video,
    this.bilet = 12,
    this.eksikSure = const Duration(seconds: 4),
  });

  final Future<Map<String, dynamic>> Function(String op, Map<String, dynamic> a)
  iste;

  /// Sırası gelen yanıtlar; işlenirken yenileri gelirse hepsi birden verilir.
  final Future<void> Function(List<Map<String, dynamic>> gelenler) isle;

  /// İstenen genişlik ve video çözülüp çözülmediği (o anki).
  final int Function() en;
  final bool Function() video;
  final int bilet;

  /// Aradaki yanıt bu sürede gelmezse kaybolmuştur: akış biter, açan yeniden
  /// başlatır ve bütün ekran baştan gelir. Beklense görüntü donardı.
  final Duration eksikSure;
  Timer? _eksik;

  /// Hattın son bilinen hızı (bayt/sn): sonraki açılışta ilk görüntü buna göre.
  static int _hiz = 0;

  /// Bir sonraki açılışa söylenen en yüksek hız: hat bu arada yavaşlamış olabilir.
  static const _enCokHiz = 400000;

  late final String _id =
      '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 30)}';
  final _erken = <int, Map<String, dynamic>>{};
  final _bitti = Completer<void>();
  int _alinan = 0, _islenen = 0;
  bool _isleniyor = false;
  final _sira = <Map<String, dynamic>>[];

  /// Her işlenen grupta ve akış biterken tamamlanır. Biletler yalnız bunu
  /// bekler: akış boyu yaşayan [_bitti] her yanıtta bir dinleyici biriktirirdi.
  var _islendi = Completer<void>();

  /// Görüntü gelmeye başladı.
  bool get surdu => _alinan > 0;

  /// Bilgisayar akışı açmayı reddetti (açtıktan sonra düşmedi).
  bool baslatilamadi = false;

  /// Akış bitene dek sürer. false: bu bilgisayar akışı bilmiyor.
  Future<bool> calis({required String kalite, String? ekran}) async {
    final baslat = iste('canli_masaustu_akis_baslat', {
      'id': _id,
      'en': en(),
      'kalite': kalite,
      'video': video(),
      if (_hiz > 0) 'hiz': math.min(_hiz, _enCokHiz),
      'ekran': ?ekran,
    });
    // Biletler başlatmanın yanıtını beklemez: ilk görüntü bir gidiş dönüş önce gelir.
    for (var i = 0; i < bilet; i++) {
      unawaited(_bilet());
    }
    try {
      final r = await baslat;
      if (r['tamam'] != true) {
        dur();
        return false;
      }
    } catch (_) {
      baslatilamadi = true;
      dur();
      rethrow;
    }
    await _bitti.future;
    return true;
  }

  void dur() {
    if (_bitti.isCompleted) return;
    _eksik?.cancel();
    _bitti.complete();
    _uyandir();
    _yolla();
  }

  void _uyandir() {
    final eski = _islendi;
    _islendi = Completer<void>();
    eski.complete();
  }

  void _yolla() => unawaited(
    iste('canli_masaustu_akis_dur', {
      'id': _id,
    }).then((_) {}, onError: (Object _) {}),
  );

  void _dustu(Object e, StackTrace s) {
    if (_bitti.isCompleted) return;
    _eksik?.cancel();
    _bitti.completeError(e, s);
    // Başlatma hâlâ yanıt bekliyorsa bu hatayı dinleyen yoktur.
    _bitti.future.ignore();
    _uyandir();
    _yolla();
  }

  Future<void> _bilet() async {
    while (!_bitti.isCompleted) {
      try {
        final r = await iste('canli_masaustu_akis_al', {
          'id': _id,
          'al': _islenen,
          'en': en(),
          if (!video()) 'video': false,
        });
        if (_bitti.isCompleted) return;
        if (r['tur'] == 'bitti' || r['tur'] == null) return dur();
        final s = r['s'];
        if (s is! int) continue;
        if (r['hiz'] case final num h) _hiz = h.toInt();
        _erken[s] = r;
        while (_erken.containsKey(_alinan + 1)) {
          _sira.add(_erken.remove(++_alinan)!);
        }
        _eksik?.cancel();
        _eksik = _erken.isEmpty ? null : Timer(eksikSure, dur);
        if (!_isleniyor) unawaited(_bosalt());
        // Bilet görüntü ekrana konunca yenilenir: telefon yetişemezse bilgisayar da yavaşlar.
        while (_islenen < s && !_bitti.isCompleted) {
          await _islendi.future;
        }
      } catch (e, s) {
        return _dustu(e, s);
      }
    }
  }

  Future<void> _bosalt() async {
    _isleniyor = true;
    try {
      while (_sira.isNotEmpty && !_bitti.isCompleted) {
        final n = _sira.length;
        await isle(_sira.sublist(0, n));
        _sira.removeRange(0, n);
        _islenen += n;
        _uyandir();
      }
    } catch (e, s) {
      _dustu(e, s);
    } finally {
      _isleniyor = false;
    }
  }
}
