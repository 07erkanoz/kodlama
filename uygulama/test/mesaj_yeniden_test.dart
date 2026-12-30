import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter_test/flutter_test.dart';

import 'kopru_selami.dart';

/// Sahte köprü: ilk [yut] mesajın yanıtını vermeden bağlantıyı koparır.
class _Kopru {
  int yut = 1;
  bool kimlikBilir = true;
  String? hata;
  final gelen = <Map<String, dynamic>>[];
  late HttpServer _s;
  int get port => _s.port;

  Future<void> ac() async {
    _s = await HttpServer.bind('127.0.0.1', 0);
    _s.listen((i) async {
      final ws = await WebSocketTransformer.upgrade(i);
      ws.listen((ham) {
        if (selamYaniti(ham) case final y?) return ws.add(y);
        final m = jsonDecode(ham as String) as Map<String, dynamic>;
        if (m['op'] == 'gonder') {
          gelen.add(m);
          if (yut-- > 0) {
            unawaited(ws.close());
            return;
          }
        }
        ws.add(
          jsonEncode({
            'no': m['no'],
            if (m['op'] == 'gonder' && hata != null)
              'hata': hata
            else
              'sonuc': {'mesaj_kimligi': kimlikBilir, 'kimlik': 'k'},
          }),
        );
      });
    });
  }

  Future<void> kapat() => _s.close(force: true);
}

void main() {
  late _Kopru kopru;
  late KopruIstemci istemci;
  final mesaj = {'oturum': 'o', 'metin': 'selam', 'ekler': <String>[]};

  setUp(() async {
    kopru = _Kopru();
    await kopru.ac();
    istemci = KopruIstemci(port: kopru.port, token: 't');
  });
  tearDown(() async {
    await istemci.kapat();
    await kopru.kapat();
  });

  test(
    'yanıtı kaybolan mesaj bağlanınca aynı kimlikle yeniden gider',
    () async {
      await istemci.baglan();
      await istemci.mesajGonder(mesaj);
      expect(kopru.gelen.length, 2);
      expect(kopru.gelen[0]['mesaj'], kopru.gelen[1]['mesaj']);
      expect(kopru.gelen[0]['yeniden'], isNull);
      expect(kopru.gelen[1]['yeniden'], isTrue);
      // aynı metin bilerek bir daha yazılırsa yeni mesajdır
      await istemci.mesajGonder(mesaj);
      expect(kopru.gelen[2]['mesaj'], isNot(kopru.gelen[0]['mesaj']));
      expect(kopru.gelen[2]['yeniden'], isNull);
    },
  );

  test(
    'eski köprüde kendiliğinden yinelenmez, elle gönderince aynı kimlik gider',
    () async {
      kopru.kimlikBilir = false;
      await istemci.baglan();
      await expectLater(
        istemci.mesajGonder(mesaj),
        throwsA(isA<KopruHatasi>().having((e) => e.ulasmadi, 'ulasmadi', true)),
      );
      expect(kopru.gelen.length, 1);
      while (istemci.durum.value != BaglantiDurumu.bagli) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await istemci.mesajGonder(mesaj);
      expect(kopru.gelen[1]['mesaj'], kopru.gelen[0]['mesaj']);
    },
  );

  test(
    'uygulama kapanıp açılınca da kimlik aynı; on dakika sonra yeni',
    () async {
      String? kayit;
      KopruIstemci.ulasmayaniSakla(null, (v) => kayit = v);
      addTearDown(() => KopruIstemci.ulasmayaniSakla(null, (_) {}));
      kopru.kimlikBilir = false;
      await istemci.baglan();
      final ilk = istemci.mesajGonder(mesaj);
      // Yanıt beklenirken kapansa bile yazılmış olur; metnin kendisi yazılmaz.
      expect(kayit, isNot(contains('selam')));
      expect(jsonDecode(kayit!), contains('o'));
      await expectLater(ilk, throwsA(isA<KopruHatasi>()));
      final beklerken = kayit!;
      Future<void> acilis(String k) async {
        KopruIstemci.ulasmayaniSakla(k, (v) => kayit = v);
        while (istemci.durum.value != BaglantiDurumu.bagli) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        await istemci.mesajGonder(mesaj);
      }

      await acilis(beklerken);
      expect(kopru.gelen[1]['mesaj'], kopru.gelen[0]['mesaj']);
      expect(kopru.gelen[1]['yeniden'], isTrue);
      expect(kayit, '{}');
      final eski = (jsonDecode(beklerken) as Map)['o'] as List;
      eski[2] = (eski[2] as int) - 11 * 60000;
      await acilis(jsonEncode({'o': eski}));
      expect(kopru.gelen[2]['mesaj'], isNot(kopru.gelen[0]['mesaj']));
      expect(kopru.gelen[2]['yeniden'], isNull);
      KopruIstemci.ulasmayaniSakla('bozuk', (_) {});
    },
  );

  test('köprü "olmaz" derse yinelenmez', () async {
    kopru
      ..yut = 0
      ..hata = 'çalışan bir iş var';
    await istemci.baglan();
    await expectLater(istemci.mesajGonder(mesaj), throwsA(isA<KopruHatasi>()));
    expect(kopru.gelen.length, 1);
  });
}
