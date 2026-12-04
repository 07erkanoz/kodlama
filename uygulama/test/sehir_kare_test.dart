// Kod şehrinin karelerini PNG'ye döker (görsel ayar için; KARE_DIZIN verilmezse atlanır).
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:atolye/arayuz/kod_sehri/ressam.dart';
import 'package:atolye/arayuz/kod_sehri/sehir.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];
  testWidgets('kod şehri kareleri', (t) async {
    if (dizin == null) return;
    // Etiketler okunsun: sistemdeki eş aralıklı yazı tipi (yoksa kutu çıkar).
    await t.runAsync(() async {
      final f = File('/usr/share/fonts/TTF/DejaVuSansMono.ttf');
      if (f.existsSync()) {
        final y = FontLoader('monospace')
          ..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
        await y.load();
      }
    });
    final r = math.Random(3);
    final dosyalar = <(String, int)>[
      for (final k in [
        'lib/ekran',
        'lib/model',
        'lib/arayuz',
        'kopru',
        'test',
        'assets/kurulum',
      ])
        for (var i = 0; i < 4 + r.nextInt(9); i++)
          ('$k/dosya$i.dart', 40 + r.nextInt(1500)),
      ('README.md', 120),
    ];
    final oyun = SehirOyunu(
      sehir: Sehir.kur(dosyalar),
      cwd: '/p',
      ajan: 'claude',
    );
    final kam = Kamera();
    const boyut = Size(720, 1280);
    final saat = ValueNotifier(0);
    Future<void> cek(String ad) async {
      final kayit = ui.PictureRecorder();
      final c = Canvas(kayit);
      SehirRessami(oyun, kam, saat).paint(c, boyut);
      final img = await kayit.endRecording().toImage(
        boyut.width ~/ 1,
        boyut.height ~/ 1,
      );
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(png!.buffer.asUint8List());
    }

    void ilerle(int n) {
      for (var i = 0; i < n; i++) {
        oyun.ilerle(1);
        kam.aci += .0011;
        kam.izle(oyun, 1);
      }
    }

    kam.hazirla(boyut);
    kam.egim = .98;
    kam.uzaklik = 60;
    void olay(Map<String, dynamic> e) => oyun.olay(e);
    await t.runAsync(() async {
      olay({'ev': 'durum', 'durum': 'calisiyor'});
      olay({'ev': 'dusunce_parca'});
      ilerle(90);
      await cek('01_dusunuyor');
      olay({'ev': 'parca'});
      olay({
        'ev': 'arac',
        'aid': 'a1',
        'ad': 'Read',
        'ozet': '',
        'girdi': {'file_path': '/p/lib/model/dosya2.dart'},
      });
      ilerle(150);
      await cek('02_okuyor');
      olay({
        'ev': 'arac',
        'aid': 'a2',
        'ad': 'Grep',
        'ozet': 'kur',
        'girdi': {'pattern': 'kur', 'path': '/p/lib'},
      });
      ilerle(50);
      await cek('03_ariyor');
      olay({
        'ev': 'arac_sonuc',
        'aid': 'a2',
        'cikti': '/p/lib/ekran/dosya1.dart:4: kur()\n/p/lib/model/dosya3.dart',
      });
      ilerle(60);
      await cek('03_buldu');
      olay({
        'ev': 'arac',
        'aid': 'a3',
        'ad': 'Edit',
        'ozet': '',
        'girdi': {
          'file_path': '/p/lib/ekran/dosya1.dart',
          'old_string': 'a\nb',
          'new_string': 'a\nb\nc\nd\ne\nf',
        },
      });
      ilerle(170);
      await cek('04_yaziyor');
      olay({
        'ev': 'arac',
        'aid': 'a4',
        'ad': 'Bash',
        'ozet': 'flutter test',
        'girdi': {'command': 'flutter test'},
      });
      olay({'ev': 'arac_sonuc', 'aid': 'a4'});
      ilerle(110);
      await cek('05_test');
      ilerle(40);
      await cek('06_test_gecti');
      olay({
        'ev': 'arac',
        'aid': 'a5',
        'ad': 'Bash',
        'ozet': 'make',
        'girdi': {'command': 'make build'},
      });
      olay({'ev': 'arac_sonuc', 'aid': 'a5', 'hata': true});
      ilerle(150);
      await cek('07_hata_once');
      ilerle(70);
      await cek('07_hata');
      olay({
        'ev': 'arac',
        'aid': 'a6',
        'ad': 'WebSearch',
        'ozet': 'flutter canvas',
        'girdi': {},
      });
      ilerle(140);
      await cek('08_web');
      olay({'ev': 'bitti'});
      ilerle(200);
      await cek('09_bitti');
      olay({
        'ev': 'inceleme',
        'durum': 'basladi',
        'ajan': 'codex',
        'model': 'gpt-5.2',
        'sayi': 1,
        'ust': 3,
        'dosyalar': ['lib/ekran/dosya1.dart', 'lib/model/dosya2.dart'],
      });
      ilerle(80);
      olay({
        'ev': 'inceleme_arac',
        'ad': 'Read',
        'ozet': '/p/lib/ekran/dosya1.dart',
        'girdi': '{"file_path":"/p/lib/ekran/dosya1.dart"}',
      });
      ilerle(90);
      await cek('10_inceliyor');
      olay({
        'ev': 'inceleme',
        'durum': 'rapor',
        'karar': 'duzelt',
        'bulgular': [
          {
            'onem': 'onemli',
            'metin': 'lib/ekran/dosya1.dart:12 — null kontrolü yok',
          },
          {
            'onem': 'not',
            'metin': 'lib/model/dosya2.dart:40 — ad daha açık olabilir',
          },
        ],
      });
      ilerle(120);
      await cek('11_bayraklar');
      olay({'ev': 'durum', 'durum': 'calisiyor'});
      olay({
        'ev': 'arac',
        'aid': 'f1',
        'ad': 'Edit',
        'ozet': '',
        'girdi': {
          'file_path': '/p/lib/ekran/dosya1.dart',
          'old_string': 'a',
          'new_string': 'a\nb',
        },
      });
      ilerle(220);
      olay({'ev': 'bitti'});
      olay({
        'ev': 'inceleme',
        'durum': 'basladi',
        'ajan': 'codex',
        'model': 'gpt-5.2',
        'sayi': 2,
        'ust': 3,
        'dosyalar': ['lib/ekran/dosya1.dart'],
      });
      ilerle(60);
      olay({
        'ev': 'inceleme',
        'durum': 'rapor',
        'karar': 'onay',
        'bulgular': [],
      });
      olay({'ev': 'inceleme', 'durum': 'bitti', 'karar': 'onay'});
      ilerle(30);
      await cek('12_onay');
    });
  });
}
