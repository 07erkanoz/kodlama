import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../dil/dil.dart';
import 'kopru_istemci.dart' show KopruHatasi;

/// Atölye'nin içindeki Linux'un ve yedeğinin o anki durumu (YerelLinux.kt).
class YerelDurum {
  const YerelDurum(this._m);
  final Map<String, Object?> _m;

  /// Bu cihazda çalışabilir (Android 10+, arm64).
  bool get destek => _m['destek'] == true;
  bool get kurulu => _m['kurulu'] == true;

  /// Telefonun kendi adı ("Galaxy Z Fold8") ya da modeli.
  String? get cihaz => _m['cihaz'] as String?;

  /// Kurulum yarıda kalmış: uygulama kapatılmış ya da hata olmuş.
  bool get yarim => _m['yarim'] == true;

  /// Şu an yapılan: kurulum, tasima, guncelleme, yedek, geri, silme.
  String? get iss => _m['is'] as String?;

  /// Kurulumun adımı: linux, paket, termux, kopru, arac.
  String? get adim => _m['adim'] as String?;
  String? get ayrinti => _m['ayrinti'] as String?;
  double get oran => (_m['oran'] as num? ?? 0).toDouble();
  String? get hata => _m['hata'] as String?;
  String? get hataIsi => _m['hataIsi'] as String?;
  String? get hataAdimi => _m['hataAdimi'] as String?;

  /// Termux'takiler: istenmedi (boş), bekliyor, oldu ya da hata.
  String get tasima => _m['tasima'] as String? ?? '';
  String? get tasimaHatasi => _m['tasimaHatasi'] as String?;
  int get gelenSohbet => (_m['gelenSohbet'] as num? ?? 0).toInt();

  /// Termux'ta okunamadığı için gelmeyen dosyalar.
  List<String> get okunamayan => (_m['okunamayan'] as List? ?? const []).cast();

  /// Son geçişte Termux'ta okunamadığı için gelmeyenler (uygulama yeniden
  /// açılınca da durur): bunlar gelmeden Termux'u kaldırmak önerilmez.
  List<String> get tasimaEksik =>
      (_m['tasimaEksik'] as List? ?? const []).cast();

  /// Termux'taki adı burada başka bir bilgisayara ait olan SSH kayıtları:
  /// oradaki ad → buradaki ad.
  Map<String, String> get sunucuAdlari =>
      (_m['sunucuAdlari'] as Map? ?? const {}).cast();

  /// Seçilen geliştirme araçları, kurulmuş olanları ve şu an kurulanı.
  List<String> get alanlar => (_m['alanlar'] as List? ?? const []).cast();
  List<String> get kuruluAlanlar =>
      (_m['kuruluAlanlar'] as List? ?? const []).cast();
  String? get kurulanAlan => _m['kurulanAlan'] as String?;

  /// kapali, aciliyor, acik.
  String get kopru => _m['kopru'] as String? ?? 'kapali';
  bool get kopruAcik => kopru == 'acik';
  int get port => (_m['port'] as num? ?? 0).toInt();

  /// Bu cihazdaki Linux'ta bir ajan iş yapıyor.
  bool get calisan => _m['calisan'] == true;
  bool get ekran => _m['ekran'] != false;
  bool get yedek => _m['yedek'] == true;
  String? get yedekHatasi => _m['yedekHatasi'] as String?;
  DateTime? get sonYedek => _zaman('sonYedek');
  int get sonYedekBoyu => (_m['sonYedekBoyu'] as num? ?? 0).toInt();
  DateTime? get denetim => _zaman('denetim');

  /// Son güncellemede yeni bir şey geldi mi; yapılmadıysa null.
  bool? get guncellendi => _m['guncellendi'] as bool?;

  /// Son geri yüklemede gelen projeler.
  List<String>? get gelenler => (_m['gelenler'] as List?)?.cast<String>();
  int get bos => (_m['bos'] as num? ?? 0).toInt();

  DateTime? _zaman(String ad) {
    final v = (_m[ad] as num? ?? 0).toInt();
    return v == 0 ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }
}

/// Atölye'nin içindeki Tailscale ve Linux (YerelMotor.kt): Termux ya da başka
/// bir uygulama gerekmez. Android dışında ve desteklenmeyen cihazda yoktur.
class YerelMotor extends ChangeNotifier {
  YerelMotor._();
  static final ornek = YerelMotor._();
  static const _kanal = MethodChannel('atolye/yerel');

  /// Testler Android'deki yolu masaüstünde dener.
  @visibleForTesting
  static bool dene = false;

  static bool get _android =>
      dene || !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  YerelDurum durum = const YerelDurum({});
  Future<void>? _ilk;

  /// Kullanıcı durdurdu: Atölye yeniden açılana ya da "Başlat"a dek kapalı.
  bool durduruldu = false;

