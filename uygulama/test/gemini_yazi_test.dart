import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/ajan_ayarlari.dart';
import 'package:atolye/arayuz/markdown.dart';
import 'package:atolye/arayuz/ortak.dart';
import 'package:atolye/arayuz/yazi_boyutu.dart';
import 'package:atolye/ekran/ayarlar_ekrani.dart';
import 'package:atolye/ekran/baslangic_ekrani.dart';
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Gemini başlangıçta seçilen bir ajandır (anahtarı yoksa sorulur) ve sohbet
/// yazısı ayarlanabilir. KARE_DIZIN verilirse görüntüler de yazılır.
void main() {
  final dizin = Platform.environment['KARE_DIZIN'];

  Future<Calisma> hazirla(WidgetTester t, Size boyut) async {
    SharedPreferences.setMockInitialValues({});
    if (dizin != null) {
      for (final (aile, yol) in [
        ('Roboto', '/usr/share/fonts/noto/NotoSans-Regular.ttf'),
        ('monospace', '/usr/share/fonts/TTF/DejaVuSansMono.ttf'),
      ]) {
        if (File(yol).existsSync()) {
          await t.runAsync(() async {
            final b = File(yol).readAsBytesSync();
            await (FontLoader(
              aile,
            )..addFont(Future.value(ByteData.sublistView(b)))).load();
          });
        }
      }
    }
    t.view.physicalSize = boyut;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = Calisma(await Ayarlar.yukle())
      ..kopruYetenekleri = {'gemini_ajan', 'isci_gemini', 'gemini_ses', 'ses'}
      ..modeller['claude'] = [
        {
          'id': 'opus',
          'ad': 'Opus',
          'effortlar': <String>[],
          'varsayilan': true,
        },
      ]
      ..modeller['gemini'] = [
        {
          'id': 'gemini-flash-latest',
          'ad': 'Gemini Flash (en yeni)',
          'effortlar': ['low', 'medium', 'high'],
          'varsayilan': true,
        },
        {
          'id': 'gemini-4-neon',
          'ad': 'Gemini 4 Neon',
          'effortlar': ['low', 'medium', 'high', 'xhigh'],
        },
      ]
      ..projeler = [
        {'ad': 'deneme', 'yol': '/tmp/deneme'},
      ]
      ..ajanlar = [
        for (final a in ['claude', 'codex', 'agy', 'opencode'])
          {'ad': a, 'kurulu': true, 'giris': true},
        {'ad': 'gemini', 'kurulu': true, 'giris': true, 'api': true},
      ];
    return c;
  }

  Future<void> kur(WidgetTester t, Widget w) async {
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: dizin == null ? null : 'Roboto'),
        home: RepaintBoundary(
          key: const ValueKey('kare'),
          child: Scaffold(body: w),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> kare(WidgetTester t, String ad) async {
    if (dizin == null) return;
    final b = t.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('kare')),
    );
    await t.runAsync(() async {
      final g = await b.toImage();
      final v = await g.toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(v!.buffer.asUint8List());
    });
  }

  for (final en in [360.0, 900.0]) {
    testWidgets(
      'Gemini başlangıçta seçilir, modelleri listelenir (${en.toInt()})',
      (t) async {
        final c = await hazirla(t, Size(en, 1000));
        await kur(t, BaslangicEkrani(calisma: c));
        await t.tap(find.text('Gemini'));
        await t.pump(const Duration(milliseconds: 300));
        expect(find.text('Gemini Flash (en yeni)'), findsOneWidget);
        await kare(t, 'baslangic-${en.toInt()}');
        await t.tap(find.text('Gemini Flash (en yeni)'));
        await t.pumpAndSettle();
        expect(find.text('Gemini 4 Neon'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('anahtar yokken Gemini seçilince anahtar sorulur', (t) async {
    final c = await hazirla(t, const Size(412, 900));
    c.ajanlar = [
      {'ad': 'claude', 'kurulu': true, 'giris': true},
      {'ad': 'gemini', 'kurulu': true, 'giris': false, 'api': true},
    ];
    await kur(t, BaslangicEkrani(calisma: c));
    await t.tap(find.text('Gemini'));
    await t.pumpAndSettle();
    expect(find.text('Gemini API anahtarı'), findsOneWidget);
    await t.tap(find.text('Vazgeç'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Opus'), findsOneWidget, reason: 'Claude seçili kalır');
    expect(ajanHazir(c.ajanlar.last), isFalse);
  });

  testWidgets('0.63.0 biçimindeki model adı listede bulunur', (t) async {
    final c = await hazirla(t, const Size(412, 900));
    await kur(
      t,
      modelCipi(
        calisma: c,
        ajan: 'gemini',
        model: 'google/gemini-4-neon',
        effort: null,
        sec: (_, _) {},
      ),
    );
    expect(find.text('Gemini 4 Neon'), findsOneWidget);
  });

  for (final kategori in ['ajanlar', 'gorunum']) {
    testWidgets('ayarlar: $kategori', (t) async {
      final c = await hazirla(t, const Size(360, 1000));
      c.ajanlar.last['giris'] = false;
      await kur(t, AyarlarEkrani(calisma: c, kategori: kategori));
      await t.pump(const Duration(seconds: 1));
      if (kategori == 'ajanlar') {
        expect(find.text('Anahtar gir'), findsOneWidget);
      } else {
        expect(find.byType(YaziBoyutuAyari), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await kare(t, 'ayarlar-$kategori');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    });
  }

  testWidgets('yazı boyutu ayarı kaydedilir ve sınırda durur', (t) async {
    final c = await hazirla(t, const Size(360, 700));
    await kur(
      t,
      Padding(
        padding: const EdgeInsets.all(16),
        child: YaziBoyutuAyari(calisma: c),
      ),
    );
    double ornek() =>
        t.getSize(find.text('Sohbette yazılar bu boyutta görünür.')).height;
    final once = ornek();
    for (var i = 0; i < 15; i++) {
      await t.tap(find.byIcon(Icons.text_increase_rounded));
      await t.pump();
    }
    expect(c.ayarlar.sohbetYazisi, enBuyukYazi);
    expect(ornek(), greaterThan(once * 1.8));
    await t.tap(find.text('%200'));
    await t.pump();
    expect(c.ayarlar.sohbetYazisi, 1);
    expect(t.takeException(), isNull);
  });

  for (final (en, boy) in [(360.0, 800.0), (1280.0, 800.0)]) {
    for (final oran in [1.0, 1.5, 2.0]) {
      testWidgets('sohbet ${en.toInt()} genişlikte %${(oran * 100).round()}', (
        t,
      ) async {
        final c = await hazirla(t, Size(en, boy));
        final s = Sohbet(c.istemci, {
          'id': 'x',
          'ajan': 'gemini',
          'cwd': '/tmp/deneme',
          'mod': 'otomatik',
        });
        for (final e in <Map<String, dynamic>>[
          {
            'ev': 'kullanici',
            'metin': 'Testleri çalıştırıp hatayı düzeltir misin?',
          },
          {
            'ev': 'arac',
            'aid': '1',
            'ad': 'Bash',
            'ozet': 'flutter test',
            'girdi': '{"command": "flutter test"}',
          },
          {
            'ev': 'arac_sonuc',
            'aid': '1',
            'hata': false,
            'cikti': 'All passed',
          },
          {
            'ev': 'metin',
            'anahtar': 'm',
            'metin':
                '## Sonuç\n\nHata `sepet.dart` içindeydi:\n\n- toplam sıfırdan '
                'başlamıyordu\n- boş sepet denenmiyordu\n\n```dart\nfinal toplam = '
                'urunler.fold(0, (t, u) => t + u.fiyat);\n```\n\n| Test | Durum |\n'
                '|---|---|\n| sepet | geçti |',
          },
          {'ev': 'bitti', 'hata': null, 'jeton': 1200, 'sure': 4000},
        ]) {
          s.isle({'oturum': 'x', 'zaman': 1.0, ...e});
        }
        await kur(
          t,
          SohbetYazisi(
            oran: oran,
            child: SohbetGorunumu(calisma: c, sohbet: s),
          ),
        );
        await t.pump(const Duration(milliseconds: 500));
        expect(t.takeException(), isNull);
        expect(find.byType(Markdown), findsWidgets);
        await kare(t, 'sohbet-${en.toInt()}-${(oran * 100).round()}');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 2));
      });
    }
  }
}
