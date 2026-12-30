import 'dart:io';

import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tailscale'den doğrudan profil: SSH sunucusu olmadan köprünün adresine
/// gidilir. baslat() çağrılmaz: masaüstünde bu makinenin gerçek köprüsünü
/// denetleyip günceller (testler kullanıcının köprüsünü yeniden başlatıyordu).
/// ATOLYE_DENEME_PORT'ta bir deneme köprüsü varsa ona bağlanılır.
void main() {
  final port = int.tryParse(Platform.environment['ATOLYE_DENEME_PORT'] ?? '');
  final token = Platform.environment['ATOLYE_DENEME_TOKEN'] ?? '';

  Future<Calisma> kur() async {
    SharedPreferences.setMockInitialValues({});
    return Calisma(await Ayarlar.yukle());
  }

  test('doğrudan profil SSH tüneli olmadan köprüye gider', () async {
    final c = await kur();
    final y = await c.profilYoluBul({
      'id': 'p1',
      'ad': 'ofis',
      'ts_adres': '127.0.0.1',
      'ts_port': port,
      'token': token,
    });
    expect((y.host, y.port, y.token), ('127.0.0.1', port, token));
    final i = KopruIstemci(port: y.port, token: y.token, host: y.host);
    await i.baglan();
    expect(i.durum.value, BaglantiDurumu.bagli);
    await i.kapat();
  }, skip: port == null ? 'deneme köprüsü yok' : false);

  test('ulaşılamayan doğrudan profil (SSH yok) anlaşılır hata verir', () async {
    final c = await kur();
    await expectLater(
      c.profilYoluBul({
        'id': 'p2',
        'ad': 'ev',
        'ts_adres': '127.0.0.1',
        'ts_port': 1,
        'token': 'x',
      }),
      throwsA(
        isA<KopruHatasi>().having((e) => '$e', 'metin', contains('Tailscale')),
      ),
    );
  });

  test('ayarlar başka makineye ayrı bağlanır, etkin makine değişmez', () async {
    final c = await kur();
    c.ayarlar.kopruProfilleri = [
      {
        'id': 'p1',
        'ad': 'ofis',
        'ts_adres': '127.0.0.1',
        'ts_port': port,
        'token': token,
      },
    ];
    final onceki = c.istemci;
    final h = c.hedefCalismasi('p1');
    for (var i = 0; i < 100 && !h.yetenek('uygulama_izni'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(h.baglanti, BaglantiDurumu.bagli);
    expect(h.yetenek('uygulama_izni'), isTrue);
    expect(
      (c.etkinMakine, c.profil, c.ayarlar.etkinProfil),
      ('yerel', null, null),
    );
    expect(c.istemci, same(onceki));
    expect(c.hedefCalismasi('p1'), same(h));
    c.hedefleriKapat();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(h.istemci.durum.value, isNot(BaglantiDurumu.bagli));
  }, skip: port == null ? 'deneme köprüsü yok' : false);

  test('sayfa anahtarı köprüde geçer ama başka projeyi açmaz', () async {
    final kok = Platform.environment['ATOLYE_DENEME_KOK']!;
    File('$kok/a/s.html')
      ..createSync(recursive: true)
      ..writeAsStringSync('merhaba');
    File('$kok/b/s.html')
      ..createSync(recursive: true)
      ..writeAsStringSync('gizli');
    final i = KopruIstemci(port: port!, token: token);
    await i.baglan();
    Future<int> kod(Uri u) async {
      final h = HttpClient();
      final y = await (await h.getUrl(u)).close();
      h.close();
      return y.statusCode;
    }

    final a = i.sayfaAdresi('$kok/a/s.html');
    expect(a.pathSegments[1], startsWith('k.'));
    expect(await kod(a), 200);
    expect(
      await kod(Uri.parse('$a'.replaceFirst('/a/s.html', '/b/s.html'))),
      403,
    );

    // Ajanın gösterdiği tasarımlar projenin gizli .atolye/ekler klasöründedir.
    for (final y in [
      'a/.atolye/ekler/t.png',
      'a/.atolye/hafiza.md',
      'a/.git/config',
      'a/.env',
    ]) {
      File('$kok/$y')
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
    }
    final t = i.sayfaAdresi('$kok/a/.atolye/ekler/t.png');
    expect(await kod(t), 200);
    // Oradaki bir sayfa kendi klasörünün dışına çıkamaz.
    for (final y in ['/a/s.html', '/a/.atolye/hafiza.md', '/a/.env']) {
      expect(
        await kod(Uri.parse('$t'.replaceFirst('/a/.atolye/ekler/t.png', y))),
        403,
        reason: y,
      );
    }
    for (final y in ['a/.git/config', 'a/.env']) {
      expect(await kod(i.sayfaAdresi('$kok/$y')), 403, reason: y);
    }
    await i.kapat();
  }, skip: port == null ? 'deneme köprüsü yok' : false);

  test(
    'bağlanınca kendi anahtarını alır, aynı makinenin profilleri birlikte',
    () async {
      final c = await kur();
      Map<String, dynamic> p(String id, String t) => {
        'id': id,
        'ad': id,
        'ts_adres': '127.0.0.1',
        'ts_port': port,
        'token': t,
      };
      c.ayarlar.kopruProfilleri = [
        p('p1', token),
        p('p2', token),
        p('p3', 'x'),
      ];
      final h = c.hedefCalismasi('p1');
      for (
        var i = 0;
        i < 100 && c.ayarlar.kopruProfilleri.first['token'] == token;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final l = c.ayarlar.kopruProfilleri;
      final yeni = l[0]['token'];
      expect(yeni, isNot(token));
      expect(h.istemci.token, yeni);
      expect(h.baglanti, BaglantiDurumu.bagli, reason: 'bağlantı kesilmez');
      expect((l[1]['token'], l[2]['token']), (yeni, 'x'));
      final i = KopruIstemci(port: port!, token: yeni as String);
      await i.baglan();
      expect(i.durum.value, BaglantiDurumu.bagli);
      final d = await i.iste('cihaz_listesi');
      expect(
        (d['cihazlar'] as List).where((x) => x['bu'] == true),
        hasLength(1),
      );
      await i.kapat();
      c.hedefleriKapat();
    },
    skip: port == null ? 'deneme köprüsü yok' : false,
  );
}
