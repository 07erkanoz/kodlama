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

  test('komut satırında klasöre geçiş değil asıl komut görünür', () {
    for (final (i, k) in [
      'cd /home/u/uzun/yol && flutter test',
      'cd "/home/u/a b" ; cd x && git status',
      'cd /home/u',
    ].indexed) {
      s.isle({'ev': 'arac', 'aid': '$i', 'ad': 'Bash', 'ozet': k});
    }
    expect(
      [for (final x in WidgetAkisi.satirlar(s)) x['m']],
      ['flutter test', 'git status', 'cd /home/u'],
    );
  });

  test('Launcher sayfasında yazı kesilmez, paragraflarıyla gider', () {
    final uzun = 'Uzun bir cümle daha. ' * 200;
    s.isle({'ev': 'kullanici', 'metin': 'Birinci satır\nikinci satır'});
    s.isle({
      'ev': 'metin',
      'metin':
          '## Bitti\n\n$uzun\n\n- **Atölye:** [rapor](http://x)\n'
          '- `kod`\n\n| Ad | Süre |\n|---|---|\n| a | 3 |\n\n'
          '```dart\n# yorum\n- x\n```\n\n---\nSon.',
    });
    final l = WidgetAkisi.satirlar(s, tam: true);
    expect(l.first['m'], 'Birinci satır\nikinci satır');
    expect(
      l.last['m'],
      '**Bitti**\n\n${uzun.trim()}\n\n• **Atölye:** rapor\n• `kod`\n\n'
      'Ad · Süre\na · 3\n\n# yorum\n- x\n\nSon.',
    );
    // Widget'ta kısa kalır.
    expect((WidgetAkisi.satirlar(s).last['m'] as String).length, 401);
  });

  test('Launcher sayfası: adımlar yok, düşünceler tam, o anki iş ayrı', () {
    expect(WidgetAkisi.simdi(s), '');
    s.isle({'ev': 'durum', 'durum': 'calisiyor'});
    s.isle({'ev': 'kullanici', 'metin': 'Düzelt'});
    expect(WidgetAkisi.simdi(s), 'dusunce');
    s.isle({'ev': 'dusunce', 'metin': 'Önce **dosyaya** bakayım.\n\nSonra.'});
    for (var i = 0; i < 80; i++) {
      s.isle({
        'ev': 'arac',
        'aid': 'k$i',
        'ad': i.isEven ? 'Read' : 'Bash',
        'ozet': i.isEven ? '/p/a.dart' : 'make',
        'girdi': '{}',
      });
      expect(WidgetAkisi.simdi(s), i.isEven ? 'oku' : 'komut');
    }
    s.isle({'ev': 'parca', 'metin': 'Oldu'});
    expect(WidgetAkisi.simdi(s), 'metin');
    s.isle({'ev': 'metin', 'metin': 'Oldu.'});
    final l = WidgetAkisi.satirlar(s, tam: true);
    expect([for (final x in l) x['t']], ['sen', 'dusunce', 'metin']);
    expect(l[1]['m'], 'Önce **dosyaya** bakayım.\n\nSonra.');
    // Ana ekran widget'ı adımları göstermeyi sürdürür.
    expect(WidgetAkisi.satirlar(s).any((x) => x['t'] == 'komut'), isTrue);
    s.isle({'ev': 'durum', 'durum': 'bosta'});
    expect(WidgetAkisi.simdi(s), '');
  });

  test('Launcher sayfasına giden yazının toplamı sınırlı, en yenisi tam', () {
    for (var i = 0; i < 40; i++) {
      s.isle({'ev': 'kullanici', 'metin': '$i ${'x' * 5000}'});
    }
    final l = WidgetAkisi.satirlar(s, tam: true);
    final toplam = l.fold(0, (n, x) => n + (x['m'] as String).length);
    expect(toplam, lessThanOrEqualTo(60000));
    expect(l.last['m'], '39 ${'x' * 5000}');
    expect(l.length, greaterThan(10));
  });

  test('Launcher sayfasında çok uzun yanıtın sonu görünür', () {
    s.isle({
      'ev': 'metin',
      'metin':
          '${'Eski satır.\n' * 3000}```\n${'kod # x\n' * 1500}```\n\n'
          '## Sonuç\n- bitti 🎉',
    });
    final m = WidgetAkisi.satirlar(s, tam: true).single['m'] as String;
    expect(m.length, inInclusiveRange(15000, 20000));
    expect(m, startsWith('…\n'));
    expect(m, endsWith('kod # x\n\n**Sonuç**\n• bitti 🎉'));
    // Kesilen yer kodun içinde: gerisi yine kod sayılır, sonrası yazı.
    s.isle({'ev': 'metin', 'metin': '```\n${'# kod\n' * 5000}```\n# Son'});
    final k = WidgetAkisi.satirlar(s, tam: true).last['m'] as String;
    expect(k, startsWith('…\n# kod\n'));
    expect(k, endsWith('# kod\n**Son**'));
    // Tek uzun satır, tam kod işaretinin yanından kesilse de kaybolmaz.
    for (var i = 0; i < 6; i++) {
      s.isle({'ev': 'metin', 'metin': 'a${'~~~ x' * 5000}${'b' * i}'});
      final t = WidgetAkisi.satirlar(s, tam: true).last['m'] as String;
      expect(t.length, greaterThan(19000));
      expect(t, startsWith('…'));
    }
    // Emoji ortadan bölünmez.
    s.isle({'ev': 'metin', 'metin': 'a${'🎉' * 15000}'});
    final e = WidgetAkisi.satirlar(s, tam: true).last['m'] as String;
    expect(e.substring(1).runes.toSet(), {'🎉'.runes.single});
  });

  test('kapanmamış ayraçlarla dolu uzun yazı bekletmez', () {
    for (final x in ['[' * 60000, '[a](' * 15000, '{"a":[1,{"b":"c"' * 4000]) {
      s.isle({'ev': 'metin', 'metin': x});
    }
    final sure = Stopwatch()..start();
    WidgetAkisi.satirlar(s, tam: true);
    WidgetAkisi.satirlar(s);
    expect(sure.elapsedMilliseconds, lessThan(600));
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
