import 'package:atolye/dil/dil.dart';
import 'package:atolye/dil/en.dart';
import 'package:atolye/ekran/ayarlar_ekrani.dart';
import 'package:atolye/ekran/baslangic_ekrani.dart';
import 'package:atolye/ekran/oturum_listesi.dart';
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// İngilizce seçiliyken ekranlar İngilizce çizilir, taşma ya da hata olmaz;
/// Türkçe'ye dönünce yine Türkçe.
void main() {
  tearDown(() => Dil.ayarla('tr'));

  test('tx: İngilizce karşılık, değişken ve Türkçe geri dönüş', () {
    Dil.ayarla('en');
    expect(tx('{n} alt oturum', {'n': 3}), '3 sub-sessions');
    expect(tx('tabloda olmayan metin'), 'tabloda olmayan metin');
    Dil.ayarla('tr');
    expect(tx('{n} alt oturum', {'n': 3}), '3 alt oturum');
  });

  test('İngilizce tablodaki yer tutucular Türkçe anahtarla aynı', () {
    final desen = RegExp(r'\{(\w+)\}');
    final hatalar = <String>[];
    // Çağıran iki değişken verir: Türkçe ekli adı, İngilizce yalın adı kullanır.
    const istisna = {'Başka bir ajan {x} iş verdiğinde'};
    ingilizceMetinler.forEach((tr, en) {
      if (istisna.contains(tr)) return;
      final a = desen.allMatches(tr).map((m) => m[1]).toSet();
      final b = desen.allMatches(en).map((m) => m[1]).toSet();
      if (!a.containsAll(b) || !b.containsAll(a)) hatalar.add('$tr → $en');
    });
    expect(hatalar, isEmpty);
  });

  Future<(Calisma, Sohbet)> kur() async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/home/u/proje',
    });
    s.isle({'ev': 'kullanici', 'metin': 'Test'});
    for (var i = 0; i < 3; i++) {
      s.isle({
        'ev': 'arac',
        'aid': 'k$i',
        'ad': 'Bash',
        'ozet': 'make test$i',
        'girdi': '{}',
      });
      s.isle({'ev': 'arac_sonuc', 'aid': 'k$i', 'cikti': 'ok'});
    }
    s.isle({'ev': 'parca', 'anahtar': 'a', 'metin': 'Done.'});
    s.isle({'ev': 'bitti'});
    return (c, s);
  }

  for (final boyut in [const Size(390, 800), const Size(1200, 900)]) {
    testWidgets('İngilizce ekranlar ${boyut.width.toInt()} genişlikte', (
      t,
    ) async {
      final (c, s) = await kur();
      Dil.ayarla('en');
      t.view.physicalSize = boyut;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      Future<void> ciz(Widget w) async {
        await t.pumpWidget(MaterialApp(home: Scaffold(body: w)));
        await t.pump(const Duration(milliseconds: 300));
        expect(t.takeException(), isNull);
      }

      await ciz(SohbetGorunumu(calisma: c, sohbet: s));
      expect(find.textContaining('ran 3 commands'), findsOneWidget);
      await ciz(OturumListesi(calisma: c));
      await ciz(BaslangicEkrani(calisma: c));
      await ciz(AyarlarEkrani(calisma: c));
      expect(find.text('Settings'), findsWidgets);
      s.dispose();
    });
  }
}