  Future<bool> destekleniyor() async {
    await (_ilk ??= _baslangic());
    return durum.destek;
  }

  Future<void> _baslangic() async {
    if (!_android) return;
    _kanal.setMethodCallHandler((c) async {
      if (c.method == 'degisti') await yenile();
    });
    await yenile();
  }

  @visibleForTesting
  Future<void> sifirla() async {
    _ilk = null;
    durduruldu = false;
    durum = const YerelDurum({});
  }

  Future<T?> _cagir<T>(String yontem, [Object? arg]) async {
    if (!_android) return null;
    try {
      return await _kanal.invokeMethod<T>(yontem, arg);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw KopruHatasi(e.message ?? e.code);
    }
  }

  Future<void> yenile() async {
    final m = await _cagir<Map>('durum');
    if (m == null) return;
    durum = YerelDurum(m.cast<String, Object?>());
    notifyListeners();
  }

  // --- Tailscale

  /// {kurulu, girildi, durum, bagli, suruyor, yuzde, url, hata, ad}; bu
  /// cihazda çalışamıyorsa null.
  Future<Map<String, dynamic>?> tsDurum() async {
    if (!await destekleniyor()) return null;
    return (await _cagir<Map>('tsDurum'))?.cast<String, dynamic>();
  }

  Future<void> tsGir(String ad) => _cagir<void>('tsGir', {'ad': ad});
  Future<void> tsIptal() => _cagir<void>('tsIptal');
  Future<void> tsCik() => _cagir<void>('tsCik');

  Future<List<Map<String, dynamic>>> tsMakineler() async => [
    for (final x in await _cagir<List>('tsMakineler') ?? const [])
      (x as Map).cast<String, dynamic>(),
  ];

  /// Uygulamanın bağlanacağı yerel port: 127.0.0.1:<port> → makinenin portu.
  Future<int?> tsKapi(String adres, int port) =>
      _cagir<int>('tsKapi', {'adres': adres, 'port': port});

  Future<Map<String, dynamic>> tsEsles(
    String adres,
    int port,
    Map<String, dynamic> cihaz,
  ) async =>
      (await _cagir<Map>('tsEsles', {
        'adres': adres,
        'port': port,
        'cihaz': cihaz,
      }))?.cast<String, dynamic>() ??
      const {};

  // --- Linux

  /// Kurulacağı ve Termux'takilerin geleceği, [kur]dan önce diske yazılır.
  Future<void> hazirlan({
    required List<String> alanlar,
    bool termuxtan = false,
  }) => _cagir<void>('hazirlan', {'alanlar': alanlar, 'termuxtan': termuxtan});

  Future<void> kur({
    required String anahtar,
    required List<String> alanlar,
    bool termuxtan = false,
  }) async {
    durduruldu = false;
    await _cagir<void>('kur', {
      'anahtar': anahtar,
      'alanlar': alanlar,
      if (termuxtan) 'termuxtan': true,
    });
    await yenile();
  }

  /// Termux'taki Atölye'nin projelerini, sohbetlerini ve girişlerini getirir.
  Future<void> termuxtan() => _cagir<void>('termuxtan');

  /// Köprüyü açar (açıksa dokunmaz), portunu döndürür.
  Future<int> baslat({required String anahtar}) async {
    durduruldu = false;
    return await _cagir<int>('baslat', {'anahtar': anahtar}) ?? 0;
  }

  Future<void> durdur() async {
    durduruldu = true;
    await _cagir<void>('durdur');
  }

  Future<void> guncelle() => _cagir<void>('guncelle');
  Future<void> yedekle() => _cagir<void>('yedekle');
  Future<void> geriYukle(String adres) =>
      _cagir<void>('geriYukle', {'adres': adres});
  Future<void> kaldir() => _cagir<void>('kaldir');
  Future<void> ayar(String ad, bool acik) =>
      _cagir<void>('ayar', {'ad': ad, 'acik': acik});

  /// Linux, ajanlar ve projeler kaç bayt tutuyor.
  Future<({int linux, int ajanlar, int projeler})?> boyutlar() async {
    final m = await _cagir<Map>('boyutlar');
    if (m == null) return null;
    int b(String ad) => (m[ad] as num? ?? 0).toInt();
    return (linux: b('linux'), ajanlar: b('ajanlar'), projeler: b('projeler'));
  }

  /// "2,6 GB", "120 MB".
  static String boyutYazisi(int bayt) {
    final (v, birim) = bayt >= 1 << 30
        ? (bayt / (1 << 30), 'GB')
        : (bayt / (1 << 20), 'MB');
    final s = birim == 'GB' && v < 10
        ? v.toStringAsFixed(1)
        : v.round().toString();
    return '${Dil.kod == 'tr' ? s.replaceAll('.', ',') : s} $birim';
  }
}
