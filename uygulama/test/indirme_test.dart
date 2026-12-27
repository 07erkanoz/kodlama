// Güncelleme indirmesi: kopan ve takılan bağlantıda kaldığı yerden sürer.
import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:atolye/ekran/ayarlar_ekrani.dart';
import 'package:atolye/servis/indirme_io.dart';
import 'package:atolye/servis/indirme_iptali.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final veri = List<int>.generate(300000, (i) => (i * 31 + 7) % 256);

  Future<(HttpServer, List<String>)> sunucu() async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final aralik = <String>[];
    var istek = 0;
    s.listen((r) async {
      if (r.uri.path == '/apk') {
        // GitHub gibi: önce depolamaya yönlendir
        r.response
          ..statusCode = 302
          ..headers.set('location', '/depo/apk');
        await r.response.close();
        return;
      }
      istek++;
      final rng = r.headers.value('range');
      aralik.add(rng ?? '-');
      final bas = rng == null
          ? 0
          : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(rng)!.group(1)!);
      r.response
        ..statusCode = rng == null ? 200 : 206
        ..contentLength = veri.length - bas;
      if (rng != null) {
        r.response.headers.set(
          'content-range',
          'bytes $bas-${veri.length - 1}/${veri.length}',
        );
      }
      if (istek == 1) {
        // ilk bağlantı yarıda kopar
        final k = await r.response.detachSocket(writeHeaders: false);
        k.write('HTTP/1.1 200 OK\r\ncontent-length: ${veri.length}\r\n\r\n');
        k.add(veri.sublist(0, 100000));
        await k.flush();
        k.destroy();
        return;
      }
      if (istek == 2) {
        // ikinci bağlantı biraz verip takılır
        r.response.add(veri.sublist(bas, bas + 50000));
        await r.response.flush();
        await Future<void>.delayed(const Duration(seconds: 3));
        try {
          await r.response.close();
        } catch (_) {}
        return;
      }
      r.response.add(veri.sublist(bas));
      await r.response.close();
    });
    return (s, aralik);
  }

  test('kopan ve takılan bağlantıda kaldığı yerden sürer', () async {
    HttpOverrides.global = null; // gerçek yerel sunucu
    final (s, aralik) = await sunucu();
    final d = await Directory.systemTemp.createTemp('indir');
    final f = File('${d.path}/a.apk');
    final oranlar = <double?>[];
    await surdurerekIndir(
      () => Uri.parse('http://127.0.0.1:${s.port}/apk'),
      f,
      ilerleme: oranlar.add,
      etiketsizSur: true,
      sessizlik: const Duration(milliseconds: 500),
      bekleme: const Duration(milliseconds: 10),
    );
    expect(await f.readAsBytes(), veri);
    expect(aralik.first, '-');
    expect(aralik.skip(1).every((x) => x.startsWith('bytes=')), isTrue);
    expect(aralik.length, 3);
    expect(oranlar.last, 1);
    await s.close(force: true);
    await d.delete(recursive: true);
  });

  group('köprüden inen dosyalar', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory d;
    late _Kopru k;

    setUp(() async {
      HttpOverrides.global = null; // gerçek yerel sunucu
      d = await Directory.systemTemp.createTemp('indirmeler');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => d.path,
          );
      Indirmeler.unut();
      k = _Kopru(veri);
      await k.ac();
    });
    tearDown(() async {
      await k.s.close(force: true);
      await d.delete(recursive: true);
    });

    Future<List<int>> oku(String yol) => File(yol).readAsBytes();

    test('inmiş dosya yeniden inmez, uygulama yeniden açılsa da', () async {
      final i = Indirmeler.al('t1', 'Uygulama ğ.apk', boyut: veri.length);
      final yol = await Indirmeler.indir(i, k.adres);
      expect(await oku(yol), veri);
      expect(yol, endsWith('/Uygulama ğ.apk'));
      expect(await Indirmeler.indir(i, k.adres), yol);
      Indirmeler.unut();
      final j = Indirmeler.al('t1', 'Uygulama ğ.apk', boyut: veri.length);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(j.hal, IndirmeHali.indi);
      expect(await Indirmeler.indir(j, k.adres), yol);
      expect(k.istekler, ['-']);
    });

    test('boyutu bilinmeyende değişmediyse inmez, değiştiyse iner', () async {
      final i = Indirmeler.al('t2', 'a.png');
      final yol = await Indirmeler.indir(i, k.adres);
      await Indirmeler.indir(i, k.adres);
      expect(k.istekler, ['-', '304']);
      k.veri = veri.reversed.toList();
      k.etiket = '"yeni"';
      expect(await oku(await Indirmeler.indir(i, k.adres)), k.veri);
      // köprüye ulaşılamıyor: eldeki açılır
      await k.s.close(force: true);
      expect(await Indirmeler.indir(i, k.adres), yol);
    });

    test('durdurulan indirme, uygulama kapansa da kaldığı yerden', () async {
      k.yavas = true;
      final i = Indirmeler.al('t3', 'b.apk', boyut: veri.length);
      final is_ = Indirmeler.indir(i, k.adres);
      final ikinci = Indirmeler.indir(i, k.adres);
      expectLater(ikinci, throwsA(anything));
      while ((i.oran ?? 0) < .3) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      i.durdur();
      await expectLater(is_, throwsA(anything));
      expect(i.hal, IndirmeHali.yarim);
      Indirmeler.unut();
      k.yavas = false;
      final j = Indirmeler.al('t3', 'b.apk', boyut: veri.length);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(j.hal, IndirmeHali.yarim);
      expect(j.oran, greaterThan(.2));
      expect(await oku(await Indirmeler.indir(j, k.adres)), veri);
      expect(k.istekler.length, 2);
      expect(k.istekler.last, startsWith('bytes='));
      expect(k.istekler.last, isNot('bytes=0-'));
    });

    test('yarımken dosya değiştiyse baştan iner, karışmaz', () async {
      k.yavas = true;
      final i = Indirmeler.al('t4', 'c.apk');
      final is_ = Indirmeler.indir(i, k.adres);
      while ((i.oran ?? 0) < .3) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      i.durdur();
      await expectLater(is_, throwsA(anything));
      k
        ..yavas = false
        ..veri = veri.reversed.toList()
        ..etiket = '"yeni"';
      expect(await oku(await Indirmeler.indir(i, k.adres)), k.veri);
    });

    test('köprünün adresi değişse de sürer', () async {
      k.kes = 120000;
      final i = Indirmeler.al('t5', 'd.apk', boyut: veri.length);
      final yeni = _Kopru(veri);
      await yeni.ac();
      final yol = await Indirmeler.indir(
        i,
        () => k.istekler.isEmpty ? k.adres() : yeni.adres(),
      );
      expect(await oku(yol), veri);
      expect(yeni.istekler.single, startsWith('bytes='));
      await yeni.s.close(force: true);
    });

    test('temizleme: listede görünür, silinen yeniden inebilir', () async {
      final i = Indirmeler.al('s1', 'büyük.apk', boyut: veri.length);
      await Indirmeler.indir(i, k.adres);
      k.yavas = true;
      final y = Indirmeler.al('s2', 'yarım.zip', boyut: veri.length);
      final is_ = Indirmeler.indir(y, k.adres);
      while ((y.oran ?? 0) < .3) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // İnerken "hepsini sil": süren dosyaya dokunulmaz
      var l = await Indirmeler.liste();
      expect(
        {for (final d in l) d.ad: d.suruyor},
        {'büyük.apk': false, 'yarım.zip': true},
      );
      final bosalan = await Indirmeler.sil(l);
      expect(bosalan, greaterThanOrEqualTo(veri.length));
      expect(i.hal, IndirmeHali.yok, reason: 'kart yeniden "Kur" der');
      y.durdur();
      await expectLater(is_, throwsA(anything));

      // Uygulama yeniden açılsa da yarım kalanın adı bilinir
      Indirmeler.unut();
      l = await Indirmeler.liste();
      expect(
        (l.single.ad, l.single.yarim, l.single.suruyor),
        ('yarım.zip', true, false),
      );
      expect(await Indirmeler.sil(l), greaterThan(0));
      expect(await Indirmeler.liste(), isEmpty);

      k.yavas = false;
      final j = Indirmeler.al('s1', 'büyük.apk', boyut: veri.length);
      expect(await oku(await Indirmeler.indir(j, k.adres)), veri);
    });

    test('yeni sürüm inince öncekinin paketi silinir', () async {
      Future<String> indir(String a, String ad) =>
          Indirmeler.indir(Indirmeler.al(a, ad, boyut: veri.length), k.adres);
      await indir('v1', 'atolye-guncelleme.apk');
      await indir('baska', 'rapor.pdf');
      final yeni = await indir('v2', 'atolye-guncelleme.apk');
      await Indirmeler.eskileriniSil('atolye-guncelleme.apk', kalsin: yeni);
      final l = await Indirmeler.liste();
      expect({for (final d in l) d.ad}, {'atolye-guncelleme.apk', 'rapor.pdf'});
      expect(l, hasLength(2));
      expect(await File(yeni).exists(), isTrue);
    });

    test('olmayan dosyada beklemeden hata', () async {
      k.yok = true;
      final i = Indirmeler.al('t6', 'e.apk', boyut: 5);
      await expectLater(
        Indirmeler.indir(i, k.adres),
        throwsA(isA<KaliciIndirmeHatasi>()),
      );
      expect(i.hal, IndirmeHali.yok);
      expect(k.istekler.length, 1);
    });

    test('GitHub yapıtı: zip iner, içindeki dosya çıkar', () async {
      final apk = List<int>.generate(900000, (i) => (i * i + i ~/ 7) % 256);
      final ar = Archive()
        ..addFile(ArchiveFile.bytes('cikti/app.apk', apk))
        ..addFile(ArchiveFile.string('oku.txt', 'x'));
      k.veri = ZipEncoder().encode(ar);
      Indirme al() => Indirmeler.al(
        'github1',
        'app.apk',
        boyut: apk.length,
        zip: 'cikti/app.apk',
      );
      k.kes = k.veri.length ~/ 2; // yolda kopar: kaldığı yerden sürer
      final yol = await Indirmeler.indir(al(), k.adres);
      expect(await oku(yol), apk);
      expect(yol, endsWith('/app.apk'));
      expect(k.istekler.length, 2);
      expect(k.istekler.last, startsWith('bytes='));
      expect(k.sorgular, everyElement('1'), reason: 'zip açabildiğini söyler');
      expect(
        Directory(File(yol).parent.path)
            .listSync()
            .map((f) => f.uri.pathSegments.last)
            .toSet(),
        {'app.apk', '.kunye'},
        reason: 'zip yer kaplamaz',
      );
      // Uygulama yeniden açılınca inmiş görünür, yeniden inmez.
      Indirmeler.unut();
      final j = al();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(j.hal, IndirmeHali.indi);
      expect(await Indirmeler.indir(j, k.adres), yol);
      expect(k.istekler.length, 2);
    });

    test(
      'zip açılırken durdurulan: kurulum açılmaz, dosya yeniden inmez',
      () async {
        final apk = List<int>.generate(9000000, (i) => (i * i + i ~/ 7) % 256);
        k.veri = ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.bytes('app.apk', apk)),
        );
        Indirme al() => Indirmeler.al(
          'github3',
          'app.apk',
          boyut: apk.length,
          zip: 'app.apk',
        );
        final i = al();
        final is_ = Indirmeler.indir(i, k.adres);
        final beklenen = expectLater(is_, throwsA(isA<IndirmeIptal>()));
        File? cikan;
        while (cikan == null) {
          await Future<void>.delayed(Duration.zero);
          for (final d in await Indirmeler.liste()) {
            final f = File('${d.yol}/.cikan');
            if (f.existsSync()) cikan = f;
          }
        }
        i.durdur();
        await beklenen;
        expect(await oku(await Indirmeler.indir(al(), k.adres)), apk);
        expect(k.istekler, hasLength(1));
      },
    );

    test('zip içindeki boş dosya bir kez iner', () async {
      k.veri = ZipEncoder().encode(
        Archive()..addFile(ArchiveFile.bytes('bos.txt', const [])),
      );
      Indirme al() =>
          Indirmeler.al('github4', 'bos.txt', boyut: 0, zip: 'bos.txt');
      await Indirmeler.indir(al(), k.adres);
      Indirmeler.unut();
      await Indirmeler.indir(al(), k.adres);
      expect(k.istekler, hasLength(1));
    });

    test('bozuk zip: hata verir, sonraki deneme baştan iner', () async {
      final apk = List<int>.generate(5000, (i) => i % 256);
      final i = Indirmeler.al(
        'github2',
        'app.apk',
        boyut: apk.length,
        zip: 'app.apk',
      );
      await expectLater(Indirmeler.indir(i, k.adres), throwsException);
      expect(i.hal, IndirmeHali.yok);
      k.veri = ZipEncoder().encode(
        Archive()..addFile(ArchiveFile.bytes('app.apk', apk)),
      );
      expect(await oku(await Indirmeler.indir(i, k.adres)), apk);
      expect(k.istekler, ['-', '-']);
    });
  });

  testWidgets('ayarlarda inenler görünür ve silinir', (t) async {
    final d = Directory.systemTemp.createTempSync('inenler');
    addTearDown(() => d.deleteSync(recursive: true));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => d.path,
    );
    Indirmeler.unut();
    for (var i = 1; i <= 7; i++) {
      File('${d.path}/derleme/k$i/dosya$i.apk')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List.filled(i * 1048576, 0));
    }
    // Her disk adımı gerçek saatle ilerler: beklenen yazı görünene dek.
    Future<void> bekle(String yazi) async {
      for (var i = 0; i < 600 && find.text(yazi).evaluate().isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await t.pump(const Duration(milliseconds: 5));
      }
      expect(find.text(yazi), findsOneWidget);
    }

    t.view.physicalSize = const Size(720, 2400); // dar telefon
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: InenlerBolumu())),
      ),
    );
    await bekle('7 dosya · 28.0 MB');
    expect(find.text('dosya7.apk'), findsOneWidget);
    expect(find.text('dosya1.apk'), findsNothing, reason: 'en büyükler önce');
    await t.tap(find.byTooltip('Sil').first);
    await bekle('6 dosya · 21.0 MB');
    await bekle('7.0 MB boşaltıldı');
    await t.tap(find.text('Hepsini sil'));
    await bekle('İndirilmiş dosya yok.');
    expect(Directory('${d.path}/derleme').listSync(), isEmpty);
  });

  testWidgets('sohbet kayıp dönünce resim yeniden inmez', (t) async {
    await t.runAsync(() async {
      HttpOverrides.global = null;
      final d = await Directory.systemTemp.createTemp('resim');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => d.path,
      );
      Indirmeler.unut();
      final png = await File('assets/simge/atolye.png').exists()
          ? await File('assets/simge/atolye.png').readAsBytes()
          : _png;
      final k = _Kopru(png);
      await k.ac();
      Future<void> yukle() async {
        final bitti = Completer<void>();
        kopruResmi('ofis|/a/b.png', k.adres)
            .resolve(ImageConfiguration.empty)
            .addListener(
              ImageStreamListener(
                (_, _) => bitti.isCompleted ? null : bitti.complete(),
                onError: (e, _) => bitti.completeError(e),
              ),
            );
        await bitti.future.timeout(const Duration(seconds: 10));
      }

      await yukle();
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      await yukle();
      expect(k.istekler, ['-', '304']);
      await k.s.close(force: true);
      await d.delete(recursive: true);
    });
  });
}

