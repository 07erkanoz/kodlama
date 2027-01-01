import 'dart:convert';

import 'package:atolye/ekran/oturum_listesi.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/makine.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Başka makinedeki sohbete dokununca o makineye geçilir: kenar çubuğu
/// boşalıp yeniden dolmamalı.
class _Istemci extends KopruIstemci {
  _Istemci() : super(port: 1, token: 't');
  final istenen = <String>[];
  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> p = const {},
  ]) async {
    istenen.add('$op ${p['oturum'] ?? ''}'.trim());
    return {'olaylar': <Map>[], 'bekleyen': <String>[]};
  }
}

class _C extends Calisma {
  _C(super.a) {
    istemci = _Istemci()..durum.value = BaglantiDurumu.bagli;
  }

  /// Ağ yok: yeni bağlantı elle "bağlandı" yapılır.
  @override
  Future<void> yenidenKur() async => istemci = _Istemci();
}

Map<String, dynamic> _o(String id, String cwd, num zaman) => {
  'id': id,
  'baslik': 'sohbet $id',
  'ajan': 'claude',
  'cwd': '/p/$cwd',
  'durum': 'bos',
  'guncelleme': zaman,
};

Future<_C> _kur() async {
  SharedPreferences.setMockInitialValues({});
  final a = await Ayarlar.yukle();
  a.kopruProfilleri = [
    {'id': 'p1', 'ad': 'ofis', 'port': 2, 'token': 'x', 'ts_adres': 'ofis'},
  ];
  final c = _C(a)
    ..oturumlar = [_o('a', 'ev', 2)]
    ..kotalar = {
      'claude': [
        {'ad': 'yerel', 'kullanim': 1},
      ],
    };
  c.arkaMakineler['p1'] =
      Makine(id: 'p1', ad: 'ofis', tunel: () async => throw 'yok')
        ..oturumlar = [_o('b', 'is', 1), _o('c', 'is', 0)]
        ..kotalar = {
          'claude': [
            {'ad': 'ofis', 'kullanim': 2},
          ],
        };
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('başka makinedeki sohbete dokununca liste yerinde kalır', (
    t,
  ) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(300, 900);
    addTearDown(t.view.reset);
    final c = await _kur();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OturumListesi(calisma: c)),
      ),
    );
    // Her makine kendi başlığında; projeleri elle açılır.
    for (final p in ['ev', 'is']) {
      await t.tap(find.text(p));
      await t.pump();
    }
    final yerler = {
      for (final x in ['a', 'b', 'c']) x: t.getTopLeft(find.text('sohbet $x')),
    };
    await t.tap(find.text('sohbet b'));
    // Bağlantı kurulana kadar her karede: hepsi aynı yerde.
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
      for (final x in yerler.keys) {
        expect(t.getTopLeft(find.text('sohbet $x')), yerler[x], reason: x);
      }
      expect(find.textContaining('bağlanılıyor'), findsNothing);
    }
    expect(c.etkinMakine, 'p1');
    expect(c.acilan, 'b');
    expect(c.kotalar['claude']!.single['ad'], 'ofis');
    expect(c.arkaMakineler.keys, ['yerel']);
    expect(c.arkaMakineler['yerel']!.oturumlar.single['id'], 'a');

    // Beklerken öteki sohbete dokunulursa yalnız o açılır.
    await t.tap(find.text('sohbet c'));
    await t.pump();
    final i = c.istemci as _Istemci;
    i.durum.value = BaglantiDurumu.bagli;
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(c.secili?.id, 'c');
    expect(c.acilan, isNull);
    expect(i.istenen, isNot(contains('gecmis b')));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await t.pump(const Duration(seconds: 30));
  });

  test('bekleyen sohbet, makine elle değişince açılmaz', () async {
    final c = await _kur();
    final bekle = c.makinedeAc('p1', _o('b', 'is', 1));
    expect(c.acilan, 'b');
    await c.profilSec(null);
    expect(c.acilan, isNull);
    await c.profilSec('p1');
    c.istemci.durum.value = BaglantiDurumu.bagli;
    await bekle;
    expect(c.secili, isNull);
    c.dispose();
  });

  test('bağlı olmayan makinenin işi etkin makineye gönderilmez', () async {
    final c = await _kur();
    final i = c.istemci as _Istemci;
    expect(() => c.isiDurdur('p1', 'b'), throwsStateError);
    expect(() => c.iseYaz('p1', 'b', 'x'), throwsStateError);
    expect(i.istenen, isEmpty);
    c.dispose();
  });

  test(
    'bırakılan makine bir kez bağlanır, geri dönünce listesi durur',
    () async {
      final c = await _kur();
      await c.profilSec('p1');
      expect(jsonEncode(c.oturumlar.map((o) => o['id']).toList()), '["b","c"]');
      await c.profilSec(null);
      expect(c.oturumlar.single['id'], 'a');
      expect(c.arkaMakineler['p1']!.oturumlar.length, 2);
      expect(c.arkaMakineler['p1']!.basladi, isFalse);
      c.dispose();
    },
  );
}
