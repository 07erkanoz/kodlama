// Ayarlar › Hakkında. KARE_DIZIN verilirse görüntüleri de yazar.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/hakkinda.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dizin = Platform.environment['KARE_DIZIN'];
  const kanal = MethodChannel('atolye/termux');
  final haberci =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(rootBundle.clear);
  tearDown(() {
    haberci.setMockMethodCallHandler(kanal, null);
    Dil.ayarla('tr');
  });

  for (final (ad, koyu, boyut, dil, yazi) in [
    ('fold', true, const Size(884, 980), 'tr', 1.0),
    ('tel', false, const Size(400, 940), 'en', 1.0),
    ('dar', true, const Size(340, 640), 'tr', 1.4),
  ]) {
    final roboto = File('/usr/share/fonts/TTF/Roboto-Regular.ttf');
    testWidgets('sürüm, adresler ve lisans ($ad)', (t) async {
      Dil.ayarla(dil);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      haberci.setMockMethodCallHandler(
        kanal,
        (c) async => c.method == 'surum' ? {'kod': 155, 'ad': '1.0.0'} : null,
      );
      await t.runAsync(() async {
        for (final (aile, yol) in [
          for (final k in ['Regular', 'Medium', 'Bold'])
            ('Roboto', '/usr/share/fonts/TTF/Roboto-$k.ttf'),
          ('MaterialIcons', Platform.environment['IKON'] ?? ''),
        ]) {
          final f = File(yol);
          if (!f.existsSync()) continue;
          final b = ByteData.sublistView(f.readAsBytesSync());
          await (FontLoader(aile)..addFont(Future.value(b))).load();
        }
      });
      t.view
        ..physicalSize = boyut
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({});
      final c = Calisma(await Ayarlar.yukle())..kopruSurumu = '0.80.0';
      await t.pumpWidget(
        RepaintBoundary(
          key: const Key('kare'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: koyu ? Tema.koyu() : Tema.acik(),
            builder: (_, w) => MediaQuery.withClampedTextScaling(
              minScaleFactor: yazi,
              maxScaleFactor: yazi,
              child: w!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: HakkindaSayfasi(calisma: c),
              ),
            ),
          ),
        ),
      );
      await t.runAsync(
        () => precacheImage(
          const AssetImage('assets/ikon/ikon.png'),
          t.element(find.byType(HakkindaSayfasi)),
        ),
      );
      await t.pumpAndSettle();
      final tr = dil == 'tr';
      expect(
        find.text(
          tr
              ? 'Sürüm 1.0.0 (155) · köprü 0.80.0'
              : 'Version 1.0.0 (155) · bridge 0.80.0',
        ),
        findsOneWidget,
      );
      expect(find.text('LifeOS Atölye'), findsOneWidget);
      expect(find.text('lifeos.com.tr/atolye'), findsOneWidget);
      if (dizin != null) {
        await t.runAsync(() async {
          final r = t.renderObject(
            find.byKey(const Key('kare')),
          ) as RenderRepaintBoundary;
          final png = await (await r.toImage(pixelRatio: 1.25))
              .toByteData(format: ui.ImageByteFormat.png);
          File('$dizin/hakkinda_$ad.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      final mit = find.text(tr ? 'MIT lisansı' : 'MIT license');
      await t.ensureVisible(mit);
      await t.tap(mit);
      await t.pumpAndSettle();
      expect(find.textContaining('Permission is hereby'), findsOneWidget);
      await t.tap(find.text(tr ? 'Kapat' : 'Close'));
      await t.pumpAndSettle();
      final acik = find.text(
        tr ? 'Açık kaynak lisansları' : 'Open-source licenses',
      );
      await t.ensureVisible(acik);
      await t.tap(acik);
      await t.pumpAndSettle();
      expect(find.byType(LicensePage), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
      debugDefaultTargetPlatformOverride = null;
    }, skip: boyut.width < 360 && !roboto.existsSync());
  }
}
