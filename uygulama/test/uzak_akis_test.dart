import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:atolye/ekran/canli_masaustu.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:atolye/servis/uzak_akis.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Akış veren bilgisayar: biletler bekler, test sırayla yanıtlar.
class _Bilgisayar {
  final biletler = <(Map<String, dynamic>, Completer<Map<String, dynamic>>)>[];
  final cagrilar = <(String, Map<String, dynamic>)>[];
  final girdiler = <Completer<Map<String, dynamic>>>[];
  int s = 0;

  Future<Map<String, dynamic>> iste(String op, Map<String, dynamic> a) async {
    cagrilar.add((op, a));
    switch (op) {
      case 'canli_masaustu_akis_baslat':
        return {'tamam': true};
      case 'canli_masaustu_akis_al':
        final c = Completer<Map<String, dynamic>>();
        biletler.add((a, c));
        return c.future;
      case 'canli_masaustu_girdi':
        final c = Completer<Map<String, dynamic>>();
        girdiler.add(c);
        return c.future;
      case 'canli_masaustu_akis_dur':
        for (final (_, c) in biletler) {
          c.complete({'tur': 'bitti'});
        }
        biletler.clear();
        return {'tur': 'bitti'};
    }
    return {};
  }

  void ver(Map<String, dynamic> r, {int? no}) =>
      biletler.removeAt(0).$2.complete({...r, 's': no ?? ++s, 'hiz': 90000});
  int kac(String op) => cagrilar.where((c) => c.$1.endsWith(op)).length;
}

