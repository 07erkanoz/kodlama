import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/yanki/yanki_paneli.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Yankı ayarları seçilen sese uyar: Gemini Live seçiliyken seçenekler
/// Gemini'yi anlatır ve işi de yazıyı da Gemini API'ye vermek tek dokunuştur.
/// KARE_DIZIN verilirse ekranın görüntüsü de yazılır.
void main() {
  final dizin = Platform.environment['KARE_DIZIN'];
  const hepsi = {
    'gemini_ses',
    'isci_acp',
    'isci_gemini',
    'gemini_ajan',
    'asistan',
  };

  Future<Calisma> ac(
    WidgetTester t, {
    Set<String> yetenekler = hepsi,
    double en = 412,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle())
      ..kopruYetenekleri = yetenekler
      ..modeller['codex'] = [
        {'id': 'gpt', 'ad': 'GPT', 'effortlar': <String>[], 'varsayilan': true},
      ]
      ..modeller['gemini'] = [
        {
          'id': 'gemini-flash-latest',
          'ad': 'Gemini Flash (en yeni)',
          'effortlar': <String>[],
          'varsayilan': true,
        },
      ];
    for (final a in ['claude', 'opencode', 'agy']) {
      c.modeller[a] = [
        {'id': 'opus', 'ad': a, 'effortlar': <String>[], 'varsayilan': true},
      ];
    }
    t.view.physicalSize = Size(en, 1500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: dizin == null ? null : ThemeData(fontFamily: 'Roboto'),
        home: Scaffold(
          body: RepaintBoundary(
            key: const ValueKey('kare'),
            child: Material(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: YankiAyarlari(
                  calisma: c,
                  secim: () => YankiSecimi.varsayilan(c.ayarlar),
                  degisti: (y) async => y.kaydet(c.ayarlar),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    return c;
  }

  Future<void> bas(WidgetTester t, String yazi) async {
    await t.ensureVisible(find.text(yazi));
    await t.tap(find.text(yazi));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
  }

  for (final en in [340.0, 900.0]) {
    testWidgets('köprü Gemini ile iş yapamıyorsa nedeni ve düğmesi görünür '
        '(${en.toInt()})', (t) async {
      final c = await ac(t, yetenekler: {'gemini_ses', 'asistan'}, en: en);
      expect(find.text('Köprüyü güncelle'), findsNothing);
      c.ayarlar.sesKaynagi = 'gemini';
      c.kopruSurumu = '0.62.2';
      c.notifyListeners();
      await t.pump();
      expect(find.textContaining('köprü eski (0.62.2)'), findsOneWidget);
      expect(find.text('Köprüyü güncelle'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  for (final en in [340.0, 412.0, 900.0]) {
    testWidgets(
      'Gemini Live seçilince seçenekler Gemini olur (${en.toInt()})',
      (t) async {
        final c = await ac(t, en: en);
        final a = c.ayarlar;
        expect(find.text('Codex konuşur, Claude çalışır'), findsOneWidget);
        expect(find.text('Hepsi Gemini'), findsNothing);
        await bas(t, 'Gemini Live');
        expect(find.textContaining('Codex konuşur'), findsNothing);
        expect(find.text('Hepsi Codex'), findsNothing);
        expect(find.text('Gemini konuşur, Codex çalışır'), findsOneWidget);
        expect(find.text('Gemini konuşur, Claude çalışır'), findsOneWidget);

        await bas(t, 'Hepsi Gemini');
        expect(
          (a.sesKaynagi, a.yankiIsci, a.yankiYazili),
          ('gemini', 'gemini', 'gemini'),
        );
        final y = YankiSecimi.varsayilan(a);
        expect(y.duzen, 'gemini');
        expect(y.ozet(gemini: true), 'Yankı · Hepsi Gemini');
        expect(y.kopruAlanlari()['isci'], 'gemini');
        // Codex işin içinde değil: modeli de sorulmaz.
        expect(find.text('Gemini Flash (en yeni)'), findsOneWidget);
        expect(find.text('GPT'), findsNothing);

        // Ses Codex'e dönünce iş Gemini'de kalır ve öyle görünür.
        await bas(t, 'Codex sesi');
        expect(find.text('Codex konuşur, Gemini çalışır'), findsOneWidget);
        expect(find.text('GPT'), findsOneWidget);
        await bas(t, 'Hepsi Codex');
        expect((a.yankiIsci, a.yankiYazili), ('codex', 'codex'));
      },
    );
  }

  testWidgets('roller ayrı seçilir: işi Gemini, yazıyı Claude', (t) async {
    final c = await ac(t);
    await bas(t, 'Gelişmiş');
    await bas(t, 'Hepsi Codex');
    final gemini = find.widgetWithText(ChoiceChip, 'Gemini');
    expect(gemini, findsNWidgets(2));
    await t.ensureVisible(gemini.first);
    await t.tap(gemini.first);
    await t.pump(const Duration(milliseconds: 300));
    final claude = find.widgetWithText(ChoiceChip, 'Claude').last;
    await t.ensureVisible(claude);
    await t.tap(claude);
    await t.pump(const Duration(milliseconds: 300));
    expect((c.ayarlar.yankiIsci, c.ayarlar.yankiYazili), ('gemini', 'claude'));
    expect(
      find.textContaining('Sesle istenen işi Gemini, yazdıklarını Claude'),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('eski köprüde Gemini işçisi sunulmaz', (t) async {
    final c = await ac(t, yetenekler: {'gemini_ses', 'isci_acp', 'asistan'});
    await bas(t, 'Gemini Live');
    expect(find.text('Hepsi Gemini'), findsNothing);
    await bas(t, 'Gemini konuşur, OpenCode çalışır');
    expect((c.ayarlar.yankiIsci, c.ayarlar.yankiYazili), ('opencode', 'codex'));
  });

  testWidgets('görüntü', (t) async {
    if (dizin == null) return;
    await t.runAsync(() async {
      for (final (aile, yol) in [
        ('Roboto', '/usr/share/fonts/TTF/Roboto-Regular.ttf'),
        ('MaterialIcons', Platform.environment['IKON']!),
      ]) {
        final f = File(yol);
        if (!f.existsSync()) continue;
        await (FontLoader(
              aile,
            )..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync()))))
            .load();
      }
    });
    await ac(t, en: 700);
    await bas(t, 'Gemini Live');
    await bas(t, 'Hepsi Gemini');
    final k = t.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('kare')),
    );
    await t.runAsync(() async {
      final g = await k.toImage();
      final b = await g.toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/yanki.png').writeAsBytesSync(b!.buffer.asUint8List());
    });
  });
}
