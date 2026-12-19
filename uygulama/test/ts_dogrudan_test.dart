import 'dart:io';

import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tailscale'den doğrudan profil: SSH sunucusu olmadan köprünün adresine
/// bağlanır. ATOLYE_DENEME_PORT'ta çalışan bir deneme köprüsü gerekir (yoksa
/// test atlanır); adres olarak 127.0.0.1 verilir.
void main() {
  final port = int.tryParse(Platform.environment['ATOLYE_DENEME_PORT'] ?? '');
  final token = Platform.environment['ATOLYE_DENEME_TOKEN'] ?? '';
  TestWidgetsFlutterBinding.ensureInitialized();
  // Test bağlaması HTTP'yi sahte yanıtlarla değiştirir: sağlık yoklaması gerçek köprüye gitsin.
  HttpOverrides.global = null;
  // Bu cihazın köprüsü (Termux/masaüstü) yok: kanal hep "hayır" desin.
  for (final ad in ['atolye/termux', 'atolye/ekran']) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(ad), (_) async => false);
  }

  Future<Calisma> kur(Map<String, dynamic> profil) async {
    SharedPreferences.setMockInitialValues({});
    final a = await Ayarlar.yukle();
    a.kopruProfilleri = [profil];
    a.etkinProfil = profil['id'] as String;
    return Calisma(a);
  }

  test('doğrudan profil SSH tüneli olmadan bağlanır', () async {
    final c = await kur({
      'id': 'p1',
      'ad': 'ofis',
      'ts_adres': '127.0.0.1',
      'ts_port': port,
      'token': token,
    });
    await c.baslat();
    for (var i = 0; i < 50 && c.baglanti != BaglantiDurumu.bagli; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(c.profilHatasi, isNull);
    expect(c.baglanti, BaglantiDurumu.bagli);
    expect(c.istemci.host, '127.0.0.1');
    expect(c.istemci.port, port);
    await c.istemci.kapat();
  }, skip: port == null ? 'deneme köprüsü yok' : false);

  test('ulaşılamayan doğrudan profil (SSH yok) anlaşılır hata verir', () async {
    final c = await kur({
      'id': 'p2',
      'ad': 'ev',
      'ts_adres': '127.0.0.1',
      'ts_port': 1,
      'token': 'x',
    });
    await c.baslat();
    expect(c.profilHatasi, contains('Tailscale'));
  });
}
