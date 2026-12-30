import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atolye/servis/kanit.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

String _imza(String t, String m) =>
    '${Hmac(sha256, utf8.encode(t)).convert(utf8.encode(m))}';

/// Bağlananın gönderdiği her şeyi tutan, [cevap]la yanıt veren sunucu; cevap
/// null ise eski köprü gibi "yetkisiz" deyip kapatır.
class _Sunucu {
  _Sunucu(this._s, this.cevap) {
    _s.listen((r) async {
      final ws = await WebSocketTransformer.upgrade(r);
      ws.listen((h) async {
        gelen.add('$h');
        final m = (jsonDecode('$h') as Map).cast<String, dynamic>();
        final c = cevap(m);
        ws.add(
          jsonEncode({
            'no': m['no'],
            ...c ?? {'hata': 'yetkisiz', 'kod': 'izin_yok'},
          }),
        );
        if (c == null || c['hata'] != null) await ws.close(4401, 'yetkisiz');
      }, onError: (_) {});
    });
  }

  static Future<_Sunucu> ac(
    Map<String, dynamic>? Function(Map<String, dynamic>) cevap,
  ) async => _Sunucu(await HttpServer.bind('127.0.0.1', 0), cevap);

  final HttpServer _s;
  Map<String, dynamic>? Function(Map<String, dynamic>) cevap;
  final gelen = <String>[];
  int get port => _s.port;
  Future<void> kapat() => _s.close(force: true);
}

Map<String, dynamic>? Function(Map<String, dynamic>) _yeni(String t) {
  var bizim = '', onun = '';
  return (m) {
    if (m['op'] == 'selam') {
      if (m['iz'] != Kanit.iz(t)) {
        return {'hata': 'yetkisiz', 'kod': 'izin_yok', 'kanit': true};
      }
      onun = m['n'] as String;
      bizim = 'ab' * 16;
      return {
        'sonuc': {'n': bizim, 'kanit': _imza(t, 'kopru|$onun|$bizim')},
      };
    }
    if (m['op'] == 'hello' && m['kanit'] != _imza(t, 'uygulama|$onun|$bizim')) {
      return {'hata': 'yetkisiz', 'kod': 'izin_yok'};
    }
    return {
      'sonuc': {'kimlik': 'k', 'sira': 0, 'onizleme': 'o', 'kok': '/k'},
    };
  };
}

Map<String, dynamic>? _eski(Map<String, dynamic> m) => m['op'] == 'selam'
    ? null
    : {
        'sonuc': {'kimlik': 'k', 'sira': 0},
      };

void main() {
  var yazilan = <String>[];
  setUp(() {
    yazilan = [];
    Kanit.sakla(const [], (v) => yazilan = v);
  });

  Future<KopruIstemci> bagla(int port, String token) async {
    final i = KopruIstemci(port: port, token: token);
    addTearDown(i.kapat);
    await i.baglan();
    return i;
  }

  test('yeni köprü: anahtar hiç gitmez, köprü hatırlanır', () async {
    final s = await _Sunucu.ac(_yeni('gizli-anahtar'));
    addTearDown(s.kapat);
    final i = await bagla(s.port, 'gizli-anahtar');
    expect(i.durum.value, BaglantiDurumu.bagli);
    expect(s.gelen.join(), isNot(contains('gizli-anahtar')));
    expect(yazilan, [Kanit.iz('gizli-anahtar')]);
    // Dosya adresleri de anahtarı taşımaz.
    for (final u in [i.dosyaAdresi('/a b'), i.kucukAdresi('/a b', 96)]) {
      expect(u.queryParameters['t'], startsWith('i.'));
      expect('$u', isNot(contains('gizli-anahtar')));
    }
  });

  test('eski köprü: eskisi gibi bağlanır, kanıtlı sayılmaz', () async {
    final s = await _Sunucu.ac(_eski);
    addTearDown(s.kapat);
    final i = await bagla(s.port, 'eski');
    expect(i.durum.value, BaglantiDurumu.bagli);
    expect(yazilan, isEmpty);
    expect(i.kucukAdresi('/a', 96).queryParameters['t'], 'eski');
  });

  test('kanıt vermiş köprünün yerine geçen program anahtarı alamaz', () async {
    for (final (t, once) in [('gizli', true), ('${Kanit.onek}gizli', false)]) {
      if (once) Kanit.isaretle(t);
      for (final c in <Map<String, dynamic>? Function(Map<String, dynamic>)>[
        _eski, // eski köprü taklidi
        (_) => {
          'sonuc': {'n': 'x', 'kanit': 'y' * 64},
        },
        (_) => {'sonuc': <String, dynamic>{}},
        (_) => {'hata': 'olmaz'},
      ]) {
        final s = await _Sunucu.ac(c);
        final i = await bagla(s.port, t);
        expect(i.durum.value, BaglantiDurumu.kapali);
        expect(i.yabanci, isTrue);
        expect(s.gelen, hasLength(1));
        expect(s.gelen.single, isNot(contains('gizli')));
        // Bağlanamadan açılan sayfa adresi de anahtarı vermez.
        expect('${i.sayfaAdresi('/k/p/a.html')}', isNot(contains('gizli')));
        // Asıl köprü geri gelince kendiliğinden bağlanır.
        s.cevap = _yeni(t);
        final bagli = Completer<void>();
        i.durum.addListener(() {
          if (i.durum.value == BaglantiDurumu.bagli && !bagli.isCompleted) {
            bagli.complete();
          }
        });
        await bagli.future.timeout(const Duration(seconds: 5));
        expect(i.yabanci, isFalse);
        await i.kapat();
        await s.kapat();
      }
    }
  });

  test(
    'ilk kez bağlanılan yerde yanlış kanıt: düz anahtara dönülmez',
    () async {
      final s = await _Sunucu.ac(
        (_) => {
          'sonuc': {'n': 'x', 'kanit': 'y' * 64},
        },
      );
      addTearDown(s.kapat);
      final i = await bagla(s.port, 'gizli');
      expect(i.yabanci, isTrue);
      expect(s.gelen.join(), isNot(contains('gizli')));
    },
  );

  test('anahtar kaldırılmış: yetkisiz, düz anahtar denenmez', () async {
    final s = await _Sunucu.ac(_yeni('baska'));
    addTearDown(s.kapat);
    final i = await bagla(s.port, 'gizli');
    expect(i.durum.value, BaglantiDurumu.yetkisiz);
    expect(s.gelen, hasLength(1));
  });

  test('imzadaki gün köprünün saatine göredir', () {
    Kanit.isaretle('t');
    final simdi = DateTime.now().millisecondsSinceEpoch / 1000;
    int gun() => int.parse(Kanit.dosyaImzasi('t', 'al', '/a')!.split('.')[2]);
    final bugun = gun();
    Kanit.saat('t', simdi + 10 * 86400);
    expect(gun(), bugun + 10);
  });
}
