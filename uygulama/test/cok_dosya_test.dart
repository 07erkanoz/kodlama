import 'package:atolye/arayuz/markdown.dart';
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 23.12.2026: bir turda 5.720 dosya geldi, kart hepsini her karede yeniden
/// çizdi ve uygulama dondu.
void main() {
  testWidgets('binlerce dosyada az düğme çizilir, hepsi listeden açılır', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/p',
    });
    for (var i = 0; i < 6000; i++) {
      s.isle({
        'ev': 'dosya',
        'yol': '/p/k/$i.txt',
        'goreli': 'k/$i.txt',
        'eylem': 'yeni',
      }, bildir: false);
    }
    // Aynı dosya yeniden gelirse ikinci düğme çıkmaz.
    s.isle({
      'ev': 'dosya',
      'yol': '/p/k/5.txt',
      'goreli': 'k/5.txt',
      'eylem': 'degisti',
    });
    String? acilan;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SohbetGorunumu(
            calisma: c,
            sohbet: s,
            dosyaAc: (y) => acilan = y,
          ),
        ),
      ),
    );
    await t.pump();
    final daha = find.textContaining('5976 dosya daha');
    expect(daha, findsOneWidget);
    expect(find.byType(ActionChip).evaluate().length, lessThan(40));
    await t.tap(daha);
    await t.pumpAndSettle();
    expect(find.byType(ListTile).evaluate().length, lessThan(60));
    await t.tap(find.text('k/0.txt'));
    await t.pumpAndSettle();
    expect(acilan, '/p/k/0.txt');
    s.dispose();
  });

  testWidgets(
    'yanıt akarken biten paragraf yeniden kurulmaz, bağlantı çalışır',
    (t) async {
      final acilan = <String>[];
      void ac(String y) => acilan.add(y);
      Future<void> ciz(String m, {ThemeData? tema}) => t.pumpWidget(
        MaterialApp(
          theme: tema,
          home: Scaffold(body: Markdown(m, onLink: ac)),
        ),
      );
      await ciz('[ilk](a.dart)\n\nikinci');
      Widget ilk() => t.widget(find.text('ilk', findRichText: true).first);
      final once = ilk();
      Future<void> bas() => t.tapAt(
        t.getTopLeft(find.text('ilk', findRichText: true).first) +
            const Offset(8, 12),
      );
      await ciz('[ilk](a.dart)\n\nikinci uzadı\n\nüçüncü');
      expect(identical(ilk(), once), isTrue);
      expect(find.text('ikinci uzadı', findRichText: true), findsWidgets);
      expect(find.text('ikinci', findRichText: true), findsNothing);
      await bas();
      expect(acilan, ['a.dart']);
      // Tema değişince hepsi yeniden çizilir.
      await ciz('[ilk](a.dart)\n\nikinci', tema: ThemeData.dark());
      await t.pumpAndSettle();
      expect(identical(ilk(), once), isFalse);
      await bas();
      expect(acilan.length, 2);
    },
  );
}
