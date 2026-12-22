import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/ekran/canli_masaustu.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:atolye/servis/paylasim.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Uzak masaüstü: telefondaki dokunuşun bilgisayara doğru girdiyle gitmesi.
void main() {
  final girdiler = <List<dynamic>>[];
  late String kare;

  Future<Map<String, dynamic>> kopru(String op, Map<String, dynamic> a) async {
    if (op == 'canli_masaustu_girdi') {
      girdiler.addAll((a['olaylar'] as List).cast<List<dynamic>>());
      return {};
    }
    // Ekran duruyor: ilk kareden sonra değişmez
    if (a['son'] != null) {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      return {'im': a['son'], 'ayni': true};
    }
    return {'im': 'a-1-1', 'veri': kare, 'genislik': 160, 'yukseklik': 90};
  }

  Future<Rect> ac(WidgetTester t) async {
    girdiler.clear();
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      final r = ui.PictureRecorder();
      Canvas(r).drawColor(Colors.teal, BlendMode.src);
      final g = await r.endRecording().toImage(160, 90);
      final b = await g.toByteData(format: ui.ImageByteFormat.png);
      kare = base64Encode(b!.buffer.asUint8List());
    });
    await t.pumpWidget(
      MaterialApp(
        home: CanliMasaustu(baslik: 'ofis', iste: kopru),
      ),
    );
    await t.pump(const Duration(milliseconds: 1));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await t.pump();
    expect(find.byType(RawImage), findsOneWidget);
    return t.getRect(find.byType(RawImage));
  }

  Future<void> kapat(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  List<Object?> turler() => [for (final g in girdiler) g.first];

  testWidgets('dokunma kipi: tıklama, çift tıklama, sağ tık', (t) async {
    final r = await ac(t);
    expect(r.width / r.height, closeTo(16 / 9, .01));
    final p = r.topLeft + Offset(r.width * .25, r.height * .75);
    await t.tapAt(p);
    await t.pump();
    expect(girdiler[0][1], closeTo(.25, .001));
    expect(girdiler[0][2], closeTo(.75, .001));
    expect(girdiler.sublist(1), [
      ['bas', 'sol'],
      ['birak', 'sol'],
    ]);
    // İkinci dokunuş biraz kaysa da aynı noktaya gider (çift tıklama)
    await t.tapAt(p + const Offset(9, 6));
    await t.pump();
    expect(girdiler[3], girdiler[0]);

    girdiler.clear();
    final g = await t.startGesture(p);
    await t.pump(const Duration(milliseconds: 600));
    await g.up();
    await t.pump();
    expect(girdiler.sublist(1), [
      ['bas', 'sag'],
      ['birak', 'sag'],
    ]);
    await kapat(t);
  });

  testWidgets('dokunma kipi: kaydırma tekerdir, basılı tutup çekme sürükler', (
    t,
  ) async {
    final r = await ac(t);
    await t.dragFrom(r.center, const Offset(0, -120));
    await t.pump();
    expect(turler().toSet(), {'tasi', 'teker'}, reason: 'yanlışlıkla tıklamaz');
    final adim = girdiler
        .where((g) => g.first == 'teker')
        .fold<int>(0, (a, g) => a + (g[1] as int));
    expect(adim, greaterThan(2), reason: 'parmak yukarı: içerik aşağı');

    girdiler.clear();
    final g = await t.startGesture(r.center);
    await t.pump(const Duration(milliseconds: 600));
    await g.moveBy(const Offset(60, 0));
    await g.moveBy(const Offset(60, 0));
    await t.pump();
    await g.up();
    await t.pump();
    expect(girdiler.first.first, 'tasi');
    expect(girdiler[1], ['bas', 'sol']);
    expect(girdiler.last, ['birak', 'sol']);
    final sonTasi = girdiler.lastWhere((g) => g.first == 'tasi');
    expect(sonTasi[1], closeTo(.5 + 120 / r.width, .002));
    await kapat(t);
  });

  testWidgets('sürüklerken sayfa kapanırsa düğme basılı kalmaz', (t) async {
    final r = await ac(t);
    final g = await t.startGesture(r.center);
    await t.pump(const Duration(milliseconds: 600));
    await g.moveBy(const Offset(60, 0));
    await t.pump();
    await kapat(t);
    expect(girdiler.last, ['birak', 'sol']);
    await g.cancel();
  });

  testWidgets('iki parmak yakınlaştırır, tıklamaz; nokta yine doğru', (
    t,
  ) async {
    final r = await ac(t);
    final a = await t.startGesture(r.center - const Offset(30, 0), pointer: 1);
    final b = await t.startGesture(r.center + const Offset(30, 0), pointer: 2);
    await a.moveBy(const Offset(-40, 0));
    await b.moveBy(const Offset(40, 0));
    await t.pump();
    await a.up();
    await b.up();
    await t.pump();
    expect(girdiler, isEmpty);
    final y = t.getRect(find.byType(RawImage));
    expect(y.width, greaterThan(r.width * 1.5));
    final p = r.center + const Offset(40, 20);
    await t.tapAt(p);
    await t.pump();
    expect(girdiler[0][1], closeTo((p.dx - y.left) / y.width, .001));
    await kapat(t);
  });

  testWidgets('fare kipi: parmak imleci götürür, dokunma imleçte tıklar', (
    t,
  ) async {
    final r = await ac(t);
    await t.tap(find.byIcon(Icons.touch_app_outlined));
    await t.pump();
    await t.dragFrom(r.topLeft + const Offset(40, 40), const Offset(80, 0));
    await t.pump();
    expect(turler().toSet(), {'tasi'});
    final x = girdiler.last[1] as double;
    expect(x, greaterThan(.5));
    girdiler.clear();
    await t.tapAt(r.topLeft + const Offset(30, 30));
    await t.pump();
    expect(girdiler.first[1], closeTo(x, .0001), reason: 'parmağın yeri değil');
    expect(turler(), ['tasi', 'bas', 'birak']);
    await t.tap(find.byIcon(Icons.mouse));
    await kapat(t);
  });

  testWidgets('klavye: harf harf, geri silme, Ctrl+C', (t) async {
    await ac(t);
    await t.tap(find.byIcon(Icons.keyboard_outlined));
    await t.pump();
    final alan = find.byType(TextField);
    await t.enterText(alan, '​ş');
    await t.enterText(alan, '​şu');
    await t.enterText(alan, '​ş');
    await t.enterText(alan, '');
    await t.pump();
    expect(girdiler, [
      ['yaz', 'ş'],
      ['yaz', 'u'],
      ['tus', 'backspace'],
      ['tus', 'backspace'],
      ['tus', 'backspace'],
    ]);
    girdiler.clear();
    await t.tap(find.text('Ctrl'));
    await t.pump();
    await t.enterText(alan, '​c');
    await t.enterText(alan, '​cd');
    await t.pump();
    expect(girdiler, [
      ['tus', 'ctrl+c'],
      ['yaz', 'd'],
    ]);
    await kapat(t);
  });

  test('yazı farkı: ortadaki düzeltme de gider', () {
    expect(yaziFarki('abc', 'abcd'), (0, 'd'));
    expect(yaziFarki('evt', 'evet '), (1, 'et '));
    expect(yaziFarki('a👍', 'a'), (1, ''));
  });

  // --- yeni motor: parçalar, pano, monitör, düzgün toparlanma

  Future<String> resim(WidgetTester t, Color renk, int w, int h) async {
    late String veri;
    await t.runAsync(() async {
      final r = ui.PictureRecorder();
      Canvas(r).drawColor(renk, BlendMode.src);
      final g = await r.endRecording().toImage(w, h);
      final b = await g.toByteData(format: ui.ImageByteFormat.png);
      veri = base64Encode(b!.buffer.asUint8List());
    });
    return veri;
  }

  Future<void> bekle(WidgetTester t, [int ms = 150]) async {
    await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    await t.pump();
  }

  testWidgets('değişen parça eski görüntünün üstüne konur', (t) async {
    final gri = await resim(t, const Color(0xFF808080), 160, 96);
    final kirmizi = await resim(t, const Color(0xFFFF0000), 32, 16);
    final istenen = <Map<String, dynamic>>[];
    await t.pumpWidget(
      MaterialApp(
        home: CanliMasaustu(
          baslik: 'ofis',
          iste: (op, a) async {
            if (op != 'canli_masaustu_kare') return {};
            istenen.add(a);
            if (istenen.length == 1) {
              return {
                'im': 'p1',
                'genislik': 160,
                'yukseklik': 96,
                'tam': true,
                'parcalar': [
                  [0, 0, gri],
                ],
              };
            }
            if (istenen.length == 2) {
              return {
                'im': 'p2',
                'genislik': 160,
                'yukseklik': 96,
                'tam': false,
                'parcalar': [
                  [64, 32, kirmizi],
                ],
              };
            }
            await Future<void>.delayed(const Duration(seconds: 1));
            return {'im': a['son'], 'ayni': true};
          },
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 1));
    await bekle(t, 300);
    await bekle(t, 300);
    expect(istenen[0]['parca'], isTrue);
    expect([for (final i in istenen.take(3)) i['son']], [null, 'p1', 'p2']);
    final g = t.widget<RawImage>(find.byType(RawImage)).image!;
    late ByteData d;
    await t.runAsync(() async => d = (await g.toByteData())!);
    int renk(int x, int y) => d.getUint32((y * 160 + x) * 4);
    expect(renk(10, 10), 0x808080FF);
    expect(renk(70, 40), 0xFF0000FF);
    expect(renk(100, 40), 0x808080FF);
    await kapat(t);
  });

  testWidgets(
    'kopyala telefona getirir, yapıştır bilgisayara koyar; tek monitör',
    (t) async {
      String? telefon = 'telefondaki';
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (c) async {
          if (c.method == 'Clipboard.getData') return {'text': telefon};
          if (c.method == 'Clipboard.setData')
            telefon = (c.arguments as Map)['text'] as String?;
          return null;
        },
      );
      final istekler = <(String, Map<String, dynamic>)>[];
      final gri = await resim(t, const Color(0xFF808080), 160, 90);
      t.view.physicalSize = const Size(400, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          home: CanliMasaustu(
            baslik: 'ofis',
            iste: (op, a) async {
              istekler.add((op, a));
              return switch (op) {
                'canli_masaustu_durum' => {
                  'kilitli': true,
                  'ekranlar': [
                    {'ad': 'DP-1', 'x': 0, 'y': 0, 'g': .5, 'y2': 1},
                    {'ad': 'HDMI-1', 'x': .5, 'y': 0, 'g': .5, 'y2': 1},
                  ],
                },
                'canli_masaustu_pano_al' => {'metin': 'bilgisayardaki'},
                'canli_masaustu_kare' when a['son'] == null => {
                  'im': 'p1',
                  'genislik': 160,
                  'yukseklik': 90,
                  'tam': true,
                  'parcalar': [
                    [0, 0, gri],
                  ],
                },
                'canli_masaustu_kare' => await Future.delayed(
                  const Duration(seconds: 1),
                  () => {'im': 'p1', 'ayni': true},
                ),
                _ => <String, dynamic>{},
              };
            },
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 1));
      await bekle(t, 300);
      expect(find.textContaining('Bilgisayar kilitli'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('Yapıştır'));
      await t.pump();
      final y = istekler.lastWhere((i) => i.$1 == 'canli_masaustu_pano_yaz').$2;
      expect((y['metin'], y['yapistir']), ('telefondaki', true));
      await t.tap(find.text('Kopyala'));
      await t.pump(const Duration(milliseconds: 400));
      expect(telefon, 'bilgisayardaki');
      // İkinci monitörün ortası bütün masaüstünde dörtte üçtür.
      await t.tap(find.byIcon(Icons.monitor));
      await t
          .pumpAndSettle(
            const Duration(milliseconds: 100),
            EnginePhase.sendSemanticsUpdate,
            const Duration(seconds: 2),
          )
          .catchError((_) => 0);
      await t.tap(find.textContaining('HDMI-1'));
      await t.pump(const Duration(milliseconds: 400));
      await bekle(t, 200);
      istekler.clear();
      await t.tapAt(t.getCenter(find.byType(RawImage)));
      await t.pump();
      final o =
          istekler
                  .firstWhere((i) => i.$1 == 'canli_masaustu_girdi')
                  .$2['olaylar']
              as List;
      expect((o[0] as List).sublist(1), [closeTo(.75, .01), closeTo(.5, .01)]);
      // Klavye açılınca dokunulan yere yaklaşır.
      final once = t.getSize(find.byType(RawImage)).width;
      await t.tap(find.text('Klavye').last);
      await t.pump();
      expect(t.getSize(find.byType(RawImage)).width, greaterThan(once * 1.5));
      await kapat(t);
    },
  );

  testWidgets('gerçek klavye: kısayol, özel tuş, harf, artı', (t) async {
    await ac(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyEvent(
      LogicalKeyboardKey.add,
      physicalKey: PhysicalKeyboardKey.numpadAdd,
    );
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.pump();
    expect(girdiler, [
      ['tus', 'ctrl+c'],
      ['tus', 'ctrl+plus'],
      ['tus', 'f5'],
      ['tus', 'up'],
      ['yaz', 'a'],
    ]);
    await kapat(t);
  });

  testWidgets('kopan bağlantıda bırakma yeniden gider; durdurulunca sorulur', (
    t,
  ) async {
    final gelen = <List<dynamic>>[];
    var kir = false, durdu = false;
    final gri = await resim(t, const Color(0xFF808080), 160, 90);
    await t.pumpWidget(
      MaterialApp(
        home: CanliMasaustu(
          baslik: 'ofis',
          iste: (op, a) async {
            if (op == 'canli_masaustu_durum' && a['yeniden'] == true)
              durdu = false;
            if (durdu)
              throw KopruHatasi('durdurdu', ayrinti: {'durduruldu': true});
            if (op == 'canli_masaustu_girdi') {
              if (kir) {
                kir = false;
                throw KopruHatasi('bağlantı koptu');
              }
              gelen.addAll((a['olaylar'] as List).cast());
              return {};
            }
            if (op != 'canli_masaustu_kare') return {};
            if (a['son'] == null) {
              return {
                'im': 'p1',
                'genislik': 160,
                'yukseklik': 90,
                'tam': true,
                'parcalar': [
                  [0, 0, gri],
                ],
              };
            }
            await Future<void>.delayed(const Duration(milliseconds: 100));
            return {'im': 'p1', 'ayni': true};
          },
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 1));
    await bekle(t, 300);
    kir = true;
    await t.tapAt(t.getCenter(find.byType(RawImage)));
    await t.pump(const Duration(seconds: 1));
    expect(gelen, [
      ['birak', 'sol'],
    ]);
    durdu = true;
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Yeniden bağlan'), findsOneWidget);
    await t.tap(find.text('Yeniden bağlan'));
    await t.pump(const Duration(seconds: 3));
    expect(find.text('Yeniden bağlan'), findsNothing);
    await kapat(t);
  });

  test(
    'dosya parçaları: sınırda, küçük ve boş dosyada son parça işaretli',
    () async {
      Future<List<(int, bool)>> bol(List<int> boylar) async => [
        await for (final (v, son) in dosyaParcalari(
          Stream.fromIterable([for (final b in boylar) List.filled(b, 7)]),
          boy: 10,
        ))
          (v.length, son),
      ];
      expect(await bol([]), [(0, true)]);
      expect(await bol([4]), [(4, true)]);
      expect(await bol([10]), [(10, true)]);
      expect(await bol([7, 16]), [(10, false), (10, false), (3, true)]);
      expect(await bol([20]), [(10, false), (10, true)]);
    },
  );

  testWidgets('hareket sürünce videoya geçer, durulunca net görüntüye döner', (
    t,
  ) async {
    final cagrilar = <String>[], medya = <MethodCall>[];
    const kanal = MethodChannel('atolye/uzakmedya');
    final haberci =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    haberci.setMockMethodCallHandler(kanal, (c) async {
      medya.add(c);
      return c.method == 'videoAc' ? 5 : null;
    });
    addTearDown(() => haberci.setMockMethodCallHandler(kanal, null));
    late String png;
    await t.runAsync(() async {
      final r = ui.PictureRecorder();
      Canvas(r).drawColor(Colors.teal, BlendMode.src);
      final g = await r.endRecording().toImage(160, 90);
      final b = await g.toByteData(format: ui.ImageByteFormat.png);
      // PNG'nin sonuna eklenen baytlar okunmaz: büyük bir parça gibi görünsün
      png = base64Encode([
        ...b!.buffer.asUint8List(),
        ...List.filled(90000, 1),
      ]);
    });
    var n = 0, alinan = 0;
    var duruldu = false;
    Future<Map<String, dynamic>> bilgisayar(
      String op,
      Map<String, dynamic> a,
    ) async {
      cagrilar.add(op);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      switch (op) {
        case 'canli_masaustu_durum':
          return {
            'video': true,
            'ses': true,
            'ekranlar': <dynamic>[],
            'kilitli': false,
          };
        case 'canli_masaustu_kare':
          if (duruldu && a['son'] != null) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
            return {'im': a['son'], 'ayni': true};
          }
          return {
            'im': 'y${n++}-960',
            'genislik': 160,
            'yukseklik': 90,
            'tam': true,
            'parcalar': [
              [0, 0, png],
            ],
          };
        case 'canli_masaustu_video_baslat':
          return {'id': 'v1', 'genislik': 960, 'yukseklik': 540};
        case 'canli_masaustu_ses_baslat':
          return {'id': 's1'};
        case 'canli_masaustu_ses_al':
          return {
            'paketler': [
              base64Encode([1, 2, 3]),
            ],
          };
        case 'canli_masaustu_video_al':
          alinan++;
          duruldu = alinan > 3;
          return {
            'kareler': [
              [
                alinan == 1,
                base64Encode([0, 0, 0, 1, 0x65]),
              ],
            ],
            'sakin': duruldu ? 2.0 : 0.0,
          };
      }
      return {};
    }

    await t.pumpWidget(
      MaterialApp(
        home: CanliMasaustu(baslik: 'ofis', iste: bilgisayar),
      ),
    );
    Future<void> bekle(bool Function() oldu) async {
      for (var i = 0; i < 120 && !oldu(); i++) {
        await t.pump(const Duration(milliseconds: 40));
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      expect(oldu(), isTrue, reason: '$cagrilar');
    }

    await bekle(() => find.byType(Texture).evaluate().isNotEmpty);
    await bekle(() => cagrilar.contains('canli_masaustu_video_dur'));
    await bekle(() => find.byType(Texture).evaluate().isEmpty);
    expect(
      medya.map((c) => c.method),
      containsAllInOrder(['videoAc', 'videoKare', 'videoKapat']),
    );
    expect(
      (medya.firstWhere((c) => c.method == 'videoKare').arguments
          as Map)['anahtar'],
      true,
    );
    // Ses kapalı başlar; tek dokunuşla açılır
    expect(cagrilar, isNot(contains('canli_masaustu_ses_baslat')));
    await t.tap(find.byTooltip('Bilgisayarın sesini duy'));
    await bekle(() => medya.any((c) => c.method == 'sesPaketleri'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('üstüne bırakılan dosya bilgisayara parça parça gider', (
    t,
  ) async {
    final parcalar = <Map<String, dynamic>>[];
    await t.runAsync(() async {
      final d = await Directory.systemTemp.createTemp('atolye-birak');
      final f = File('${d.path}/rapor.pdf');
      await f.writeAsBytes(List.generate((1 << 20) + 5, (i) => i % 251));
      await t.pumpWidget(
        MaterialApp(
          home: CanliMasaustu(
            baslik: 'ofis',
            iste: (op, a) async {
              if (op == 'dosya_parcasi') {
                parcalar.add(a);
                return a['son'] == true
                    ? {
                        'yol': '/x/rapor.pdf',
                        'klasor': 'İndirilenler',
                        'panoda': true,
                      }
                    : {};
              }
              if (op == 'canli_masaustu_kare') {
                await Future<void>.delayed(const Duration(milliseconds: 200));
                throw KopruHatasi('yok');
              }
              return {};
            },
          ),
        ),
      );
      Paylasim.birakilanlar!(
        Paylasim('', [
          (
            ad: 'rapor.pdf',
            asilAd: 'Rapor ğ.pdf',
            yol: f.path,
            boyut: (1 << 20) + 5,
          ),
        ]),
      );
      for (var i = 0; i < 100 && parcalar.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await d.delete(recursive: true);
    });
    expect(parcalar.length, 2);
    expect(parcalar[0]['sira'], 0);
    expect(parcalar[0].containsKey('son'), isFalse);
    expect(parcalar[1]['son'], true);
    expect(parcalar[1]['ad'], 'Rapor ğ.pdf');
    expect(base64Decode(parcalar[1]['veri'] as String).length, 5);
    await t.pump();
    expect(find.textContaining('İndirilenler klasörüne kondu'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
    expect(Paylasim.birakilanlar, isNull);
  });

  testWidgets('en dar telefonda da bütün düğmeler sığar', (t) async {
    t.view.physicalSize = const Size(720, 1600);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: CanliMasaustu(
          baslik: 'erkan-ofis',
          iste: (op, a) async {
            if (op == 'canli_masaustu_durum') {
              return {
                'ses': true,
                'video': true,
                'kilitli': false,
                'ekranlar': [
                  {'ad': 'A', 'x': 0, 'y': 0, 'g': .5, 'y2': 1},
                  {'ad': 'B', 'x': .5, 'y': 0, 'g': .5, 'y2': 1},
                ],
              };
            }
            if (op == 'canli_masaustu_kare') {
              await Future<void>.delayed(const Duration(milliseconds: 900));
              return {'im': 'a', 'ayni': true};
            }
            return {};
          },
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Dosya'), findsOneWidget);
    if (Platform.environment['KARE'] case final yol?) {
      await expectLater(find.byType(CanliMasaustu), matchesGoldenFile(yol));
    }
    // Klavye açılınca hem yakınlaşır (sığdır düğmesi) hem düğmeler üste çıkar
    await t.tap(find.text('Klavye'));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byTooltip('Ekrana sığdır'), findsOneWidget);
    expect(find.byTooltip('Bilgisayarın sesini duy'), findsOneWidget);
    expect(find.byTooltip('Ekran seç'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
