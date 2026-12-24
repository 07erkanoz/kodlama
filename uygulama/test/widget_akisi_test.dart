import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/model/widget_akisi.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Sohbet s;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    s = Sohbet(c.istemci, {'id': 'a', 'ajan': 'claude', 'baslik': 'x'});
  });

  test('satırlar: kısa, düz yazı, eskiden yeniye', () {
    s.isle({'ev': 'kullanici', 'metin': 'Şunu  yap\nlütfen'});
    s.isle({
      'ev': 'arac',
      'aid': '1',
      'ad': 'Read',
      'ozet': '/home/u/proje/main.dart',
      'girdi': '{}',
    });
    s.isle({'ev': 'arac_sonuc', 'aid': '1', 'cikti': 'tamam'});
    s.isle({
      'ev': 'arac',
      'aid': '2',
      'ad': 'Bash',
      'ozet': 'flutter test',
      'girdi': '{}',
    });
    s.isle({'ev': 'arac_sonuc', 'aid': '2', 'cikti': 'x', 'hata': true});
    s.isle({
      'ev': 'metin',
      'metin': '## Bitti\n\n**Hepsi** `tamam`, [rapor](http://x) burada.',
    });
    expect(WidgetAkisi.satirlar(s), [
      {'t': 'sen', 'm': 'Şunu yap lütfen'},
      {'t': 'oku', 'm': 'main.dart'},
      {'t': 'komut', 'm': 'flutter test', 'e': 'hata'},
      {'t': 'metin', 'm': 'Bitti Hepsi tamam, rapor burada.'},
    ]);
  });

  test('uzun sohbette yalnız son satırlar gider', () {
    for (var i = 0; i < 60; i++) {
      s.isle({'ev': 'kullanici', 'metin': 'ileti $i'});
    }
    final l = WidgetAkisi.satirlar(s);
    expect(l, hasLength(WidgetAkisi.enCok));
    expect(l.last['m'], 'ileti 59');
  });

  test('gösterilen sohbet: seçilen, silindiyse ayara uyan ilk', () {
    final sirali = [
      {'id': 'a', 'goreli': 'p1', 'durum': 'bos'},
      {'id': 'b', 'goreli': 'p2', 'durum': 'bos'},
      {'id': 'c', 'goreli': 'p2', 'durum': 'calisiyor'},
    ];
    String? g(String? secili, [Map<String, dynamic>? ayar]) =>
        WidgetAkisi.gosterilen(secili, ayar, sirali, {});
    expect(g('b'), 'b');
    expect(g(null), 'a');
    expect(g('silinmis'), 'a');
    expect(g(null, {'proje': 'p2'}), 'b');
    expect(g(null, {'yalnizCalisan': true}), 'c');
    expect(g(null, {'proje': 'yok'}), isNull);
    expect(
      WidgetAkisi.secimler([
        {'kimlik': 1, 'tur': 'akis', 'oturum': 'b'},
        {'kimlik': 2, 'tur': 'akis'},
        {'kimlik': 3, 'tur': 'buyuk'},
      ]),
      {1: 'b', 2: null},
    );
  });
}
