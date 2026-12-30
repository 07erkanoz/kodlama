import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atolye/arayuz/baglanti_seridi.dart';
import 'package:atolye/ekran/ana_ekran.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kopru_selami.dart';

/// Yazılanın kaybolmaması ve kopan bağlantının söylenmesi.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<Calisma> kur() async {
    SharedPreferences.setMockInitialValues({'kurulumBitti': true});
    return Calisma(await Ayarlar.yukle());
  }

  testWidgets('telefon katlanınca ve dönünce yazılan mesaj kalır', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 900);
    final c = await kur();
    await t.pumpWidget(MaterialApp(home: AnaEkran(calisma: c)));
    await t.pump();
    await t.enterText(find.byType(EditableText).first, 'yarım kalan yazı');
    for (final b in const [Size(850, 900), Size(1300, 900), Size(400, 900)]) {
      t.view.physicalSize = b;
      await t.pump();
      await t.pump();
      expect(find.text('yarım kalan yazı'), findsOneWidget, reason: '$b');
    }
    // Sohbet açıkken de; başka sohbete geçince de.
    await t.runAsync(() async {
      unawaited(c.sec({'id': 'a', 'ajan': 'claude', 'cwd': '/p'}));
    });
    await t.pump();
    await t.enterText(find.byType(EditableText).first, 'a için');
    t.view.physicalSize = const Size(850, 900);
    await t.pump();
    await t.pump();
    expect(find.text('a için'), findsOneWidget);
    await t.runAsync(() async {
      unawaited(c.sec({'id': 'b', 'ajan': 'claude', 'cwd': '/p'}));
    });
    await t.pump();
    expect(find.text('a için'), findsNothing);
    await t.runAsync(() async {
      unawaited(c.sec({'id': 'a', 'ajan': 'claude', 'cwd': '/p'}));
    });
    await t.pump();
    expect(find.text('a için'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  test(
    'yanıt vermeyen köprü: öne gelince kopuk sayılır, yeniden bağlanılır',
    () async {
      var baglanan = 0;
      final s = await HttpServer.bind('127.0.0.1', 0);
      s.listen((r) async {
        final ws = await WebSocketTransformer.upgrade(r);
        final ilk = ++baglanan == 1;
        ws.listen((h) {
          if (selamYaniti(h) case final y?) return ws.add(y);
          final m = jsonDecode('$h') as Map;
          if (ilk && m['op'] != 'hello') return; // bilgisayar uyudu
          ws.add(jsonEncode({'no': m['no'], 'sonuc': {}}));
        });
      });
      final i = KopruIstemci(port: s.port, token: 't');
      await i.baglan();
      expect(i.durum.value, BaglantiDurumu.bagli);
      await i.yokla();
      expect(i.durum.value, BaglantiDurumu.kapali);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect((i.durum.value, baglanan), (BaglantiDurumu.bagli, 2));
      await i.kapat();
      // bağlanırken kapatılan istemci bağlı kalmaz
      final j = KopruIstemci(port: s.port, token: 't');
      final b = j.baglan();
      await j.kapat();
      await b;
      expect(j.durum.value, BaglantiDurumu.kapali);
      await s.close(force: true);
    },
  );

  testWidgets('bağlantı yoksa şerit çıkar; hiç başlamadıysa çıkmaz', (t) async {
    final c = await kur();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BaglantiSeridi(calisma: c)),
      ),
    );
    await t.pump(const Duration(seconds: 10));
    expect(find.text('Yeniden dene'), findsNothing);
    c.basladiSay();
    await t.pump(const Duration(seconds: 7));
    expect(find.text('Yeniden dene'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });

  test('köprü güncellemesi çalışan işi bekler, iş bitince yapılır', () async {
    var guncelleme = 0;
    WebSocket? soket;
    final s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((r) async {
      final ws = soket = await WebSocketTransformer.upgrade(r);
      ws.listen((h) {
        if (selamYaniti(h) case final y?) return ws.add(y);
        final m = jsonDecode('$h') as Map;
        if (m['op'] == 'kopru_guncelle') guncelleme++;
        ws.add(
          jsonEncode({
            'no': m['no'],
            'sonuc': switch (m['op']) {
              'durum' => {
                'surum': '0.1.0',
                'yetenekler': ['kopru_guncelle'],
              },
              'oturumlar' => {
                'oturumlar': [
                  {
                    'id': 'o',
                    'ajan': 'claude',
                    'cwd': '/p',
                    'durum': 'calisiyor',
                  },
                ],
              },
              _ => <String, dynamic>{},
            },
          }),
        );
      });
    });
    final c = await kur();
    c.ayarlar.kopruProfilleri = [
      {
        'id': 'p',
        'ad': 'ofis',
        'token': 't',
        'ts_adres': '127.0.0.1',
        'ts_port': s.port,
      },
    ];
    c.ayarlar.etkinProfil = 'p';
    c.istemci = KopruIstemci(port: s.port, token: 't');
    c.olaylariDinle();
    await c.istemci.baglan();
    await c.yenile();
    expect((c.kopruEski, guncelleme), (true, 0));
    soket!.add(jsonEncode({'ev': 'durum', 'oturum': 'o', 'durum': 'bos'}));
    for (var i = 0; i < 40 && guncelleme == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(guncelleme, 1);
    c.dispose();
    await s.close(force: true);
  });
}
