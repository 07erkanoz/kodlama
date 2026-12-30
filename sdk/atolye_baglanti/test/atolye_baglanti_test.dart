import 'dart:convert';
import 'dart:io';

import 'package:atolye_baglanti/atolye_baglanti.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sahte köprü: sözleşmenin (BELGE.md) sunucu tarafı. [eski]: "selam"ı tanımaz.
Future<HttpServer> kopru(
  void Function(WebSocket ws, Map<String, dynamic> m) isle, {
  bool eski = true,
}) async {
  final s = await HttpServer.bind('127.0.0.1', 0);
  s.listen((r) async {
    final ws = await WebSocketTransformer.upgrade(r);
    ws.listen((h) async {
      final m = (jsonDecode('$h') as Map).cast<String, dynamic>();
      if (!eski || m['op'] != 'selam') return isle(ws, m);
      ws.add(jsonEncode({'no': m['no'], 'hata': 'yetkisiz'}));
      await ws.close(4401, 'yetkisiz');
    });
  });
  return s;
}

/// İlk yazması geç biten depo.
class _GecDepo implements AtolyeDepo {
  AtolyeIzni? _izin;
  var _yavas = true;

  @override
  Future<AtolyeIzni?> oku() async => _izin;

  @override
  Future<void> yaz(AtolyeIzni? izin) async {
    final yavas = _yavas;
    _yavas = false;
    if (yavas) await Future<void>.delayed(const Duration(milliseconds: 200));
    _izin = izin;
  }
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

  test('yeniden bağlanınca kanıt bilgisi silinmez', () async {
    final s = await kopru((ws, m) {
      ws.add(
        jsonEncode({
          'no': m['no'],
          'sonuc': {'token': 'eski1', 'port': 1234},
        }),
      );
    });
    final a = Atolye(tanitim: tanitim, portBul: () async => s.port);
    await a.depo.yaz(const AtolyeIzni(1, 'kanitli:eski1'));
    await a.baglan();
    expect((await a.depo.oku())!.anahtar, 'kanitli:eski1');
    await s.close(force: true);
  });

  test('geç biten yazma sonrakini ezmez', () async {
    final a = Atolye(tanitim: tanitim, depo: _GecDepo());
    final s = await kopru((ws, m) {
      ws.add(
        jsonEncode({
          'no': m['no'],
          'sonuc': {'token': 'gec', 'port': 1},
        }),
      );
    });
    final b = Atolye(
      tanitim: tanitim,
      depo: a.depo,
      portBul: () async => s.port,
    );
    final ilk = b.baglan();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await Future.wait([ilk, b.unut()]);
    expect(await b.bagli, isFalse);
    await s.close(force: true);
  });

  test('bağlanırken unutulan izin geri gelmez, yenisi silinmez', () async {
    String imza(String m) =>
        '${Hmac(sha256, utf8.encode('surec')).convert(utf8.encode(m))}';
    for (final tamam in [true, false]) {
      late Atolye a;
      final s = await kopru((ws, m) async {
        if (m['op'] == 'selam') {
          // Kullanıcı tam bu sırada izni kaldırır ya da yeniler.
          tamam
              ? await a.unut()
              : await a.depo.yaz(const AtolyeIzni(1, 'yeni'));
        }
        ws.add(
          jsonEncode({
            'no': m['no'],
            if (tamam)
              'sonuc': {'n': 'k', 'kanit': imza('kopru|${m['n']}|k')}
            else ...{
              'hata': 'yetkisiz',
              'kanit': true,
            },
          }),
        );
      }, eski: false);
      a = Atolye(tanitim: tanitim, portBul: () async => s.port);
      await a.depo.yaz(AtolyeIzni(s.port, 'surec'));
      await expectLater(a.tekTur('x'), throwsA(isA<AtolyeHatasi>()));
      expect((await a.depo.oku())?.anahtar, tamam ? null : 'yeni');
      await s.close(force: true);
    }
  });

  // Kanıt veren köprünün eski biçimli anahtarı da bir daha düz gitmez.
  for (final (t, gercek) in [
    ('ak1_gizli', true),
    ('ak1_gizli', false),
    ('gizli', true),
    ('gizli', false),
  ]) {
    test('anahtar gönderilmez: $t, ${gercek ? 'gerçek' : 'sahte'}', () async {
      String imza(String m) =>
          '${Hmac(sha256, utf8.encode(t)).convert(utf8.encode(m))}';
      final gelen = <String>[];
      var n = '';
      final s = await kopru((ws, m) {
        gelen.add(jsonEncode(m));
        if (m['op'] == 'selam') n = '${m['n']}';
        final tamam = m['op'] != 'hello' || m['kanit'] == imza('uygulama|$n|k');
        ws.add(
          jsonEncode({
            'no': m['no'],
            if (tamam)
              'sonuc': m['op'] == 'selam'
                  ? {'n': 'k', 'kanit': gercek ? imza('kopru|$n|k') : 'x'}
                  : {'metin': 'tamam'}
            else
              'hata': 'yetkisiz',
          }),
        );
      }, eski: false);
      final a = Atolye(tanitim: tanitim, portBul: () async => s.port);
      await a.depo.yaz(AtolyeIzni(s.port, t));
      gercek
          ? expect(await a.tekTur('x'), 'tamam')
          : await expectLater(a.tekTur('x'), throwsA(isA<AtolyeHatasi>()));
      expect(gelen.join(), isNot(contains(t)));
      expect(gelen, hasLength(gercek ? 3 : 1));
      expect(await a.bagli, isTrue, reason: 'izin silinmez');
      await s.close(force: true);
      if (!gercek) return;

      // Yerine "eski köprüyüm" diyen bir program geçti.
      final sahte = <String>[];
      final s2 = await HttpServer.bind('127.0.0.1', 0);
      s2.listen((r) async {
        final ws = await WebSocketTransformer.upgrade(r);
        ws.listen((h) async {
          sahte.add('$h');
          final no = (jsonDecode('$h') as Map)['no'];
          ws.add(jsonEncode({'no': no, 'hata': 'yetkisiz'}));
          await ws.close(4401, 'yetkisiz');
        });
      });
      final b = Atolye(
        tanitim: tanitim,
        depo: a.depo,
        portBul: () async => s2.port,
      );
      final izin = (await a.depo.oku())!.anahtar;
      await b.depo.yaz(AtolyeIzni(s2.port, izin));
      await expectLater(
        b.tekTur('x'),
        throwsA(
          isA<AtolyeHatasi>().having((e) => e.kod, 'kod', 'kopru_kapali'),
        ),
      );
      expect(sahte, hasLength(1));
      expect(sahte.single, isNot(contains(t)));
      expect(await b.bagli, isTrue);
      await s2.close(force: true);
    });
  }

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
