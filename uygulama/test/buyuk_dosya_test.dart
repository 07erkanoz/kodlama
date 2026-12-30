import 'dart:convert';
import 'dart:io';

import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kopru_selami.dart';

/// Büyük dosya sohbetin tünelinden değil, ayrı bir tünelden iner. Bu cihazın
/// köprüsünün yerine yalnız tunel_ac'a yanıt veren bir sunucu geçer.
void main() {
  late HttpServer kopru;
  late Calisma c;
  final istekler = <Map<String, dynamic>>[];
  var bozuk = false;

  setUp(() async {
    istekler.clear();
    bozuk = false;
    kopru = await HttpServer.bind('127.0.0.1', 0);
    kopru.listen((i) async {
      final ws = await WebSocketTransformer.upgrade(i);
      ws.listen((m) {
        if (selamYaniti(m) case final y?) return ws.add(y);
        final j = jsonDecode(m as String) as Map<String, dynamic>;
        if (j['op'] == 'tunel_ac') istekler.add(j);
        ws.add(
          jsonEncode(
            j['op'] == 'tunel_ac' && bozuk
                ? {'no': j['no'], 'hata': 'açılamadı'}
                : {
                    'no': j['no'],
                    'sonuc': {'port': 4242},
                  },
          ),
        );
      });
    });
    SharedPreferences.setMockInitialValues({'token': 't'});
    final a = await Ayarlar.yukle();
    a.port = kopru.port;
    a.kopruProfilleri = [
      {'id': 'p1', 'ad': 'ofis', 'sunucu': 'ofis', 'port': 8765, 'token': 't'},
    ];
    a.etkinProfil = 'p1';
    c = Calisma(a);
  });
  tearDown(() => kopru.close(force: true));

  test(
    'büyük dosya ve APK ayrı tünelden, küçük dosya sohbetinkinden',
    () async {
      final sohbetinki = c.istemci.port;
      for (final (yol, boyut, ayri) in [
        ('/p/film.mp4', 50 << 20, true),
        ('/p/a.apk', null, true),
        ('/p/Arşiv.ZIP', null, true),
        ('/p/küçük.zip', 9000, false),
        ('/p/not.txt', 2000, false),
        ('/p/bilinmeyen.bin', null, false),
        ('/p/a.apk.atolye-github', 50 << 20, false),
      ]) {
        istekler.clear();
        final u = await c.dosyaAdresi(yol, boyut: boyut)();
        expect(u.port, ayri ? 4242 : sohbetinki, reason: yol);
        expect(u.queryParameters['yol'], yol);
        expect(istekler.length, ayri ? 1 : 0);
        if (ayri) expect(istekler.single['buyuk'], isTrue);
      }
    },
  );

  test('ayrı tünel açılamazsa dosya sohbetin tünelinden iner', () async {
    bozuk = true;
    final u = await c.dosyaAdresi('/p/a.apk')();
    expect(u.port, c.istemci.port);
    expect(istekler, hasLength(1));
  });
}
