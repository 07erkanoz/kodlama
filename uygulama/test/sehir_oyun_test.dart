// Kod şehrinin olay mantığı: onaylar, tur sonucu, gerçek arama hedefleri.
import 'package:atolye/arayuz/kod_sehri/sehir.dart';
import 'package:flutter_test/flutter_test.dart';

SehirOyunu _oyun() => SehirOyunu(
  sehir: Sehir.kur([
    ('lib/a.dart', 100),
    ('lib/b.dart', 200),
    ('lib/c/d.dart', 50),
    ('test/t.dart', 80),
  ]),
  cwd: '/p',
  ajan: 'claude',
);

void main() {
  test('birden çok onay: biri kapanınca öteki sürer', () {
    final o = _oyun();
    o.olay({'ev': 'onay', 'rid': 'r1', 'arac': 'Bash', 'ozet': 'x'});
    o.olay({'ev': 'onay', 'rid': 'r2', 'arac': 'Edit', 'ozet': 'y'});
    expect(o.onaylar.length, 2);
    o.olay({'ev': 'onay_kapandi', 'rid': 'r2'});
    expect(o.onay?.rid, 'r1');
    o.olay({'ev': 'onay_kapandi', 'rid': 'r1'});
    expect(o.onay, isNull);
  });

  test('tur sonucu yalnız o turun dosyalarını sayar', () {
    final o = _oyun();
    o.olay({'ev': 'durum', 'durum': 'calisiyor'});
    o.olay({'ev': 'dosya', 'yol': '/p/lib/a.dart', 'eylem': 'degisti'});
    o.olay({'ev': 'bitti'});
    expect(o.bittiMetni, contains('1 dosya'));
    o.olay({'ev': 'durum', 'durum': 'calisiyor'});
    o.olay({'ev': 'bitti'});
    expect(o.bittiMetni, 'Tamamlandı');
  });

  test('arama sonucu gelince robot eşleşen dosyalara gider', () {
    final o = _oyun();
    o.olay({
      'ev': 'arac',
      'aid': 'g1',
      'ad': 'Grep',
      'ozet': 'kur',
      'girdi': {'pattern': 'kur', 'path': '/p/lib'},
    });
    o.ilerle(1);
    final e = o.simdiki!;
    expect(e.tur, 'ara');
    expect(e.duraklar, isEmpty); // sonuç yok: rastgele bina yok
    expect(e.bolge.map((b) => b.yol), isNot(contains('test/t.dart')));
    o.olay({
      'ev': 'arac_sonuc',
      'aid': 'g1',
      'cikti': '/p/lib/c/d.dart:12:  kur();\n/p/lib/b.dart',
    });
    expect(e.duraklar.map((b) => b.yol), ['lib/c/d.dart', 'lib/b.dart']);
  });

  test('Codex okuma komutu kuleye değil dosyaya gider', () {
    final o = _oyun();
    o.olay({
      'ev': 'arac',
      'aid': 'c1',
      'ad': 'Komut',
      'ozet': 'sed -n 1,40p lib/a.dart',
      'girdi': {
        'command': 'sed -n 1,40p lib/a.dart',
        'eylemler': [
          {'type': 'read', 'path': 'lib/a.dart', 'name': 'a.dart'},
        ],
      },
    });
    o.ilerle(1);
    expect(o.simdiki?.tur, 'oku');
    expect(o.bina(o.simdiki?.yol)?.yol, 'lib/a.dart');
  });

  test('tanınmayan araç web sayılmaz', () {
    final o = _oyun();
    o.olay({'ev': 'arac', 'aid': 'm1', 'ad': 'mcp__x__y', 'ozet': 'z'});
    o.ilerle(1);
    expect(o.simdiki?.tur, 'arac');
  });
}
