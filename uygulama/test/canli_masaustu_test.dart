import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:atolye/ekran/canli_masaustu.dart';
import 'package:flutter/material.dart';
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
}
