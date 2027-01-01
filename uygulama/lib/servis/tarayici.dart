import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

typedef TarayiciBilgisi = ({String paket, String ad, bool varsayilan});

/// Giriş sayfalarının açılacağı tarayıcı. Huawei'nin kendi tarayıcısında giriş
/// sorun çıkardığı için başka tarayıcı varsa o açılır (önce Edge ve Opera:
/// Huawei'de Chrome yoktur, ikisi kendi mağazasında var); yoksa kurması için
/// pencere çıkar. Kullanıcının seçtiği hepsinden önce gelir.
abstract final class Tarayici {
  static const _kanal = MethodChannel('atolye/termux');
  static const _ayar = 'tarayici';
  static const _sorunlu = {'com.huawei.browser', 'com.hihonor.browser'};
  static const _once = [
    'com.microsoft.emmx',
    'com.opera.browser',
    'com.android.chrome',
    'org.mozilla.firefox',
    'com.brave.browser',
    'com.vivaldi.browser',
  ];

  static bool get secilebilir =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<List<TarayiciBilgisi>> liste() async {
    if (!secilebilir) return const [];
    try {
      final l = await _kanal.invokeMethod<List>('tarayicilar') ?? const [];
      return [
        for (final x in l.cast<Map>())
          (
            paket: '${x['paket']}',
            ad: '${x['ad']}',
            varsayilan: x['varsayilan'] == true,
          ),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  /// Açılacak tarayıcının paketi; null: sistemin varsayılanı.
  @visibleForTesting
  static String? sec(List<TarayiciBilgisi> l, String? kayitli) {
    if (l.any((t) => t.paket == kayitli)) return kayitli;
    final varsayilan = l.where((t) => t.varsayilan).firstOrNull?.paket;
    if (varsayilan != null && !_sorunlu.contains(varsayilan)) return null;
    final baska = [
      for (final t in l)
        if (!_sorunlu.contains(t.paket)) t.paket,
    ];
    // Varsayılanı belli değilse ve sorunlu tarayıcı da yoksa sistem sorar.
    if (baska.isEmpty || baska.length == l.length) return null;
    return _once.where(baska.contains).firstOrNull ?? baska.first;
  }

  static Future<String?> secili() async {
    final p = await SharedPreferences.getInstance();
    return sec(await liste(), p.getString(_ayar));
  }

  /// Kurulması önerilenler.
  static const onerilen = [
    (paket: 'com.microsoft.emmx', ad: 'Edge'),
    (paket: 'com.opera.browser', ad: 'Opera'),
  ];

  /// Yalnız girişte sorun çıkaran tarayıcı var, kullanıcı da onu seçmemiş.
  static Future<bool> eksik() async {
    if (!secilebilir) return false;
    final l = await liste(), p = await SharedPreferences.getInstance();
    return l.isNotEmpty &&
        l.every((t) => _sorunlu.contains(t.paket)) &&
        !l.any((t) => t.paket == p.getString(_ayar));
  }

  /// [eksik]ken adresi açmak yerine tarayıcı kurma penceresini gösterir;
  /// uygulama açılırken bağlanır.
  static bool Function(Uri adres)? kurdur;

  /// Cihazın mağazasında [paket]in sayfası.
  static Future<bool> magazadaAc(String paket) async {
    try {
      return await _kanal.invokeMethod<bool>('magazadaAc', {'paket': paket}) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> hatirla(String paket) async =>
      (await SharedPreferences.getInstance()).setString(_ayar, paket);

  /// Uygulama içi tarayıcı sekmesi düzgün çalışan tarayıcılar. Huawei Browser
  /// desteklediğini söyler ama giriş sayfasını boş gösterir.
  static const _sekmeli = {
    'com.android.chrome',
    'org.mozilla.firefox',
    'com.microsoft.emmx',
    'com.brave.browser',
    'com.sec.android.app.sbrowser',
  };

  /// Giriş, uygulama içi sekmede açılabilir mi: sekmeyi varsayılan tarayıcı
  /// çizer; başkası seçildiyse ya da bilinmeyen biriyse tarayıcıda açılır.
  static Future<bool> sekmeOlur() async {
    try {
      final l = await liste(), p = await SharedPreferences.getInstance();
      return sec(l, p.getString(_ayar)) == null &&
          l.any((t) => t.varsayilan && _sekmeli.contains(t.paket));
    } catch (_) {
      return false;
    }
  }

  /// Adresi açar; hiçbir tarayıcı açamadıysa false.
  static Future<bool> ac(Uri adres) async {
    try {
      if (await eksik() && (kurdur?.call(adres) ?? false)) return true;
      final paket = secilebilir ? await secili() : null;
      if (paket != null &&
          await _kanal.invokeMethod<bool>('adresAc', {
                'adres': '$adres',
                'paket': paket,
              }) ==
              true) {
        return true;
      }
    } catch (_) {} // seçilen açılamadı: sistemin varsayılanı
    try {
      return await launchUrl(adres, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
