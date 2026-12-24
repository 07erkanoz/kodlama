import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../dil/dil.dart';
import 'ayarlar.dart';

/// Uygulama kilidi. Ayrı bir parola yoktur: telefonun kendi kilidi sorulur
/// (parmak izi, yüz ya da ekran PIN'i), unutulacak bir şey eklenmez.
/// Bilgisayarda oturumun kilidi bu işi görür; orada yoktur.
class Kilit extends ChangeNotifier {
  Kilit(this.ayarlar, {KilitAraci? arac}) : _arac = arac ?? KilitAraci() {
    _kilitli = acik;
  }

  static Kilit? ornek;

  final Ayarlar ayarlar;
  final KilitAraci _arac;
  late bool _kilitli;
  DateTime? _arkada;
  DateTime? _sonDogrulama;
  Future<bool>? _soruluyor;

  static bool get destekleniyor =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get acik => destekleniyor && ayarlar.uygulamaKilidi == true;
  bool get kilitli => _kilitli;

  /// Telefonda ekran kilidi var mı (yoksa uygulama kilidi açılamaz).
  Future<bool> kullanilabilir() => _arac.kullanilabilir();

  /// Parmak izi ve yüz ayrıca kapatılabiliyor mu (Android 11 ve sonrası).
  Future<bool> parmakIziSecilir() => _arac.parmakIziSecilir();

  void yasam(AppLifecycleState s, {DateTime? simdi}) {
    final t = simdi ?? DateTime.now();
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      _arkada ??= t;
    } else if (s == AppLifecycleState.resumed) {
      final a = _arkada;
      _arkada = null;
      // Doğrulama ekranının kendisi de uygulamayı arkaya atar.
      if (!acik || a == null || _soruluyor != null) return;
      if (t.difference(a) >= Duration(minutes: ayarlar.kilitDakika)) {
        _kilitli = true;
        notifyListeners();
      }
    }
  }

  Future<bool> ac() async {
    final tamam = await _sor(tx('Atölye kilidini aç'));
    if (tamam && _kilitli) {
      _kilitli = false;
      notifyListeners();
    }
    return tamam;
  }

  /// Önemli bir işten önce (uzak masaüstü, adb, yeni ya da kaldırılan cihaz).
  /// Kilit kapalıysa sorulmaz; az önce doğrulandıysa yinelenmez.
  Future<bool> dogrula(String neden) async {
    if (!acik) return true;
    final son = _sonDogrulama;
    if (!_kilitli &&
        son != null &&
        DateTime.now().difference(son) < const Duration(seconds: 30)) {
      return true;
    }
    return _sor(neden);
  }

  /// Kilidi açar ya da kapatır; ikisi de önce doğrulama ister.
  Future<bool> ayarla(bool v) async {
    if (!await _sor(
      v ? tx('Uygulama kilidini aç') : tx('Uygulama kilidini kapat'),
    )) {
      return false;
    }
    ayarlar.uygulamaKilidi = v;
    _kilitli = false;
    notifyListeners();
    return true;
  }

  /// Parmak izi ve yüzle açmayı açar ya da kapatır. İkisinde de ekran PIN'i
  /// sorulur: kapatan PIN'ini bilmiyorsa dışarıda kalmasın.
  Future<bool> parmakIziAyarla(bool v) async {
    if (_soruluyor != null) return false;
    final tamam = await _sor(
      v ? tx('Parmak iziyle açmayı aç') : tx('Parmak iziyle açmayı kapat'),
      parmakIzi: false,
    );
    if (tamam) ayarlar.kilitParmakIzi = v;
    notifyListeners();
    return tamam;
  }

  Future<bool> _sor(String neden, {bool? parmakIzi}) => _soruluyor ??= _arac
      .dogrula(neden, parmakIzi: parmakIzi ?? ayarlar.kilitParmakIzi)
      // Android yanıt vermezse (pencere sistemce kapandı) düğme ölü kalmasın.
      .timeout(const Duration(minutes: 2), onTimeout: () => false)
      .then((t) {
        if (t) _sonDogrulama = DateTime.now();
        return t;
      })
      .whenComplete(() => _soruluyor = null);
}

/// Android tarafı (Kilit.kt); testlerde sahtesi verilir.
class KilitAraci {
  static const _kanal = MethodChannel('atolye/kilit');

  Future<bool> kullanilabilir() async {
    try {
      return await _kanal.invokeMethod<bool>('kullanilabilir') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> parmakIziSecilir() async {
    try {
      return await _kanal.invokeMethod<bool>('parmakIziSecilir') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> dogrula(String neden, {bool parmakIzi = true}) async {
    try {
      return await _kanal.invokeMethod<bool>('dogrula', {
            'neden': neden,
            'parmakIzi': parmakIzi,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Uzak masaüstü açıkken telefonun ekranı sönmesin.
  static Future<void> ekraniAcikTut(bool v) async {
    if (!Kilit.destekleniyor) return;
    try {
      await _kanal.invokeMethod('uyanik', {'acik': v});
    } catch (_) {}
  }
}
