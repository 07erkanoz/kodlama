import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Yanıt akarken yukarı çıkan kullanıcının okuduğu yer kaymamalı; en alttayken
/// yanıt izlenmeli.
void main() {
  testWidgets('yukarıdayken akan yanıt okunan yeri kaydırmaz', (t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/tmp',
    });
    for (var i = 0; i < 12; i++) {
      s.isle({'ev': 'kullanici', 'metin': 'Soru $i'});
      s.isle({
        'ev': 'parca',
        'anahtar': 'y$i',
        'metin': List.generate(6, (j) => 'Yanıt $i satır $j').join('\n\n'),
      });
    }
    s.isle({'ev': 'durum', 'durum': 'calisiyor'});
    t.view.physicalSize = const Size(800, 900);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SohbetGorunumu(calisma: c, sohbet: s),
        ),
      ),
    );
    await t.pump();

    // En altta: yanıt uzayınca son satır görünür kalır (izlenir).
    s.isle({'ev': 'parca', 'anahtar': 'y11', 'metin': '\n\nSON SATIR A'});
    await t.pump();
    await t.pump();
    expect(find.textContaining('SON SATIR A'), findsOneWidget);

    // Yukarı çık (ters liste: aşağı sürükle) ve okunan satırın yerini al.
    await t.drag(find.byType(ListView), const Offset(0, 500));
    await t.pump(const Duration(seconds: 2));
    final hedef = find.textContaining('Yanıt 10 satır 2');
    expect(hedef, findsOneWidget);
    final once = t.getTopLeft(hedef).dy;

    // Yanıt uzar, yeni öğeler gelir: okunan yer kımıldamamalı.
    for (var k = 0; k < 5; k++) {
      s.isle({
        'ev': 'parca',
        'anahtar': 'y11',
        'metin': '\n\nek satır $k\n\nbir satır daha $k',
      });
      await t.pump();
      expect(t.getTopLeft(hedef).dy, moreOrLessEquals(once, epsilon: 1));
    }
    s.isle({'ev': 'kullanici', 'metin': 'Yeni soru'});

    s.isle({'ev': 'parca', 'anahtar': 'y12', 'metin': 'Yeni yanıt\n\nuzun'});
    await t.pump();
    await t.pump();
    expect(t.getTopLeft(hedef).dy, moreOrLessEquals(once, epsilon: 1));
    expect(find.text('Yanıt sürüyor'), findsOneWidget);

    // Düğme en alta indirir.
    await t.tap(find.text('Yanıt sürüyor'));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Yanıt sürüyor'), findsNothing);
    // En altta yine izlenir.
    s.isle({'ev': 'parca', 'anahtar': 'y12', 'metin': '\n\nEN SON'});
    await t.pump();
    await t.pump();
    final son = t.getBottomLeft(find.textContaining('EN SON')).dy;
    expect(son, lessThan(900));
    expect(find.textContaining('uzun'), findsOneWidget);
    s.dispose();
  });

  testWidgets('bitmiş turun ara çalışması tek satıra katlanır', (t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o2',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/home/u/proje',
    });
    s.isle({'ev': 'kullanici', 'metin': 'Testleri çalıştır'});
    s.isle({'ev': 'parca', 'anahtar': 'a', 'metin': 'Önce bakıyorum.'});
    for (var i = 0; i < 3; i++) {
      s.isle({
        'ev': 'arac',
        'aid': 'k$i',
        'ad': 'Bash',
        'ozet': 'cd /home/u/proje && make test$i',
        'girdi': '{}',
      });
      s.isle({'ev': 'arac_sonuc', 'aid': 'k$i', 'cikti': 'tamam'});
    }
    s.isle({
      'ev': 'arac',
      'aid': 'w',
      'ad': 'Write',
      'ozet': '/home/u/proje/src/a.html',
      'girdi': '{}',
    });
    s.isle({'ev': 'arac_sonuc', 'aid': 'w'});
    s.isle({'ev': 'parca', 'anahtar': 'b', 'metin': 'Ara not: test sürüyor.'});
    s.isle({
      'ev': 'arac',
      'aid': 'r',
      'ad': 'Read',
      'ozet': '/x/y.png',
      'girdi': '{}',
    });
    s.isle({'ev': 'arac_sonuc', 'aid': 'r'});
    s.isle({'ev': 'parca', 'anahtar': 'c', 'metin': 'Bitti: hepsi geçti.'});
    s.isle({'ev': 'durum', 'durum': 'calisiyor'});
    t.view.physicalSize = const Size(800, 900);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SohbetGorunumu(calisma: c, sohbet: s),
        ),
      ),
    );
    await t.pump();
    // Tur sürerken de iş tek satırda: ara not gizli, son not görünür.
    expect(find.textContaining('3 komut çalıştırdı'), findsOneWidget);
    expect(find.textContaining('Ara not'), findsNothing);
    expect(find.textContaining('Bitti: hepsi geçti.'), findsOneWidget);
    s.isle({
      'ev': 'arac',
      'aid': 'k9',
      'ad': 'Bash',
      'ozet': 'make son',
      'girdi': '{}',
    });
    await t.pump();
    expect(find.textContaining('4 komut çalıştırdı'), findsOneWidget);
    s.isle({'ev': 'arac_sonuc', 'aid': 'k9'});
    s.isle({'ev': 'bitti'});
    s.isle({'ev': 'durum', 'durum': 'bekliyor'});
    await t.pump();
    final ozet = find.textContaining('4 komut çalıştırdı');
    expect(ozet, findsOneWidget);
    expect(find.textContaining('1 dosya yazdı'), findsOneWidget);
    expect(find.textContaining('Bitti: hepsi geçti.'), findsOneWidget);
    expect(find.textContaining('Ara not'), findsNothing);

    await t.tap(ozet);
    await t.pump();
    expect(find.textContaining('Ara not'), findsOneWidget);
    // yollar proje klasörüne göre kısalır
    expect(find.textContaining('· src/a.html'), findsWidgets);
    expect(find.textContaining('/home/u/proje'), findsNothing);
    s.dispose();
  });

  testWidgets('başka depodaki dosyanın göreli bağlantısı oraya çözülür', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o3',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/h/Projeler/bios',
    });
    s.isle({'ev': 'kullanici', 'metin': 'taslak'});
    s.isle({
      'ev': 'arac',
      'aid': 'r1',
      'ad': 'Read',
      'ozet': '/h/Projeler/yedek/design/cikti/gun.png',
      'girdi': '{}',
    });
    s.isle({
      'ev': 'arac',
      'aid': 'r2',
      'ad': 'Bash',
      'ozet': 'ls /usr/lib/x',
      'girdi': '{}',
    });
    String coz(String g) => goreliBaglantiCoz(g, s.cwd, s.ogeler);
    expect(
      coz('design/cikti/gun.png'),
      '/h/Projeler/yedek/design/cikti/gun.png',
    );
    expect(
      coz('design/cikti/baska.png'),
      '/h/Projeler/yedek/design/cikti/baska.png',
    );
    expect(coz('lib/a.dart'), '/h/Projeler/bios/lib/a.dart');
    expect(coz('README.md'), '/h/Projeler/bios/README.md');
    s.dispose();
  });

  testWidgets('gönderilen resim balonda görünür, dokununca tam ekran açılır', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o4',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/p',
    });
    s.isle({
      'ev': 'kullanici',
      'metin': 'şuna bak',
      'ekler': [
        '/p/.atolye/ekler/1_klavye.jpeg',
        '/p/.atolye/ekler/2_rapor.pdf',
      ],
    });
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SohbetGorunumu(calisma: c, sohbet: s, dosyaAc: (_) {}),
        ),
      ),
    );
    await t.pump();
    expect(find.byType(Image), findsWidgets); // resim küçük resim olarak
    expect(find.text('rapor.pdf'), findsOneWidget); // öteki ek çip
    await t.tap(find.byType(Image).first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(
      find.text('klavye.jpeg'),
      findsWidgets,
    ); // önizleme sayfasının başlığı
    s.dispose();
  });
}
