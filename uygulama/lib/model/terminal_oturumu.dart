import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';

import '../servis/kopru_istemci.dart';
import '../dil/dil.dart';

/// Bir proje klasöründe köprünün açtığı gerçek kabuk (PTY). Ekrandan
/// çıkılınca kapanmaz; Terminal sayfası yeniden açılınca kaldığı yerden
/// sürer. Köprü yeniden başlarsa yeni kabuk açılır.
class TerminalOturumu extends ChangeNotifier {
  /// [sunucu] verilirse o sunucuya SSH terminali; [tid] verilirse köprüde
  /// zaten açılmış terminale (ör. ajanın komut hazırladığı) bağlanır.
  TerminalOturumu(
    this.istemci,
    this.cwd, {
    this.sunucu,
    this.klasor,
    String? tid,
  }) : _baglanacak = tid {
    terminal = Terminal(
      maxLines: 5000,
      platform: defaultTargetPlatform == TargetPlatform.android
          ? TerminalTargetPlatform.android
          : TerminalTargetPlatform.linux,
      onOutput: yaz,
      onResize: (sutun, satir, _, _) {
        _sutun = sutun;
        _satir = satir;
        // Klavye açılırken boyut her karede değişir; program her birinde
        // ekranı baştan çizmesin.
        _boyutSayaci?.cancel();
        _boyutSayaci = Timer(const Duration(milliseconds: 80), _boyutla);
      },
    );
    _abone = istemci.olaylar.listen(_olay);
    istemci.durum.addListener(_baglanti);
  }

  final KopruIstemci istemci;
  final String cwd;
  final String? sunucu;
  final String? klasor;
  String? _baglanacak;
  late final Terminal terminal;
  StreamSubscription? _abone;

  String? _tid;
  bool canli = false;
  bool aciliyor = false;
  String? hata;
  int _sutun = 80, _satir = 24;

  /// Köprünün bildiği son boyut.
  (int, int)? _giden;
  Timer? _boyutSayaci;
  final _yazilacak = StringBuffer();

  /// Geçmiş yeniden yazılırken terminal içindeki eski sorulara yanıt üretir;
  /// onlar kabuğa gitmez.
  bool _sessiz = false;

  /// Hat koptuğunda kaçan çıktı var: ekran köprüden baştan alınana dek.
  bool _eksik = false;

  /// Köprünün geçmişte verdiği son olay: o ana kadarkiler yeniden yazılmaz.
  int _gorulen = 0;

  /// Kabuğu açar ya da köprüde hâlâ yaşıyorsa ona yeniden bağlanır.
  Future<void> baslat() async {
    if (aciliyor) return;
    aciliyor = true;
    hata = null;
    notifyListeners();
    try {
      final b = _baglanacak;
      if (b != null) {
        // köprüde açık terminale bağlan: o ana kadarki ekranı da getir
        final Map<String, dynamic> g;
        try {
          g = await istemci.iste('terminal_gecmis', {'tid': b});
        } on KopruHatasi catch (e) {
          // Hat koptuysa yeniden denenince yine ona; artık yoksa yeni kabuğa.
          if (!e.ulasmadi) _baglanacak = null;
          rethrow;
        }
        _baglanacak = null;
        _tid = b;
        _ekraniYaz(g);
        return;
      }
      if (_tid != null) {
        try {
          final g = await istemci.iste('terminal_gecmis', {'tid': _tid});
          if (g['canli'] == true) {
            // köprü aynı: ekran güncelse yalnız boyutu bildir
            canli = true;
            _eksik ? _ekraniYaz(g) : _boyutla(zorla: true);
            return;
          }
        } on KopruHatasi catch (e) {
          // Hat koptuysa kabuk köprüde yaşıyor: yerine yenisi açılmaz.
          if (e.ulasmadi) rethrow;
          // köprü yeniden başlamış: terminal yok
        }
        terminal.write('$_kipsiz\r\n\x1b[2m— ${tx('yeni kabuk')} —\x1b[0m\r\n');
      }
      final boyut = (_sutun, _satir);
      final r = await istemci.iste('terminal_ac', {
        'cwd': cwd,
        'sutun': boyut.$1,
        'satir': boyut.$2,
        'sunucu': ?sunucu,
        'klasor': ?klasor,
      });
      _tid = r['tid'] as String?;
      _eksik = false;
      _gorulen = 0; // yeniden başlayan köprü olayları baştan sayar
      canli = true;
      // Ekran çoğu kez kabuk açılırken çizilir: gerçek boyut o arada belli
      // olduysa şimdi söylenir.
      _giden = boyut;
      _boyutla();
    } catch (e) {
      hata = '$e';
    } finally {
      aciliyor = false;
      notifyListeners();
    }
  }

