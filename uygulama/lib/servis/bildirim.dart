import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android bildirimleri ve ajan çalışırken açık kalan ön plan servisi
/// (MainActivity.kt, Bildirimler.kt); Linux'ta masaüstü bildirimleri ve tepsi.
/// Başka yerde hepsi sessizce "yok" döner.
abstract final class Bildirim {
  static const _kanal = MethodChannel('atolye/bildirim');

  static bool get destekleniyor =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Bildirim kanalı var mı: Android'de ve Linux masaüstünde (Linux'ta
  /// masaüstü bildirimleri ve tepsi, linux/runner/masaustu.cc). Pil, widget
  /// gibi Android'e özgü işler Linux'ta "yok" döner.
  static bool get kanalVar =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows);

  static Future<T?> _cagir<T>(String yontem, [Object? args]) async {
    if (!kanalVar) return null;
    try {
      return await _kanal.invokeMethod<T>(yontem, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Atölye'nin ekranı açık mı; launcher sayfası motoru ekransız başlatır.
  static Future<bool> ekranVar() async =>
      await _cagir<bool>('ekranVar') ?? true;

  static Future<bool> izinVar() async => await _cagir<bool>('izinVar') ?? false;

  /// Android mikrofon izni (verildiyse sormaz); yalnız Android'de sorulur.
  static Future<bool> mikrofonIzni() async =>
      await _cagir<bool>('mikrofonIzni') ?? true;

  /// Telefon, hoparlörden çıkanı mikrofondan ayıklayabiliyor mu.
  static Future<bool> yankiGidermeVar() async =>
      await _cagir<bool>('yankiGidermeVar') ?? false;

  /// Atölye'yi öne getirir; kendi açtığı tarayıcı sekmesi varsa kapanır.
  static Future<void> oneGetir() async {
    if (destekleniyor) await _cagir<void>('oneGetir');
  }

  /// Çalan müzik: durdur, devam, sonraki, onceki, ses_ac, ses_kis.
  static Future<void> medyaTusu(String komut) =>
      _cagir<void>('medyaTusu', {'komut': komut});

  /// Android 13+ bildirim iznini sorar (daha önce verildiyse sormaz).
  static Future<bool> izinIste() async =>
      await _cagir<bool>('izinIste') ?? false;

  /// Ajan çalışırken kalıcı "çalışıyor" bildirimi ve ön plan servisi; çalışan
  /// kalmayınca kapatılır.
  static Future<void> servis({
    required bool calisiyor,
    String baslik = '',
    String metin = '',
    String? oturum,
    bool ilerleme = true,
    bool ses = false,
  }) => _cagir<void>('servis', {
    'calisiyor': calisiyor,
    'baslik': baslik,
    'metin': metin,
    'oturum': oturum,
    'ilerleme': ilerleme,
    'ses': ses,
  });

  /// Atölye pil kısıtlamasından muaf mı (Android'in arka planda öldürmemesi için).
  static Future<bool?> pilMuaf() => _cagir<bool>('pilMuaf');

  /// Sistemin "pil kısıtlamasını kaldır" sorusunu açar.
  static Future<void> pilIzniIste() => _cagir<void>('pilIzniIste');

  /// Termux'un uygulama ayarlarını açar (pil kullanımı: Kısıtlamasız).
  static Future<void> termuxPilAyari() => _cagir<void>('termuxPilAyari');

  static Future<void> goster({
    required int kimlik,
    required String baslik,
    required String metin,
    String? oturum,
    bool onemli = false,

    /// Verilirse bildirimde "İzin ver / Bu oturumda hep / Reddet" düğmeleri olur.
    String? rid,
  }) => _cagir<void>('goster', {
    'kimlik': kimlik,
    'baslik': baslik,
    'metin': metin,
    'oturum': oturum,
    'onemli': onemli,
    'rid': rid,
  });

  static Future<void> iptal(int kimlik) =>
      _cagir<void>('iptal', {'kimlik': kimlik});

  /// Uygulama "Konuş" kısayoluyla açıldıysa true (bir kez).
  static Future<bool> acilisSes() async =>
      await _cagir<bool>('acilisSes') ?? false;

  /// Uygulama bir bildirime dokunularak açıldıysa o oturum (bir kez).
  static Future<String?> acilisOturumu() => _cagir<String>('acilisOturumu');

  /// Uygulama bir widget düğmesiyle açıldıysa: 'yeni', 'ara', 'kullanim'
  /// (bir kez).
  static Future<String?> acilisEylem() => _cagir<String>('acilisEylem');

  /// Ana ekran widget'ının göstereceği anlık durum (AtolyeWidget.kt okur).
  /// Widget'a ulaştı mı ([widgetAkis] da).
  static Future<bool> widget(String json) => _ulasti('widget', {'json': json});

  /// Akış widget'larının gösterdiği sohbetlerin son adımları.
  static Future<bool> widgetAkis(String json) =>
      _ulasti('widgetAkis', {'json': json});

  static Future<bool> _ulasti(String yontem, Object args) async {
    if (!kanalVar) return false;
    try {
      await _kanal.invokeMethod<void>(yontem, args);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Ana ekrandaki Atölye widget'ları: {kimlik, tur, gen, yuk} (dp); akış
  /// widget'ında seçilen sohbet de ({oturum}).
  static Future<List<Map<String, dynamic>>> widgetListe() async => [
    for (final w in await _cagir<List<Object?>>('widgetListe') ?? const [])
      if (w is Map) w.cast<String, dynamic>(),
  ];

  /// Widget'ın kendisi, verilen boyda PNG olarak (ayar ekranının önizlemesi).
  static Future<Uint8List?> widgetOnizle({
    required String json,
    required int kimlik,
    required String tur,
    required double gen,
    required double yuk,
  }) => _cagir<Uint8List>('widgetOnizle', {
    'json': json,
    'kimlik': kimlik,
    'tur': tur,
    'gen': gen,
    'yuk': yuk,
  });

  /// Ana ekrandaki widget'ı yerinde başka türe çevirir.
  static Future<void> widgetTur(int kimlik, String tur) =>
      _cagir<void>('widgetTur', {'kimlik': kimlik, 'tur': tur});

  /// Widget'ın kendi ayar penceresinde değişenler: {kimlik ya da 'genel':
  /// ayar} (bir kez).
  static Future<Map<String, Map<String, dynamic>>> widgetAyarAl() async {
    final ham = await _cagir<String>('widgetAyarAl');
    return {
      if (ham != null)
        for (final e in (jsonDecode(ham) as Map).entries)
          '${e.key}': (e.value as Map).cast<String, dynamic>(),
    };
  }

  /// Başlatıcının "ana ekrana ekle" sorusunu açar; desteklenmiyorsa false.
  static Future<bool> widgetEkle(String tur) async =>
      await _cagir<bool>('widgetEkle', {'tur': tur}) ?? false;

  /// Uygulama açıkken bir bildirime dokunulunca [acildi], onay bildirimindeki
  /// bir düğmeye basılınca [karar], widget düğmelerinde [eylem] ('yeni',
  /// 'ara', 'widgetAyarDegisti', 'widgetYenile') çağrılır.
  static void dinle({
    required void Function(String oturum) acildi,
    required void Function(String oturum, String rid, String karar) karar,
    required void Function() ses,
    required void Function(String eylem) eylem,

    /// Akış widget'ı ya da yazma penceresi: ulaştıysa null, yoksa nedeni.
    Future<String?> Function(String oturum, String? metin)? komut,
  }) {
    if (!kanalVar) return;
    _kanal.setMethodCallHandler((cagri) async {
      final a = cagri.arguments;
      if (cagri.method == 'acildi' && a is String) {
        acildi(a);
      } else if (cagri.method == 'karar' && a is Map) {
        karar('${a['oturum']}', '${a['rid']}', '${a['karar']}');
      } else if (cagri.method == 'ses') {
        ses();
      } else if (cagri.method == 'eylem' && a is String) {
        eylem(a);
      } else if (cagri.method == 'akisKomut' && a is Map) {
        return komut?.call('${a['oturum']}', a['metin'] as String?);
      } else if (cagri.method == 'widgetYenile') {
        eylem('widgetYenile');
      }
    });
  }
}
