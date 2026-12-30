import 'dart:async';

import 'package:flutter/foundation.dart';

import '../dil/dil.dart';
import '../servis/ekran_hizmeti.dart';
import '../servis/kanit.dart';
import '../servis/kopru_istemci.dart';
import 'calisma.dart';

/// Telefonun adb bağlantısı: telefondaki Termux'un adb'si kablosuz hata
/// ayıklamayla telefonun kendisine bağlanır, seçilen makineye (ör. ofis) açılır;
/// oradaki ajanlar flutter run, logcat, adb install yapabilir.
///
/// Kullanıcı bir kez eşleştirir. Sonrası kendiliğinden: port değişse, Wi-Fi
/// kopsa, köprü ya da telefon yeniden başlasa da [denetle] bağlantıyı geri kurar.
class TelefonAdb extends ChangeNotifier {
  TelefonAdb(this.c, {TelefonAdbAraci? arac})
    : _arac = arac ?? TelefonAdbAraci() {
    _arac.kodGelince(kodGeldi);
    _zamanla();
  }

  final Calisma c;
  final TelefonAdbAraci _arac;

  /// Köprünün son `adb_durum` yanıtı.
  Map<String, dynamic>? durum;
  String? hata;

  /// Sürmekte olan iş: 'kur', 'baglan', 'esle', 'paylas'.
  String? adim;

  /// Ayarlar açıldı, eşleştirme kodu bekleniyor.
  bool kodBekleniyor = false;

  /// Telefonda geliştirici seçenekleri kapalı: önce kullanıcı açmalı.
  bool gelistiriciKapali = false;

  /// Bağlantı istendiği halde telefon Wi-Fi'de değil.
  bool wifiYok = false;

  Timer? _zamanlayici;
  int _basarisiz = 0;
  int _atla = 0;
  bool _bitti = false;

  bool get mesgul => adim != null;

  Map<String, dynamic>? get cihaz => [
    for (final x in (durum?['cihazlar'] as List?) ?? const [])
      if ((x as Map)['durum'] == 'device') x.cast<String, dynamic>(),
  ].firstOrNull;
  bool get bagli => cihaz != null;

  /// Telefonun açık tutulacağı makine; profil silindiyse yok sayılır.
  String? get hedef {
    final h = c.ayarlar.adbHedef;
    return c.ayarlar.kopruProfilleri.any((p) => p['id'] == h) ? h : null;
  }

  bool get acik => durum?['paylasim'] != null;

  void _bildir() {
    if (!_bitti) notifyListeners();
  }

  Future<void> yukle() => _yap(null, () async {
    durum = await c.yereldeIste('adb_durum');
  });

  Future<bool> _yap(String? ad, Future<void> Function() is_) async {
    if (mesgul) return false;
    adim = ad;
    hata = null;
    _bildir();
    try {
      await is_();
      return true;
    } catch (e) {
      hata = '$e';
      return false;
    } finally {
      adim = null;
      _bildir();
    }
  }

  void _adim(String ad) {
    adim = ad;
    _bildir();
  }

  /// Tek düğme: gerekirse adb kurulur, bağlanılır; telefon Atölye'yi henüz
  /// tanımıyorsa Ayarlar açılıp eşleştirme kodu beklenir. [makine]: telefonu
  /// kullanacak profil (null: yalnız bu telefondaki ajanlar).
  Future<void> bagla(String? makine) async {
    gelistiriciKapali = false;
    c.ayarlar.adbHedef = makine;
    _zamanla();
    await _yap('baglan', () async {
      durum = await c.yereldeIste('adb_durum');
      if (durum?['kurulu'] != true) {
        _adim('kur');
        durum = await c.yereldeIste('adb_kur');
        _adim('baglan');
      }
      if (!bagli && !await _baglan()) {
        kodBekleniyor = await _arac.eslemeBasla();
        gelistiriciKapali = !kodBekleniyor;
        return;
      }
      await _paylas();
    });
  }

