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
    if (acik) _arac.gizle(true);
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
    await _arac.gizle(v);
    notifyListeners();
    return true;
  }

  Future<bool> _sor(String neden) => _soruluyor ??= _arac
      .dogrula(neden)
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

  Future<bool> dogrula(String neden) async {
    try {
      return await _kanal.invokeMethod<bool>('dogrula', {'neden': neden}) ??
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

  /// Son uygulamalar listesindeki küçük resimde içerik görünmesin (Android 13+).
  /// Kullanıcı ekran görüntüsü alabilir.
  Future<void> gizle(bool v) async {
    try {
      await _kanal.invokeMethod('gizle', {'acik': v});
    } catch (_) {}
  }
}