void main() {
  test(
    'yanıtlar karışık gelse de sırayla işlenir, işlenen bildirilir',
    () async {
      final pc = _Bilgisayar(), islenen = <int>[];
      final akis = UzakAkis(
        iste: pc.iste,
        isle: (l) async => islenen.addAll([for (final r in l) r['s'] as int]),
        en: () => 1600,
        video: () => true,
        bilet: 4,
      );
      final son = akis.calis(kalite: 'oto');
      await pumpEventQueue();
      // Biletler başlatmanın yanıtını beklemeden yola çıkar
      expect(pc.cagrilar.first.$1, 'canli_masaustu_akis_baslat');
      expect(pc.biletler, hasLength(4));
      pc.ver({'tur': 'parca'}, no: 2);
      await pumpEventQueue();
      expect(islenen, isEmpty);
      pc.ver({'tur': 'parca'}, no: 1);
      await pumpEventQueue();
      expect(islenen, [1, 2]);
      expect(pc.biletler, hasLength(4), reason: 'bilet hep dolu');
      expect(pc.biletler.last.$1['al'], 2);
      akis.dur();
      expect(await son, isTrue);
      expect(pc.kac('akis_dur'), 1);
    },
  );

  test('işleme sürerken kapanınca bekleyen bilet kalmaz', () async {
    final pc = _Bilgisayar(), kapi = Completer<void>();
    var biten = 0;
    final akis = UzakAkis(
      iste: (op, a) => pc.iste(op, a).whenComplete(() {
        if (op.endsWith('_al')) biten++;
      }),
      isle: (_) => kapi.future,
      en: () => 1600,
      video: () => true,
      bilet: 3,
    );
    final son = akis.calis(kalite: 'oto');
    await pumpEventQueue();
    pc
      ..ver({'tur': 'parca'})
      ..ver({'tur': 'parca'});
    await pumpEventQueue();
    akis.dur();
    expect(await son, isTrue);
    kapi.complete();
    await pumpEventQueue();
    expect(biten, 3);
    expect(pc.kac('akis_al'), 3, reason: 'kapandıktan sonra istek yok');
  });

  test('akışı bilmeyen bilgisayar ve düşen hat', () async {
    UzakAkis yeni(UzakIstek iste) => UzakAkis(
      iste: iste,
      isle: (_) async {},
      en: () => 1600,
      video: () => false,
    );
    expect(await yeni((_, _) async => {}).calis(kalite: 'oto'), isFalse);
    final red = yeni((_, _) async => throw KopruHatasi('bilinmeyen işlem'));
    await expectLater(red.calis(kalite: 'oto'), throwsA(isA<KopruHatasi>()));
    expect(red.baslatilamadi, isTrue);
    final kilitli = yeni(
      (op, _) async => op.endsWith('baslat')
          ? {'tamam': true}
          : throw KopruHatasi('bilgisayar kilitli'),
    );
    await expectLater(
      kilitli.calis(kalite: 'oto'),
      throwsA(isA<KopruHatasi>()),
    );
    expect(kilitli.baslatilamadi, isFalse);
  });

  testWidgets('parça, video, yeniden parça; girdi yanıt beklemeden gider', (
    t,
  ) async {
    final medya = <MethodCall>[];
    const kanal = MethodChannel('atolye/uzakmedya');
    final haberci =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    haberci.setMockMethodCallHandler(kanal, (c) async {
      medya.add(c);
      return c.method == 'videoAc' ? 5 : null;
    });
    addTearDown(() => haberci.setMockMethodCallHandler(kanal, null));
    Future<String> renk(Color c, int en, int boy) async {
      final r = ui.PictureRecorder();
      Canvas(r).drawColor(c, BlendMode.src);
      final g = await r.endRecording().toImage(en, boy);
      final b = await g.toByteData(format: ui.ImageByteFormat.png);
      return base64Encode(b!.buffer.asUint8List());
    }

    late String zemin, kucuk;
    await t.runAsync(() async {
      zemin = await renk(const Color(0xFF0000FF), 80, 45); // yarı boyda gelir
      kucuk = await renk(const Color(0xFFFF0000), 32, 16);
    });
    final pc = _Bilgisayar();
    await t.pumpWidget(
      MaterialApp(
        home: CanliMasaustu(baslik: 'ofis', iste: pc.iste),
      ),
    );
    Future<void> gec() async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 10));
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      await t.pump();
    }

    await gec();
    expect(pc.biletler, hasLength(12));
    Map<String, dynamic> parca(bool tam, List<dynamic> p, {bool? gizli}) => {
      'tur': 'parca',
      'genislik': 160,
      'yukseklik': 90,
      'tam': tam,
      'gizli': ?gizli,
      'parcalar': [p],
    };
    pc
      ..ver(parca(true, [0, 0, zemin, 160, 90]))
      ..ver(parca(false, [128, 64, kucuk, 32, 26]));
    await gec();
    final resim = t.widget<RawImage>(find.byType(RawImage)).image!;
    expect((resim.width, resim.height), (160, 90));
    late ByteData b;
    await t.runAsync(() async => b = (await resim.toByteData())!);
    int nokta(int x, int y) => b.getUint32((y * 160 + x) * 4);
    expect(nokta(10, 10), 0x0000FFFF);
    expect(
      nokta(150, 85),
      0xFF0000FF,
      reason: 'küçük gelen parça yerine yayılır',
    );

    Map<String, dynamic> video(bool anahtar) => {
      'tur': 'video',
      'v': 1,
      'genislik': 88,
      'yukseklik': 50,
      'kareler': [
        [
          anahtar,
          base64Encode([0, 0, 0, 1, 0x65]),
        ],
      ],
    };
    pc.ver(video(true));
    await gec();
    expect(find.byType(Texture), findsOneWidget);
    pc
      ..ver(parca(false, [0, 0, kucuk, 32, 16], gizli: true))
      ..ver(video(false));
    await gec();
    expect(find.byType(Texture), findsOneWidget);
    pc.ver({'tur': 'goster'});
    await gec();
    expect(find.byType(Texture), findsNothing);
    // Yeniden hareket: aynı çözücü sürer
    pc.ver(video(false));
    await gec();
    expect(find.byType(Texture), findsOneWidget);
    expect(medya.where((c) => c.method == 'videoAc'), hasLength(1));
    expect(medya.where((c) => c.method == 'videoKare'), hasLength(3));

    // Girdi: ilki yanıtlanmadan sonrakiler de yola çıkar, ama sınırlı sayıda
    final orta = t.getCenter(find.byType(RawImage));
    for (var i = 0; i < 6; i++) {
      await t.tapAt(orta + Offset(i * 30, 0));
      await t.pump(const Duration(milliseconds: 5));
    }
    expect(pc.girdiler.length, greaterThan(4));
    expect(pc.girdiler.length, lessThanOrEqualTo(8));

    // Çözücü düşerse akış yeniden açılır; videodan ancak üçüncüde vazgeçilir
    for (var i = 1; i <= 3; i++) {
      final once = pc.kac('akis_baslat');
      await haberci.handlePlatformMessage(
        'atolye/uzakmedya',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('videoHatasi', 'bozuk'),
        ),
        (_) {},
      );
      await gec();
      expect(pc.kac('akis_baslat'), once + 1);
      expect(
        pc.cagrilar.lastWhere((c) => c.$1.endsWith('akis_baslat')).$2['video'],
        i < 3,
      );
    }
    for (final g in pc.girdiler) {
      if (!g.isCompleted) g.complete({});
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
    expect(pc.biletler, isEmpty, reason: 'sayfa kapanınca akış durur');
  });

  test(
    'aradaki yanıt kaybolursa akış biter, boş yanıt kayıp sayılmaz',
    () async {
      final pc = _Bilgisayar(), islenen = <int>[];
      final akis = UzakAkis(
        iste: pc.iste,
        isle: (l) async => islenen.addAll([for (final r in l) r['s'] as int]),
        en: () => 1600,
        video: () => true,
        bilet: 4,
        eksikSure: const Duration(milliseconds: 60),
      );
      var bitti = false;
      final son = akis.calis(kalite: 'oto').whenComplete(() => bitti = true);
      await pumpEventQueue();
      pc.ver({'tur': 'parca'}, no: 1);
      pc.biletler.removeAt(0).$2.complete({'tur': 'bos'});
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(bitti, isFalse, reason: 'duran ekran');
      pc.ver({'tur': 'parca'}, no: 3); // 2 geç kaldı ama geldi
      await Future<void>.delayed(const Duration(milliseconds: 20));
      pc.ver({'tur': 'parca'}, no: 2);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect((bitti, islenen.join()), (false, '123'));
      pc.ver({'tur': 'parca'}, no: 5); // 4 hiç gelmiyor
      expect(await son.timeout(const Duration(seconds: 1)), isTrue);
      expect(islenen, [1, 2, 3]);
    },
  );

  testWidgets('çözücü yetişmezse bilet beklenir, takılırsa akış yenilenir', (
    t,
  ) async {
    const kanal = MethodChannel('atolye/uzakmedya');
    final haberci =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var bekleyen = 20;
    haberci.setMockMethodCallHandler(
      kanal,
      (c) async => switch (c.method) {
        'videoAc' => 5,
        'videoKare' || 'videoBekleyen' => bekleyen,
        _ => null,
      },
    );
    addTearDown(() => haberci.setMockMethodCallHandler(kanal, null));
    final pc = _Bilgisayar();
    await t.pumpWidget(
      MaterialApp(
        home: CanliMasaustu(baslik: 'ofis', iste: pc.iste),
      ),
    );
    Future<void> gec(int ms) async {
      for (var i = 0; i < ms ~/ 20; i++) {
        await t.pump(const Duration(milliseconds: 20));
      }
    }

    Map<String, dynamic> video() => {
      'tur': 'video',
      'v': 1,
      'genislik': 88,
      'yukseklik': 50,
      'kareler': [
        [
          true,
          base64Encode([0, 0, 0, 1, 0x65]),
        ],
      ],
    };
    await gec(100);
    pc.ver(video());
    await gec(200);
    expect(pc.biletler, hasLength(11), reason: 'çözücü dolu: bilet dönmez');
    bekleyen = 2;
    await gec(100);
    expect(pc.biletler, hasLength(12));
    expect(pc.kac('akis_baslat'), 1);
    bekleyen = 20;
    pc.ver(video());
    // Süreyi gerçek saat ölçer
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2600)),
    );
    await gec(100);
    expect(pc.kac('akis_baslat'), 2);
    expect(
      pc.cagrilar.lastWhere((c) => c.$1.endsWith('akis_baslat')).$2['video'],
      true,
    );
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('hat koparsa yazılanlar aynı numarayla yeniden gider', (t) async {
    // Köprü gibi: numarası görülen paket yeniden işlenmez
    final islenen = <String>[], numaralar = <int>[];
    var hat = 'acik', son = 0;
    final pc = _Bilgisayar();
    await t.pumpWidget(
      MaterialApp(
        home: CanliMasaustu(
          baslik: 'ofis',
          iste: (op, a) async {
            if (op != 'canli_masaustu_girdi') return pc.iste(op, a);
            final n = a['sira'] as int;
            if (hat == 'kapali') {
              throw KopruHatasi('bağlı değil', ulasmadi: true);
            }
            numaralar.add(n);
            if (n > son) {
              son = n;
              for (final o in (a['olaylar'] as List).cast<List<dynamic>>()) {
                if (o.first == 'yaz') islenen.add(o[1] as String);
              }
            }
            if (hat == 'yanitsiz') {
              throw KopruHatasi('bağlantı koptu', ulasmadi: true);
            }
            return {'sira': n};
          },
        ),
      ),
    );
    Future<void> gec(int ms) async {
      for (var i = 0; i < ms ~/ 20; i++) {
        await t.pump(const Duration(milliseconds: 20));
      }
    }

    await gec(100);
    await t.tap(find.byIcon(Icons.keyboard_outlined).first);
    await gec(400);
    final alan = find.byType(TextField).first;
    String metin() => t.widget<TextField>(alan).controller!.text;
    Future<void> yaz(String h) async {
      await t.enterText(alan, metin() + h);
      await t.pump();
    }

    await yaz('a');
    await gec(60);
    hat = 'yanitsiz'; // köprü aldı, yanıtı yolda kayboldu
    await yaz('b');
    hat = 'kapali';
    await yaz('c');
    await yaz('d');
    await gec(800);
    hat = 'acik';
    await gec(800);
    expect(islenen.join(), 'abcd', reason: 'ne eksik ne iki kez');
    expect(numaralar.toSet().length, lessThan(numaralar.length));

    // Kopma uzun sürdüyse geç kalan girdi işlenmez
    hat = 'kapali';
    await yaz('e');
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5100)),
    );
    await gec(800);
    hat = 'acik';
    await yaz('f');
    await gec(800);
    expect(islenen.join(), 'abcdf');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
