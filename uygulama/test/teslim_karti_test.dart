// GitHub'da derlenen dosyanın kartı: nereden ineceği yazar, aynı dosya iki
// kartta bir kez iner.
import 'package:atolye/ekran/teslim_karti.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('GitHub kartı', (t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/p',
    });
    Map<String, dynamic> olay(String id) => {
      'ev': 'teslim',
      'id': id,
      'ad': 'app.apk',
      'boyut': 3 * 1048576,
      'aciklama': '',
      'yol': '/ev/teslim/x.atolye-github',
      'apk': true,
      'github': true,
      'anahtar': 'github/1',
      'zip': 'cikti/app.apk',
    };
    s.isle({'ev': 'kullanici', 'metin': 'derle'});
    s.isle(olay('a'));
    s.isle({'ev': 'kullanici', 'metin': 'yine ver'});
    s.isle(olay('b'));
    s.isle({
      'ev': 'teslim',
      'id': 'c',
      'ad': 'rapor.pdf',
      'boyut': 2048,
      'yol': '/ev/teslim/c-rapor.pdf',
    });
    // Aynı turda aynı ad ve boyda başka bir derleme: ayrı kart. Aynısı tekrar
    // gelirse ya da sonra yerelde yakalanırsa kart çoğalmaz.
    final ayri = Sohbet(c.istemci, {'id': 'o2', 'ajan': 'claude'});
    ayri
      ..isle(olay('a'))
      ..isle({...olay('b'), 'anahtar': 'github/2'})
      ..isle(olay('c'))
      ..isle({
        ...olay('d')..remove('github'),
        'anahtar': null,
        'yol': '/p/app.apk',
      });
    expect(ayri.ogeler.whereType<TeslimOge>().map((o) => o.id), ['a', 'b']);
    ayri
      ..isle({'ev': 'kullanici', 'metin': 'bir daha'})
      ..isle({...olay('y')..remove('github'), 'anahtar': null})
      ..isle(olay('e'))
      ..isle({...olay('f'), 'anahtar': 'github/2'});
    expect(ayri.ogeler.whereType<TeslimOge>().map((o) => o.id).skip(2), [
      'y',
      'e',
      'f',
    ]);
    final kartlar = s.ogeler.whereType<TeslimOge>().toList();
    expect(kartlar.map((o) => o.anahtar), ['github/1', 'github/1', 'c']);
    expect(kartlar.map((o) => o.zip), ['cikti/app.apk', 'cikti/app.apk', null]);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (final o in kartlar)
                TeslimKarti(oge: o, calisma: c, ajan: 'claude'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('GitHub\'dan iner · 3.0 MB'), findsNWidgets(2));
    expect(find.textContaining('sana gönderdi'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
