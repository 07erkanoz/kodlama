import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/ayar_gorunum.dart';
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ajanın düşünceleri gözden kaçmamalı: ayara göre açık durur ya da katlanır.
void main() {
  tearDown(() => Dil.ayarla('tr'));

  Future<(Calisma, Sohbet)> kur(
    WidgetTester t, {
    bool? acik,
    String ajan = 'claude',
  }) async {
    SharedPreferences.setMockInitialValues({'dusunceAcik': ?acik});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': ajan,
      'baslik': 'deneme',
      'cwd': '/tmp',
    });
    addTearDown(s.dispose);
    t.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    s.isle({'ev': 'kullanici', 'metin': 'Bak bakalım'});
    await t.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: c,
          builder: (_, _) => Scaffold(
            body: SohbetGorunumu(calisma: c, sohbet: s),
          ),
        ),
      ),
    );
    return (c, s);
  }

  Finder yazi(String m) => find.textContaining(m, findRichText: true);

  for (final ajan in [
    'claude',
    'codex',
    'agy',
    'opencode',
    'gemini',
    'kendi',
  ]) {
    testWidgets('$ajan: düşünce kendiliğinden açık, dokununca katlanır', (
      t,
    ) async {
      final (_, s) = await kur(t, ajan: ajan);
      s.isle({'ev': 'dusunce', 'anahtar': 'd', 'metin': '**Sorun** kilitte.'});
      s.isle({'ev': 'metin', 'anahtar': 'm', 'metin': 'Düzelttim.'});
      s.isle({'ev': 'bitti'});
      await t.pump();
      expect(yazi('Sorun kilitte.'), findsOneWidget); // yıldızlar çizilmez
      await t.tap(find.byIcon(Icons.psychology_outlined));
      await t.pump();
      expect(yazi('Sorun kilitte.'), findsNothing);
      await t.tap(find.text('Düşünce'));
      await t.pump();
      expect(yazi('Sorun kilitte.'), findsOneWidget);
    });
  }

  testWidgets('ayar kapalıyken katlanır; değişince açık sohbete hemen yansır', (
    t,
  ) async {
    final (c, s) = await kur(t, acik: false);
    s.isle({'ev': 'dusunce', 'anahtar': 'd', 'metin': 'Sorun kilitte.'});
    s.isle({'ev': 'metin', 'anahtar': 'm', 'metin': 'Düzelttim.'});
    s.isle({'ev': 'bitti'});
    await t.pump();
    expect(yazi('Sorun kilitte.'), findsNothing);
    expect(find.text('Düşünce'), findsOneWidget);
    c.dusunceAcikDegistir(true);
    await t.pump();
    expect(yazi('Sorun kilitte.'), findsOneWidget);
    expect((await Ayarlar.yukle()).dusunceAcik, isTrue);
    c.dusunceAcikDegistir(false);
    await t.pump();
    expect(yazi('Sorun kilitte.'), findsNothing);
  });

  testWidgets('yazılı yanıtsız biten turda son düşünce hep açık gelir', (
    t,
  ) async {
    final (_, s) = await kur(t, acik: false);
    s.isle({'ev': 'dusunce', 'anahtar': 'd1', 'metin': 'İlk adım.'});
    s.isle({'ev': 'dusunce', 'anahtar': 'd2', 'metin': 'Sonuç: 42.'});
    await t.pump();
    expect(yazi('Sonuç: 42.'), findsNothing); // tur sürüyor
    s.isle({'ev': 'bitti'});
    await t.pump();
    expect(yazi('Sonuç: 42.'), findsOneWidget);
    expect(yazi('İlk adım.'), findsNothing);
  });

  testWidgets('akarken: açıkta hepsi, kapalıda son üç satır; boşu görünmez', (
    t,
  ) async {
    for (final acik in [true, false]) {
      final (_, s) = await kur(t, acik: acik);
      s.isle({'ev': 'durum', 'durum': 'calisiyor'});
      s.isle({'ev': 'dusunce_parca', 'anahtar': 'd', 'metin': ''});
      await t.pump();
      expect(find.byIcon(Icons.psychology_outlined), findsNothing);
      s.isle({
        'ev': 'dusunce_parca',
        'anahtar': 'd',
        'metin': 'bir\n\niki\n\nüç\n\ndört',
      });
      await t.pump();
      expect(yazi('dört'), findsOneWidget);
      expect(yazi('bir'), acik ? findsOneWidget : findsNothing);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('ayar sayfasındaki anahtar', (t) async {
    for (final (dil, ad) in [
      ('tr', 'Düşünceler açık dursun'),
      ('en', 'Keep thinking open'),
    ]) {
      Dil.ayarla(dil);
      SharedPreferences.setMockInitialValues({});
      final c = Calisma(await Ayarlar.yukle());
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: GorunumAyarlari(calisma: c)),
          ),
        ),
      );
      expect(c.ayarlar.dusunceAcik, isTrue);
      await t.ensureVisible(find.text(ad));
      await t.tap(find.text(ad));
      await t.pump();
      expect(c.ayarlar.dusunceAcik, isFalse);
      await t.pumpWidget(const SizedBox());
    }
  });
}
