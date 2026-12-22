import 'dart:convert';
import 'dart:io';

import 'package:atolye_baglanti/atolye_baglanti.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sahte köprü: sözleşmenin (BELGE.md) sunucu tarafı.
Future<HttpServer> kopru(
  void Function(WebSocket ws, Map<String, dynamic> m) isle,
) async {
  final s = await HttpServer.bind('127.0.0.1', 0);
  s.listen((r) async {
    final ws = await WebSocketTransformer.upgrade(r);
    ws.listen((h) => isle(ws, (jsonDecode('$h') as Map).cast()));
  });
  return s;
}

void main() {
  const tanitim = AtolyeTanitim(ad: 'Deneme', kimlik: 'com.ornek.deneme');

  Future<Atolye> kur(HttpServer s) async {
    final a = Atolye(tanitim: tanitim, portBul: () async => s.port);
    await a.depo.yaz(AtolyeIzni(s.port, 'anahtar'));
    return a;
  }

  test('izin ister, anahtarı saklar', () async {
    final s = await kopru((ws, m) {
      expect(m['op'], 'izin_iste');
      expect(m['kimlik'], 'com.ornek.deneme');
      ws.add(
        jsonEncode({
          'no': m['no'],
          'sonuc': {'token': 't1', 'port': 1234},
        }),
      );
    });
    final a = Atolye(tanitim: tanitim, portBul: () async => s.port);
    expect(await a.bagli, isFalse);
    await a.baglan();
    expect((await a.depo.oku())!.anahtar, 't1');
    await s.close(force: true);
  });

  test(
    'sohbet: araçtan sonraki metin yanıttır, onay sorulmazsa reddedilir',
    () async {
      final kararlar = <String>[];
      final s = await kopru((ws, m) {
        void yay(Map o) => ws.add(jsonEncode({'oturum': 'o1', ...o}));
        ws.add(
          jsonEncode({
            'no': m['no'],
            'sonuc': m['op'] == 'oturum_ac'
                ? {
                    'oturum': {'id': 'o1'},
                  }
                : {},
          }),
        );
        if (m['op'] == 'gonder') {
          yay({'ev': 'metin', 'anahtar': 'a', 'metin': 'Bakıyorum'});
          yay({'ev': 'arac', 'aid': '1', 'ad': 'Bash'});
          yay({'ev': 'onay', 'rid': 'r1', 'arac': 'Bash', 'ozet': 'ls'});
        }
        if (m['op'] == 'onay') {
          kararlar.add('${m['karar']}');
          yay({'ev': 'parca', 'anahtar': 'b', 'metin': 'Mer'});
          yay({'ev': 'parca', 'anahtar': 'b', 'metin': 'haba'});
          yay({'ev': 'bitti'});
        }
      });
      final a = await kur(s);
      final parcalar = <String>[];
      final y = await a.sor('selam', parca: parcalar.add);
      expect(y.metin, 'Merhaba');
      expect(y.oturum, 'o1');
      expect(kararlar, ['red']);
      expect(parcalar.last, 'Merhaba');
      await s.close(force: true);
    },
  );

  test(
    'izin kaldırılmışsa anahtar unutulur; eski köprünün metni de tanınır',
    () async {
      for (final ek in [
        {'kod': 'izin_yok'},
        <String, String>{},
      ]) {
        final s = await kopru((ws, m) async {
          ws.add(jsonEncode({'no': m['no'], 'hata': 'yetkisiz', ...ek}));
          await ws.close(4401, 'yetkisiz');
        });
        final a = await kur(s);
        await expectLater(
          a.tekTur('x'),
          throwsA(
            isA<AtolyeHatasi>().having((e) => e.izinGerek, 'izinGerek', isTrue),
          ),
        );
        expect(await a.bagli, isFalse);
        await s.close(force: true);
      }
    },
  );

  test('köprü kapalıysa ve tur hatayla biterse sabit kod', () async {
    final bos = await HttpServer.bind('127.0.0.1', 0);
    final port = bos.port;
    await bos.close(force: true);
    final a = Atolye(tanitim: tanitim, portBul: () async => port);
    await a.depo.yaz(AtolyeIzni(port, 'k'));
    await expectLater(
      a.tekTur('x'),
      throwsA(isA<AtolyeHatasi>().having((e) => e.kod, 'kod', 'kopru_kapali')),
    );
    final s = await kopru((ws, m) {
      ws.add(
        jsonEncode({
          'no': m['no'],
          'sonuc': {
            'oturum': {'id': 'o1'},
          },
        }),
      );
      if (m['op'] == 'gonder')
        ws.add(jsonEncode({'ev': 'bitti', 'oturum': 'o1', 'hata': 'olmadı'}));
    });
    await expectLater(
      (await kur(s)).sor('x'),
      throwsA(isA<AtolyeHatasi>().having((e) => e.kod, 'kod', 'ajan_hatasi')),
    );
    await s.close(force: true);
  });
}
