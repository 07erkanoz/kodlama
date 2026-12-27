import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/mesaj_kutusu.dart';
import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/model/sesli_konusma.dart';
import 'package:atolye/servis/dikte.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Mikrofonla yazma: klavye açılmadan sözler kutuya düşer. KARE_DIZIN
/// verilirse kutunun görüntüsü de yazılır.
void main() {
  const kanal = MethodChannel('atolye/dikte');
  final dizin = Platform.environment['KARE_DIZIN'];
  final gelen = <String>[];
  var tanima = true, izin = true;
  var sonSoz = '';

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    gelen.clear();
    tanima = izin = true;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(kanal, (c) async {
      gelen.add(c.method);
      if (c.method == 'var') return tanima;
      if (c.method == 'bitir') return sonSoz;
      return null;
    });
    m.setMockMethodCallHandler(
      const MethodChannel('atolye/bildirim'),
      (c) async => c.method == 'mikrofonIzni' ? izin : null,
    );
  });

  Future<void> android(WidgetTester t, String ad, Object? veri) async {
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      kanal.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(ad, veri)),
      (_) {},
    );
    await t.pump();
  }

  Future<(TextEditingController, List<String>)> kur(
    WidgetTester t, {
    double en = 412,
    double yazi = 1,
    bool koyu = false,
  }) async {
    t.view.physicalSize = Size(en, 500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final d = TextEditingController(), giden = <String>[];
    addTearDown(d.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: koyu ? Tema.koyu() : Tema.acik(),
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(en, 500),
            textScaler: TextScaler.linear(yazi),
          ),
          child: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: RepaintBoundary(
                key: const ValueKey('kare'),
                child: MesajKutusu(
                  denetleyici: d,
                  gonder: () {
                    giden.add(d.text);
                    d.clear();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return (d, giden);
  }

  Future<void> bas(WidgetTester t, String ipucu) async {
    await t.tap(find.byTooltip(ipucu));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
  }

  Future<void> bitir(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  }

  for (final (en, yazi) in [(320.0, 1.0), (320.0, 1.4), (780.0, 1.0)]) {
    testWidgets('sözler yazının sonuna düşer, kutuda kalır '
        '(${en.toInt()}, $yazi)', (t) async {
      final (d, giden) = await kur(t, en: en, yazi: yazi);
      d.text = 'Merhaba.';
      await t.pump();
      await bas(t, 'Mikrofonla yaz');
      expect(gelen, ['var', 'basla']);
      expect(find.byType(TextField), findsNothing, reason: 'klavye açılmaz');
      await android(t, 'soz', {'kesin': 'Fatura listesi', 'ara': 'donu'});
      await android(t, 'seviye', .7);
      expect(
        find.textContaining('Merhaba. Fatura listesi donu'),
        findsOneWidget,
      );
      expect(d.text, 'Merhaba.', reason: 'bitmeden kutu değişmez');
      sonSoz = 'Fatura listesi donuyor';
      await bas(t, 'Kutuda bırak');
      expect(d.text, 'Merhaba. Fatura listesi donuyor');
      expect(giden, isEmpty);
      expect(find.byType(TextField), findsOneWidget);
      expect(t.takeException(), isNull);
      await bitir(t);
    });
  }

  testWidgets('hemen gönder; vazgeçince yazı olduğu gibi kalır', (t) async {
    final (d, giden) = await kur(t);
    await bas(t, 'Mikrofonla yaz');
    await android(t, 'soz', {'kesin': '', 'ara': 'testleri çalıştır'});
    sonSoz = 'Testleri çalıştır.';
    await bas(t, 'Hemen gönder');
    expect(giden, ['Testleri çalıştır.']);

    d.text = 'yarım';
    await t.pump();
    await bas(t, 'Mikrofonla yaz');
    await android(t, 'soz', {'kesin': 'yanlış söz', 'ara': ''});
    await bas(t, 'Vazgeç');
    expect(d.text, 'yarım');
    expect(gelen.last, 'vazgec');
    // Geç kalan olay kutuyu değiştirmez.
    await android(t, 'soz', {'kesin': 'geç', 'ara': ''});
    expect(d.text, 'yarım');
    await bitir(t);
  });

  testWidgets('kendiliğinden durunca duyulan kaybolmaz, nedeni görünür', (
    t,
  ) async {
    final (d, _) = await kur(t);
    await bas(t, 'Mikrofonla yaz');
    await android(t, 'durdu', {'neden': 'ag', 'metin': 'yarım kalan söz'});
    await t.pump();
    expect(d.text, 'yarım kalan söz');
    expect(find.textContaining('internetini denetle'), findsOneWidget);
    await bitir(t);
  });

  testWidgets('izin ya da tanıma yoksa söylenir; konuşurken mikrofon kapalı', (
    t,
  ) async {
    final (d, _) = await kur(t);
    izin = false;
    await bas(t, 'Mikrofonla yaz');
    expect(find.text('Mikrofon izni verilmedi.'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(gelen, isNot(contains('basla')));

    gelen.clear();
    SesliKonusma.herhangiAcik.value = true;
    await t.pump();
    await bas(t, 'Mikrofonla yaz');
    expect(gelen, isEmpty);
    SesliKonusma.herhangiAcik.value = false;
    expect(d.text, isEmpty);
    await bitir(t);
  });

  test('ekleme: boşluk bir kez konur', () {
    expect(Dikte.ekle('', ' a '), 'a');
    expect(Dikte.ekle('x', 'a'), 'x a');
    expect(Dikte.ekle('x ', 'a'), 'x a');
    expect(Dikte.ekle('x\n', 'a'), 'x\na');
    expect(Dikte.ekle('x', ' '), 'x');
    debugDefaultTargetPlatformOverride = null;
  });

  if (dizin != null) {
    testWidgets('görüntü', (t) async {
      Future<void> yukle(String ad, String yol) async {
        final y = FontLoader(ad)
          ..addFont(
            File(yol).readAsBytes().then((b) => ByteData.sublistView(b)),
          );
        await y.load();
      }

      await t.runAsync(() async {
        const kok = '/opt/flutter/bin/cache/artifacts/material_fonts';
        await yukle('Roboto', '$kok/Roboto-Regular.ttf');
        await yukle('MaterialIcons', '$kok/MaterialIcons-Regular.otf');
      });
      Future<void> cek(String ad) => t.runAsync(() async {
        final o = t.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('kare')),
        );
        final r = await o.toImage(pixelRatio: 2);
        final b = await r.toByteData(format: ui.ImageByteFormat.png);
        File('$dizin/$ad.png').writeAsBytesSync(b!.buffer.asUint8List());
      });
      await kur(t, koyu: true);
      await cek('dikte_kapali');
      await bas(t, 'Mikrofonla yaz');
      await android(t, 'soz', {
        'kesin': 'Fatura listesi açılırken donuyor,',
        'ara': 'önce ona bak',
      });
      for (var i = 0; i < 60; i++) {
        await android(
          t,
          'seviye',
          (i * 37 % 100) / 100 * (i % 17 > 4 ? 1 : .1),
        );
        await t.pump(const Duration(milliseconds: 80));
      }
      await cek('dikte_acik');
      await bitir(t);
    });
  }
}
