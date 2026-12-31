import 'dart:io';

import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:atolye/servis/tailnet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Köprü yerine geçen: yerel kapı bu cihazdaki sahte makineye çıkar.
class _Kapili extends Calisma {
  _Kapili(super.ayarlar, this.kapi);
  final int? kapi;
  bool bagli = true;
  String? secilen;
  Map<String, dynamic>? eslenen;

  @override
  Future<Map<String, dynamic>> yereldeIste(
    String op, [
    Map<String, dynamic> arg = const {},
  ]) async => switch (op) {
    'ts_ic_kapi' when kapi != null && arg['adres'] == 'ofis.tail1.ts.net' => {
      'port': kapi,
    },
    'ts_ic_esles' => () {
      eslenen = arg;
      return {'token': 'yeni', 'makine': 'ofis', 'port': 8765};
    }(),
    'ts_ic_durum' => {'bagli': bagli},
    'tailscale_makineler' => {
      'makineler': [
        {'ad': 'ofis', 'adres': 'ofis.tail1.ts.net'},
      ],
    },
    'cihaz_anahtarlari' => {'ad': 'Tablet', 'ssh': const []},
    _ => throw KopruHatasi('yok'),
  };

  // Gerçek profilSec bu makinenin köprüsüne dokunur.
  @override
  Future<void> profilSec(String? id) async => secilen = id;
}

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

  test(
    "VPN yokken köprünün Tailscale'i üzerinden eşleşir ve bağlanır",
    () async {
      final makine = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final gelen = <String>[];
      makine.listen((q) async {
        if (q.uri.path == '/saglik') {
          q.response.write('atolye 9.9.9');
          await q.response.close();
          return;
        }
        gelen.add(q.uri.path); // anahtar yerel kapıdan istenmez
      });
      addTearDown(() => makine.close(force: true));
      Calisma.tsIcDene = true;
      addTearDown(() => Calisma.tsIcDene = false);
      SharedPreferences.setMockInitialValues({});
      final c = _Kapili(await Ayarlar.yukle(), makine.port);
      await c.tailscaleProfilEkle('ofis.tail1.ts.net');
      expect(gelen, isEmpty);
      expect((c.eslenen!['cihaz'] as Map)['ad'], 'Tablet');
      final p = c.ayarlar.kopruProfilleri.single;
      expect((p['ts_adres'], p['ts_port']), ('ofis.tail1.ts.net', 8765));
      expect(c.secilen, p['id']);
      final y = await c.profilYoluBul(p);
      expect((y.host, y.port, y.token), ('127.0.0.1', makine.port, 'yeni'));

      // makinede Atölye kapalı: ne yapılacağı söylenir, bir şey kaydedilmez
      final k = _Kapili(await Ayarlar.yukle(), null);
      k.ayarlar.kopruProfilleri = [];
      await expectLater(
        k.tailscaleProfilEkle('ofis.tail1.ts.net'),
        throwsA(
          isA<KopruHatasi>().having((e) => '$e', '', contains('Atölye açık')),
        ),
      );
      expect(k.ayarlar.kopruProfilleri, isEmpty);
    },
  );

  test(
    'cihaz ağda değilken anahtar istenmez; liste kendi hesabından',
    () async {
      // Bağlı olunan Wi-Fi'da o adla yanıt veren başka biri
      final sahte = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final gelen = <String>[];
      sahte.listen((q) async {
        gelen.add(q.uri.path);
        q.response.write('atolye 9.9.9');
        await q.response.close();
      });
      addTearDown(() => sahte.close(force: true));
      final durum = Tailnet.durum;
      Tailnet.durum = () async => (ip: null, ad: null);
      addTearDown(() => Tailnet.durum = durum);
      Calisma.tsIcDene = true;
      addTearDown(() => Calisma.tsIcDene = false);
      SharedPreferences.setMockInitialValues({});
      final c = _Kapili(await Ayarlar.yukle(), null)..bagli = false;
      await expectLater(
        c.tailscaleProfilEkle('localhost', port: sahte.port),
        throwsA(
          isA<KopruHatasi>().having((e) => '$e', '', contains('girilmemiş')),
        ),
      );
      expect(gelen.where((x) => x != '/saglik'), isEmpty);
      expect(c.ayarlar.kopruProfilleri, isEmpty);
      // Cihaz ağda görünse de ad ağın dışına çıkıyorsa yine istenmez.
      Tailnet.durum = () async => (ip: '100.99.1.2', ad: 'tab.tail1.ts.net');
      final vpn = Tailnet.vpn;
      addTearDown(() => Tailnet.vpn = vpn);
      for (final acik in [false, true]) {
        Tailnet.vpn = () async => acik;
        await expectLater(
          c.tailscaleProfilEkle('localhost', port: sahte.port),
          throwsA(
            isA<KopruHatasi>().having((e) => '$e', '', contains('bulunamadı')),
          ),
        );
      }
      expect(await Tailnet.ipsi('100.99.1.2'), '100.99.1.2');
      expect(await Tailnet.ipsi('localhost'), isNull);
      // Köprünün Tailscale'i bağlıyken başka yoldan da denenmez.
      c.bagli = true;
      await expectLater(
        c.tailscaleProfilEkle('localhost', port: sahte.port),
        throwsA(isA<KopruHatasi>()),
      );
      expect(gelen.where((x) => x != '/saglik'), isEmpty);
      expect(c.ayarlar.kopruProfilleri, isEmpty);
      expect((await c.tailscaleMakineleri()).single['ad'], 'ofis');
    },
  );
}