final _png = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, //
  0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 0x1F, 0x15, 0xC4, 0x89,
  0, 0, 0, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0,
  0xF0, 0x1F, 0, 5, 0, 1, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0, 0, 0, 0, 0x49, 0x45,
  0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

/// Köprünün /dosya sunumu: ETag, If-None-Match, Range + If-Range.
class _Kopru {
  _Kopru(this.veri);
  List<int> veri;
  String etiket = '"ilk"';
  bool yavas = false, yok = false;
  int? kes;
  final istekler = <String>[];
  final sorgular = <String?>[];
  late HttpServer s;

  Uri adres() => Uri.parse('http://127.0.0.1:${s.port}/dosya');

  Future<void> ac() async {
    s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((r) async {
      try {
        await _ver(r);
      } catch (_) {} // istemci bağlantıyı kesti
    });
  }

  Future<void> _ver(HttpRequest r) async {
    final y = r.response;
    sorgular.add(r.uri.queryParameters['zip']);
    if (yok) {
      istekler.add('404');
      y.statusCode = 404;
      return y.close();
    }
    y.headers.set('etag', etiket);
    if (r.headers.value('if-none-match') == etiket) {
      istekler.add('304');
      y.statusCode = 304;
      return y.close();
    }
    final rng = r.headers.value('if-range') == etiket
        ? r.headers.value('range')
        : null;
    istekler.add(rng ?? '-');
    final bas = rng == null
        ? 0
        : int.parse(RegExp(r'(\d+)-').firstMatch(rng)!.group(1)!);
    y.statusCode = rng == null ? 200 : 206;
    y.contentLength = veri.length - bas;
    if (rng != null) {
      y.headers.set(
        'content-range',
        'bytes $bas-${veri.length - 1}/${veri.length}',
      );
    }
    if (kes case final n?) {
      kes = null;
      final k = await y.detachSocket();
      k.add(veri.sublist(bas, bas + n));
      await k.flush();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      k.destroy();
      return;
    }
    for (var n = bas; n < veri.length; n += 10000) {
      y.add(veri.sublist(n, (n + 10000).clamp(0, veri.length)));
      if (yavas) {
        await y.flush();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
    await y.close();
  }
}
