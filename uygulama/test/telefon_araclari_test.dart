// Ayarlar › Telefon araçları: izin durumları, izin isteme, dar ve geniş ekranda
// taşmama; iki dil. KARE_DIZIN ve IKON verilirse görüntüler de yazılır.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/telefon_araclari_ekrani.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _font(String aile, String yol) async {
  final f = File(yol);
  if (!f.existsSync()) return;
  await (FontLoader(
    aile,
  )..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
}

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];
  const kanal = MethodChannel('atolye/araclar');
  final sorulan = <String>[];
  var red = false;
  late Map<String, bool> izinler;

  setUp(() {
    sorulan.clear();
    red = false;
    izinler = {
      for (final g in [
        'dosyalar', 'kamera', 'mikrofon', 'konum', 'sms', 'arama', //
        'rehber', 'takvim', 'ekran_ayari', 'hareket',
      ])
        g: g == 'dosyalar' || g == 'mikrofon',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(kanal, (c) async {
          if (c.method == 'izinIste') {
            final g = (c.arguments as Map)['grup'] as String;
            sorulan.add(g);
            if (red) throw PlatformException(code: 'arac', message: 'vermedi');
            izinler[g] = true;
          }
          return izinler;
        });
  });
  tearDown(() => Dil.ayarla('tr'));

  for (final (ad, boy, dil) in [
    ('telefon', const Size(360, 780), 'tr'),
    ('telefon_en', const Size(360, 780), 'en'),
    ('fold', const Size(840, 900), 'tr'),
  ]) {
    testWidgets('sayfa: $ad', (t) async {
      if (dizin != null) {
        await t.runAsync(() async {
          await _font('Roboto', '/usr/share/fonts/TTF/Roboto-Regular.ttf');
          await _font('Roboto', '/usr/share/fonts/TTF/Roboto-Medium.ttf');
          await _font('MaterialIcons', Platform.environment['IKON']!);
        });
      }
      Dil.ayarla(dil);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = boy;
      addTearDown(t.view.reset);
      final anahtar = GlobalKey();
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Roboto'),
          home: RepaintBoundary(
            key: anahtar,
            child: const TelefonAraclariSayfasi(bilgisayar: 'ofis'),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      if (dizin == null) return;
      await t.runAsync(() async {
        final r =
            anahtar.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final png = await (await r.toImage(pixelRatio: 2))
            .toByteData(format: ui.ImageByteFormat.png);
        File('$dizin/araclar_$ad.png')
            .writeAsBytesSync(png!.buffer.asUint8List());
      });
    });
  }

  testWidgets('izin istenir; verilmezse nedeni yazar', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 1400);
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: TelefonAraclariSayfasi()));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsNWidgets(2));
    await t.tap(find.text('Kamera'));
    await t.pumpAndSettle();
    expect(sorulan, ['kamera']);
    expect(find.byIcon(Icons.check_circle), findsNWidgets(3));
    red = true;
    await t.tap(find.text('Konum'));
    await t.pumpAndSettle();
    expect(find.text('vermedi'), findsOneWidget);
    // Verilmiş izin yeniden sorulmaz.
    await t.tap(find.text('Kamera'));
    await t.pumpAndSettle();
    expect(sorulan, ['kamera', 'konum']);
  });
}
