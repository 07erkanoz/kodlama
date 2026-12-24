import 'dart:async';
import 'dart:convert';

import 'package:atolye/model/bildirim_yoneticisi.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/widget_yoneticisi.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Akış widget'ı baştan sona: ana ekrandaki widget'ın sohbeti izlenir,
/// satırları Android'e gider, widget'tan gelen komut köprüye ulaşır.
void main() {
  const kanal = MethodChannel('atolye/bildirim');

  testWidgets('seçilen sohbet izlenir, komut köprüye gider', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final k = _Kopru();
    c.istemci = k;
    k.durum.value = BaglantiDurumu.bagli;
    c.oturumlar = [
      for (final id in ['a', 'b'])
        {
          'id': id,
          'ajan': 'claude',
          'baslik': id,
          'durum': 'bos',
          'guncelleme': 1,
        },
    ];
    String? secili;
    final akislar = <Map>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanal, (m) async {
      if (m.method == 'widgetListe') {
        return [
          {
            'kimlik': 4,
            'tur': 'akis',
            'gen': 340.0,
            'yuk': 180.0,
            'oturum': ?secili,
          },
        ];
      }
      if (m.method == 'widgetAkis') {
        akislar.add(jsonDecode((m.arguments as Map)['json'] as String) as Map);
      }
      return null;
    });
    Future<Object?> android(String ad, Object? veri) async {
      final yanit = Completer<ByteData?>();
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        kanal.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(ad, veri)),
        yanit.complete,
      );
      return const StandardMethodCodec().decodeEnvelope((await yanit.future)!);
    }

    final gezgin = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      MaterialApp(navigatorKey: gezgin, home: const Scaffold()),
    );
    final b = BildirimYoneticisi(c);
    WidgetYoneticisi(c, b, gezgin);
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 2));
    expect(akislar.last.keys, ['a']);
    expect((akislar.last['a'] as Map)['satirlar'], [
      {'t': 'sen', 'm': 'geçmiş a'},
    ]);

    // Widget'ta başka sohbet seçildi: eskisi bırakılır.
    secili = 'b';
    await android('eylem', 'akisSecimi');
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 2));
    expect(akislar.last.keys, ['b']);

    // Canlı olay satıra düşer; bir saniyede en çok bir çizim.
    final once = akislar.length;
    for (var i = 0; i < 20; i++) {
      k.olay.add({'ev': 'kullanici', 'metin': 'yeni $i', 'oturum': 'b'});
    }
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(akislar.length, once + 1);
    expect(((akislar.last['b'] as Map)['satirlar'] as List).last, {
      't': 'sen',
      'm': 'yeni 19',
    });

    expect(
      await android('akisKomut', {'oturum': 'b', 'metin': 'Devam et'}),
      isNull,
    );
    expect(k.gelen.last.$1, 'gonder');
    expect(k.gelen.last.$2['oturum'], 'b');
    expect(k.gelen.last.$2['metin'], 'Devam et');
    expect(await android('akisKomut', {'oturum': 'b', 'metin': null}), isNull);
    expect(k.gelen.last.$1, 'durdur');

    k.durum.value = BaglantiDurumu.kapali;
    expect(
      await android('akisKomut', {'oturum': 'b', 'metin': 'x'}),
      'Köprüye bağlı değil',
    );
    debugDefaultTargetPlatformOverride = null;
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 1));
  });
}

class _Kopru extends KopruIstemci {
  _Kopru() : super(port: 1, token: 't');
  final olay = StreamController<Map<String, dynamic>>.broadcast(sync: true);
  final gelen = <(String, Map<String, dynamic>)>[];

  @override
  Stream<Map<String, dynamic>> get olaylar => olay.stream;

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> p = const {},
  ]) async {
    if (op == 'gonder' || op == 'durdur') gelen.add((op, p));
    if (op == 'gecmis') {
      return {
        'oturum': {'id': p['oturum'], 'ajan': 'claude', 'durum': 'bos'},
        'olaylar': [
          {'ev': 'kullanici', 'metin': 'geçmiş ${p['oturum']}'},
        ],
      };
    }
    return {};
  }
}