  void _gonder(String op, Map<String, dynamic> p) {
    final tid = _tid;
    if (tid == null || !canli) return;
    unawaited(
      istemci
          .iste(op, {'tid': tid, ...p})
          .catchError((_) => <String, dynamic>{}),
    );
  }

  void _boyutla({bool zorla = false}) {
    if (_tid == null || !canli) return;
    final b = (_sutun, _satir);
    if (!zorla && b == _giden) return;
    _giden = b;
    _gonder('terminal_boyut', {'sutun': b.$1, 'satir': b.$2});
  }

  /// Köprünün tuttuğu çıktıyı ekrana baştan yazar.
  void _ekraniYaz(Map<String, dynamic> g) {
    _eksik = false;
    _gorulen = g['sira'] as int? ?? 0;
    _sessiz = true;
    terminal.write(_sifirla);
    final v = g['veri'] as String?;
    if (v != null && v.isNotEmpty) terminal.write(v);
    _sessiz = false;
    canli = g['canli'] == true;
    if (!canli) return;
    if (g['kesik'] == true && _satir > 2) {
      // Çıktının başı yok: yalnız değişen yerleri yazan program (Claude…)
      // ekranı boyut değişince baştan çizer.
      _giden = null;
      _gonder('terminal_boyut', {'sutun': _sutun, 'satir': _satir - 1});
      _boyutSayaci?.cancel();
      _boyutSayaci = Timer(const Duration(milliseconds: 200), _boyutla);
    } else {
      _boyutla(zorla: true);
    }
  }

  /// Fare ve yapıştırma kiplerini kapatır, imleci gösterir.
  static const _kipler =
      '\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2004l'
      '\x1b[?1l\x1b[?25h\x1b[0m';

  /// Tam ekranı ve öteki kipleri kapatır, ekranı temizler.
  static const _sifirla = '\x1b[?1049l$_kipler\x1b[r\x1b[H\x1b[2J\x1b[3J';

  /// Kabuk ansızın kapandıysa tam ekran program kiplerini kapatamamıştır;
  /// önceki yazılar kalır.
  String get _kipsiz =>
      '${terminal.isUsingAltBuffer ? '\x1b[?1049l' : ''}$_kipler';

  /// Hat yenilendi: boyut yeniden söylenir; arada kaçan çıktı köprüden
  /// gelmediyse ekran baştan alınır (yoksa karışık kalırdı).
  Future<void> _baglanti() async {
    final tid = _tid;
    if (istemci.durum.value != BaglantiDurumu.bagli || tid == null || !canli) {
      return;
    }
    if (!istemci.devam) _eksik = true;
    if (aciliyor) return;
    if (hata != null) {
      hata = null;
      notifyListeners();
    }
    if (!_eksik) {
      _boyutla(zorla: true);
      return;
    }
    try {
      final g = await istemci.iste('terminal_gecmis', {'tid': tid});
      if (tid != _tid) return;
      _ekraniYaz(g);
    } on KopruHatasi catch (e) {
      if (e.ulasmadi || tid != _tid) return;
      // köprü yeniden başlamış: kabuk artık yok
      canli = false;
      terminal.write(
        '$_sifirla\x1b[2m— ${tx('kabuk kapandı ({kod})', {'kod': '?'})} —\x1b[0m\r\n',
      );
    }
    notifyListeners();
  }

  /// Kabuğa yazar. Aynı anda gelenler (hızlı kaydırma) tek iletiyle gider.
  void yaz(String veri) {
    if (_sessiz || _tid == null || !canli || veri.isEmpty) return;
    if (_yazilacak.isEmpty) {
      scheduleMicrotask(() {
        final v = _yazilacak.toString();
        _yazilacak.clear();
        _gonder('terminal_yaz', {'veri': v});
      });
    }
    _yazilacak.write(veri);
  }

  void _olay(Map<String, dynamic> e) {
    if (e['ev'] != 'terminal' || e['tid'] != _tid) return;
    final sira = e['sira'];
    if (sira is int && sira <= _gorulen) return;
    if (e['tur'] == 'kapandi') {
      canli = false;
      terminal.write(
        '$_kipsiz\r\n\x1b[2m— ${tx('kabuk kapandı ({kod})', {'kod': e['kod'] ?? '?'})} —\x1b[0m\r\n',
      );
      notifyListeners();
      return;
    }
    final v = e['veri'] as String?;
    if (v != null) terminal.write(v);
  }

  Future<void> kapat() async {
    final tid = _tid;
    _tid = null;
    canli = false;
    if (tid != null) {
      try {
        await istemci.iste('terminal_kapat', {'tid': tid});
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _abone?.cancel();
    _boyutSayaci?.cancel();
    istemci.durum.removeListener(_baglanti);
    super.dispose();
  }
}
