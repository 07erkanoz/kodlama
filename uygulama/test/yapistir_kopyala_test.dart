import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/mesaj_kopyala.dart';
import 'package:atolye/arayuz/mesaj_kutusu.dart';
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/pano.dart';
import 'package:atolye/servis/termux.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Masaüstünde yapıştırma (resim, dosya) ve mesaj kopyalama.
void main() {
  late String? panoMetni;
  late List<Map<String, Object?>> panoDosyalari;
  final pencere =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  setUp(() {
    panoMetni = null;
    panoDosyalari = [];
    pencere.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      switch (c.method) {
        case 'Clipboard.setData':
          panoMetni = (c.arguments as Map)['text'] as String?;
        case 'Clipboard.getData':
          return panoMetni == null ? null : {'text': panoMetni};
        case 'Clipboard.hasStrings':
          return {'value': panoMetni != null};
      }
      return null;
    });
    pencere.setMockMethodCallHandler(const MethodChannel('atolye/pano'), (
      c,
    ) async {
      if (c.method == 'icerik') return panoDosyalari;
      return panoDosyalari.firstOrNull;
    });
  });
  tearDown(() {
    pencere.setMockMethodCallHandler(SystemChannels.platform, null);
    pencere.setMockMethodCallHandler(const MethodChannel('atolye/pano'), null);
  });

  Future<(TextEditingController, List<PanoDosyasi>)> kutu(
    WidgetTester t,
  ) async {
    final yazi = TextEditingController();
    final gelen = <PanoDosyasi>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MesajKutusu(
            denetleyici: yazi,
            gonder: () {},
            otomatikOdak: true,
            dosyaYapistir: gelen.addAll,
          ),
        ),
      ),
    );
    await t.pump();
    return (yazi, gelen);
  }

  Future<void> ctrlV(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
  }

  Future<void> sagTik(WidgetTester t, Finder nerede) async {
    await t.tapAt(
      t.getTopLeft(nerede) + const Offset(12, 10),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await t.pumpAndSettle();
  }

  const resim = {'ad': 'pano_1.png', 'yol': '/o/pano_1.png', 'boyut': 7};

  testWidgets(
    'Ctrl+V panodaki resmi ekler, resim yoksa metni yapıştırır',
    (t) async {
      final (yazi, gelen) = await kutu(t);
      panoDosyalari = [resim];
      await ctrlV(t);
      expect(gelen.single.yol, '/o/pano_1.png');
      expect(yazi.text, '');

      panoDosyalari = [];
      panoMetni = 'merhaba';
      await ctrlV(t);
      expect(gelen.length, 1);
      expect(yazi.text, 'merhaba');
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'sağ tıktaki Yapıştır panoda yalnız resim varken de çıkar',
    (t) async {
      final (yazi, gelen) = await kutu(t);
      panoDosyalari = [resim];
      await sagTik(t, find.byType(EditableText));
      await t.tap(find.text('Paste'));
      await t.pumpAndSettle();
      expect(gelen.single.ad, 'pano_1.png');
      expect(yazi.text, '');
      expect(find.text('Paste'), findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'yapıştırıp hemen Enter: mesaj resmi bekler, büyük dosya geri çevrilir',
    (t) async {
      final olay = <String>[];
      final pano = Completer<List<Map<String, Object?>>>();
      pencere.setMockMethodCallHandler(
        const MethodChannel('atolye/pano'),
        (c) => pano.future,
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MesajKutusu(
              denetleyici: TextEditingController(text: 'bak'),
              gonder: () => olay.add('gonder'),
              otomatikOdak: true,
              dosyaYapistir: (l) => olay.addAll([for (final d in l) d.ad]),
            ),
          ),
        ),
      );
      await t.pump();
      await ctrlV(t);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(olay, isEmpty);
      pano.complete([
        {'ad': 'dev.iso', 'yol': '/o/dev.iso', 'boyut': Pano.enBuyuk + 1},
        resim,
      ]);
      await t.pumpAndSettle();
      expect(olay, ['pano_1.png', 'gonder']);
      expect(find.textContaining('dev.iso'), findsOneWidget);
      await t.pump(const Duration(seconds: 11));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
  );

  Future<Sohbet> sohbet(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/tmp',
    });
    s.isle({'ev': 'kullanici', 'metin': 'Şu hatayı düzelt'});
    s.isle({'ev': 'parca', 'anahtar': 'a', 'metin': 'Önce **bakıyorum**.'});
    s.isle({'ev': 'arac', 'aid': 'k', 'ad': 'Bash', 'ozet': 'ls', 'girdi': ''});
    s.isle({'ev': 'arac_sonuc', 'aid': 'k', 'cikti': 'tamam'});
    s.isle({'ev': 'parca', 'anahtar': 'b', 'metin': 'Düzelttim.'});
    s.isle({'ev': 'bitti'});
    t.view.physicalSize = const Size(900, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: Scaffold(
          body: RepaintBoundary(
            key: const ValueKey('kare'),
            child: SohbetGorunumu(calisma: c, sohbet: s),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return s;
  }

  testWidgets(
    'masaüstünde her mesaj kopyalanabilir',
    (t) async {
      final s = await sohbet(t);
      // Kendi mesajı: yanındaki düğme.
      await t.tap(find.byTooltip('Mesajı kopyala'));
      await t.pump();
      expect(panoMetni, 'Şu hatayı düzelt');
      await t.pump(const Duration(seconds: 3));

      // Sağ tık menüsü: kendi mesajında kopyalama ve yeniden gönderme işleri.
      panoMetni = null;
      await sagTik(t, find.text('Şu hatayı düzelt'));
      expect(find.text('Düzenleyip gönder'), findsOneWidget);
      expect(find.text('Yeniden gönder'), findsOneWidget);
      await t.tap(find.text('Mesajı kopyala'));
      await t.pumpAndSettle();
      expect(panoMetni, 'Şu hatayı düzelt');

      // Ajanın ara mesajı, yazıldığı biçimiyle.
      await sagTik(t, find.textContaining('bakıyorum', findRichText: true));
      await t.tap(find.text('Mesajı kopyala'));
      await t.pumpAndSettle();
      expect(panoMetni, 'Önce **bakıyorum**.');

      // Yazı fareyle seçilip kopyalanır.
      final yer = t.getRect(find.text('Şu hatayı düzelt'));
      final fare = await t.startGesture(
        yer.centerLeft + const Offset(1, 0),
        kind: PointerDeviceKind.mouse,
      );
      await t.pump(const Duration(milliseconds: 700));
      await fare.moveTo(yer.center);
      await t.pump();
      await fare.moveTo(yer.centerRight + const Offset(4, 0));
      await t.pump();
      await fare.up();
      await t.pumpAndSettle();
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyC);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(panoMetni, 'Şu hatayı düzelt');
      if (Platform.environment['KARE'] case final yol?) {
        await sagTik(t, find.text('Şu hatayı düzelt'));
        await t.runAsync(() async {
          final r = t.renderObject<RenderRepaintBoundary>(
            find.byType(RepaintBoundary).first,
          );
          final b = await (await r.toImage()).toByteData(
            format: ui.ImageByteFormat.png,
          );
          File(yol).writeAsBytesSync(b!.buffer.asUint8List());
        });
      }
      s.dispose();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
  );

  testWidgets('telefonda balon değişmez: uzun basınca menü', (t) async {
    final s = await sohbet(t);
    expect(find.byTooltip('Mesajı kopyala'), findsNothing);
    await t.longPress(find.text('Şu hatayı düzelt'));
    await t.pumpAndSettle();
    await t.tap(find.text('Kopyala'));
    await t.pumpAndSettle();
    expect(panoMetni, 'Şu hatayı düzelt');
    s.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('telefonda dosya Atölye\'nin kendi kanalıyla açılır', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    MethodCall? gelen;
    const kanal = MethodChannel('atolye/termux');
    pencere.setMockMethodCallHandler(kanal, (c) async {
      gelen = c;
      return true;
    });
    addTearDown(() => pencere.setMockMethodCallHandler(kanal, null));
    expect(await Termux.dosyaAc('/o/a.jpg'), isTrue);
    expect(gelen?.method, 'dosyaAc');
    expect(gelen?.arguments, {'yol': '/o/a.jpg'});
    expect(masaustuUygulamasi, isFalse);
  });
}