  /// Bağlanır; eşleştirmek gerekiyorsa false.
  Future<bool> _baglan() async {
    final k = await _arac.kablosuz(ac: true);
    wifiYok = !k.wifi;
    if (wifiYok) {
      throw KopruHatasi(
        tx(
          'Telefon Wi-Fi\'ye bağlı değil. Android kablosuz hata ayıklamayı '
          'yalnız Wi-Fi\'de açık tutuyor.',
        ),
      );
    }
    if (!k.acik) return false;
    for (var deneme = 0; ; deneme++) {
      try {
        durum = await c.yereldeIste('adb_baglan');
        return bagli;
      } on KopruHatasi catch (e) {
        final tur = e.ayrinti?['tur'];
        if (tur == 'adb_eslesme_gerek') return false;
        // Yeni açıldı: portun dinlemeye başlaması bir iki saniye sürer.
        if (tur != 'adb_kapali') rethrow;
        if (deneme == 2) return false;
        await Future<void>.delayed(_arac.bekleme);
      }
    }
  }

  /// Kod Ayarlar'daki pencereden okundu, bildirimden ya da ekrandan yazıldı.
  Future<void> kodGeldi(String kod, [int? port]) async {
    final tamam = await _yap('esle', () async {
      durum = await c.yereldeIste('adb_esle', {'kod': kod, 'port': ?port});
    });
    if (tamam) kodBekleniyor = false;
    _bildir();
    await _arac.eslemeSonuc(tamam, hata ?? '');
    if (tamam) await _yap('paylas', _paylas);
  }

  Future<void> eslemedenVazgec() async {
    kodBekleniyor = false;
    _bildir();
    await _arac.eslemeVazgec();
  }

  Future<void> _paylas() async {
    final h = hedef;
    if (h == null) return;
    _adim('paylas');
    final y = await c.makineYolu(h, buyuk: true);
    durum = await c.yereldeIste('adb_paylas', {
      'acik': true,
      'hedef': {
        'host': y.host,
        'port': y.port,
        'token': y.token,
        'kanitli': Kanit.kanitli(y.token),
      },
      'cihaz': cihaz?['model'] as String? ?? '',
    });
  }

  Future<void> kapat() async {
    c.ayarlar.adbHedef = null;
    _zamanla();
    await _yap('paylas', () async {
      durum = await c.yereldeIste('adb_paylas', {'acik': false});
    });
  }

  void _zamanla() {
    _zamanlayici?.cancel();
    _zamanlayici = null;
    _basarisiz = _atla = 0;
    if (_bitti || c.ayarlar.adbHedef == null) return;
    _zamanlayici = Timer.periodic(const Duration(minutes: 1), (_) => denetle());
  }

  /// Telefon bir makineye açık tutuluyorsa bağlantı yerinde mi; değilse sessizce
  /// geri kurar. Olmuyorsa (makine kapalı, evde değil) aralık on dakikaya çıkar.
  Future<void> denetle({bool hemen = false}) async {
    if (hedef == null || mesgul || kodBekleniyor || _bitti) return;
    if (!hemen && _atla > 0) {
      _atla--;
      return;
    }
    adim = 'denetle';
    try {
      durum = await c.yereldeIste('adb_durum');
      if (!bagli && !await _baglan()) throw KopruHatasi('');
      if (!acik) await _paylas();
      hata = null;
      _basarisiz = _atla = 0;
    } catch (e) {
      final m = '$e';
      hata = m.isEmpty
          ? tx('Telefonun adb bağlantısı koptu. "Telefonu bağla"ya bas.')
          : m;
      _basarisiz++;
      _atla = _basarisiz < 3 ? 0 : (_basarisiz < 6 ? 4 : 9);
    } finally {
      adim = null;
      _bildir();
    }
  }

  @override
  void dispose() {
    _bitti = true;
    _zamanlayici?.cancel();
    super.dispose();
  }
}

/// Android tarafı (EkranHizmeti); testlerde sahtesi verilir.
class TelefonAdbAraci {
  Duration get bekleme => const Duration(milliseconds: 1500);
  void kodGelince(Future<void> Function(String kod, int? port) f) =>
      EkranHizmeti.adbKoduGelince(f);
  Future<bool> eslemeBasla() => EkranHizmeti.adbEslemeBasla();
  Future<void> eslemeSonuc(bool tamam, String metin) =>
      EkranHizmeti.adbEslemeSonuc(tamam, metin);
  Future<void> eslemeVazgec() => EkranHizmeti.adbEslemeVazgec();
  Future<({bool wifi, bool izin, bool acik})> kablosuz({bool ac = false}) =>
      EkranHizmeti.kablosuzHataAyiklama(ac: ac);
}
