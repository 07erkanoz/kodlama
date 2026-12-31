import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/ekran/dosyalar.dart';
import 'package:atolye/ekran/dosyalar_parcalari.dart';
import 'package:atolye/model/aktarim.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/cihaz_dosyasi.dart';
import 'package:atolye/servis/paylasim.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Dosyalar sayfası baştan sona, gerçek (geçici) bir köprüyle: gez, küçük
/// resimleri gör, gönder, al, aç, taşı, sil, geri al.
void main() {
  // Gerçek zaman ve gerçek ağ.
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final ortam = Platform.environment;
  final port = int.tryParse(ortam['ATOLYE_DENEME_PORT'] ?? '');

  testWidgets('gerçek köprüyle baştan sona', (t) async {
    final g = Directory(ortam['ATOLYE_DENEME_KOK']!).parent.path;
    final resimler = Directory('$g/Pictures')..createSync();
    Directory('$g/Downloads').createSync();
    final gecici = Directory('$g/cihaz')..createSync();
    CihazDosyalari.denemeIndirilenler = '${gecici.path}/inen';
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => gecici.path,
    );
    // Telefon gibi davranırken Android'in kanalları.
    const kanal = MethodChannel('atolye/dosyalar');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      kanal,
      (_) async => null,
    );

    Future<void> bekle(bool Function() olsun, String ne) async {
      final son = DateTime.now().add(const Duration(seconds: 15));
      while (!olsun()) {
        if (DateTime.now().isAfter(son)) fail('olmadı: $ne');
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    // Aynı ad, bir süre soldaki aktarımlarda da yazar.
    Finder listede(String ad) => find.byElementPredicate((e) {
      final w = e.widget;
      return w is Text &&
          w.data == ad &&
          e.findAncestorWidgetOfExactType<AktarimSatiri>() == null;
    }, description: 'listede "$ad"');

    Future<void> gorun(Finder f) => bekle(() => f.evaluate().isNotEmpty, '$f');

    // Bilgisayardaki dosyalar
    final k = ui.PictureRecorder();
    Canvas(k).drawPaint(Paint()..color = const Color(0xFFFF7733));
    final png = await (await k.endRecording().toImage(
      800,
      600,
    )).toByteData(format: ui.ImageByteFormat.png);
    File('${resimler.path}/Turuncu.png')
        .writeAsBytesSync(png!.buffer.asUint8List());
    File('${resimler.path}/not.txt').writeAsStringSync('merhaba ğüşıöç');
    final veri = List.generate(3 << 20, (i) => Random(i).nextInt(256));
    File('${resimler.path}/video.bin').writeAsBytesSync(veri);
    Directory('${resimler.path}/Klasör/alt').createSync(recursive: true);
    File('${resimler.path}/Klasör/alt/a.txt').writeAsStringSync('a');

    SharedPreferences.setMockInitialValues({
      'kopruProfilleri':
          '[{"id":"p","ad":"deneme","ts_adres":"127.0.0.1","ts_port":$port,'
          '"token":"${ortam['ATOLYE_DENEME_TOKEN']}"}]',
      'etkinProfil': 'p',
    });
    final a = await Ayarlar.yukle();
    a
      ..port = port!
      ..token = ortam['ATOLYE_DENEME_TOKEN']!;
    final c = Calisma(a);
    await c.istemci.baglan();
    await bekle(() => c.yetenek('dosyalar'), 'köprü dosyaları bilmeli');
    expect(dosyalarVar(c), isTrue);

    await t.pumpWidget(
      MaterialApp(
        theme: Tema.koyu(),
        home: DosyalarSayfasi(calisma: c),
      ),
    );
    await gorun(find.text('Bu klasör boş.')); // İndirilenler
    await t.tap(find.text('Resimler'));
    await gorun(find.text('Turuncu.png'));
    expect(find.textContaining('3 MB'), findsOneWidget);
    // Küçük resim köprüden geldi (simgesi yerine resim çizildi).
    await bekle(
      () => t
          .widgetList<RawImage>(find.byType(RawImage))
          .any((x) => x.image != null),
      'küçük resim',
    );

    // Gönder: açık klasöre, bırakılmış gibi
    final gonderilen = File('${gecici.path}/Telefondan.bin')
      ..writeAsBytesSync(veri);
    Paylasim.birakilanlar!(
      Paylasim('', [
        (
          ad: 'x',
          asilAd: 'Telefondan ğ.bin',
          yol: gonderilen.path,
          boyut: veri.length,
        ),
      ]),
    );
    await gorun(find.text('Telefondan ğ.bin'));
    await bekle(
      () => c.aktarimlar.liste.single.hal == AktarimHali.bitti,
      'gönderme',
    );
    expect(File('${resimler.path}/Telefondan ğ.bin').readAsBytesSync(), veri);
    await gorun(find.textContaining('bilgisayarına gönderildi'));

    // Al: bir dosya ve bir klasör birlikte
    // Biten göndermenin ardından liste bir kez tazelenir.
    await t.pump(const Duration(seconds: 1));
    await t.longPress(find.text('video.bin'));
    await gorun(find.text('1 seçildi'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Klasör'));
    await gorun(find.text('2 seçildi'));
    // Bu testte Android'in İndirilenler'i yok: yanıtı kanal verir.
    final inenler = <String, List<int>>{};
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('atolye/paylas'),
      (m) async {
        final x = m.arguments as Map;
        inenler['${x['alt']}/${x['ad']}'] = File('${x['yol']}')
            .readAsBytesSync();
        return 'content://x';
      },
    );
    await t.tap(find.text('Telefona al'));
    await bekle(
      () =>
          c.aktarimlar.liste.length == 3 &&
          c.aktarimlar.liste.every((x) => x.hal == AktarimHali.bitti),
      'alma',
    );
    if (Platform.isAndroid) {
      expect(inenler['/video.bin'], veri);
    } else {
      expect(File('${gecici.path}/inen/video.bin').readAsBytesSync(), veri);
      expect(
        File('${gecici.path}/inen/Klasör/alt/a.txt').readAsStringSync(),
        'a',
      );
    }

    // Aç: metin ve resim uygulamanın içinde
    await t.tap(find.text('not.txt'));
    await gorun(find.text('merhaba ğüşıöç'));
    await t.pageBack();
    await t.pump(const Duration(milliseconds: 500));
    await gorun(find.text('Turuncu.png'));
    await t.tap(find.text('Turuncu.png'));
    await gorun(find.byType(DosyaGorunumu));
    await bekle(
      () => t
          .widgetList<RawImage>(
            find.descendant(
              of: find.byType(DosyaGorunumu),
              matching: find.byType(RawImage),
            ),
          )
          .any((x) => x.image?.width == 800),
      'resmin aslı',
    );
    await t.pageBack();
    await t.pump(const Duration(milliseconds: 500));

    // Taşı
    await gorun(listede('video.bin'));
    await t.longPress(listede('video.bin'));
    await t.pump();
    await t.tap(find.text('Taşı'));
    await t.pump();
    await t.tap(listede('Klasör').last);
    await gorun(find.text('alt'));
    await t.tap(find.text('Buraya taşı'));
    await gorun(listede('video.bin'));
    expect(File('${resimler.path}/Klasör/video.bin').existsSync(), isTrue);
    expect(File('${resimler.path}/video.bin').existsSync(), isFalse);

    // Sil ve geri al
    await t.pump(const Duration(seconds: 1));
    await t.longPress(listede('video.bin'));
    await t.pump();
    await t.tap(find.text('Sil'));
    await bekle(
      () => !File('${resimler.path}/Klasör/video.bin').existsSync(),
      'silme',
    );
    await gorun(find.text('Geri al'));
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('Geri al'));
    await bekle(
      () => File('${resimler.path}/Klasör/video.bin').existsSync(),
      'geri alma',
    );
    await gorun(listede('video.bin'));

    await t.pumpWidget(const SizedBox());
    c.dispose();
    await t.pump(const Duration(seconds: 1));
  }, skip: port == null);
}
