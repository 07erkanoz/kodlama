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

    // Çözücü düşerse: akış videosuz yeniden açılır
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
      false,
    );
    for (final g in pc.girdiler) {
      if (!g.isCompleted) g.complete({});
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
    expect(pc.biletler, isEmpty, reason: 'sayfa kapanınca akış durur');
  });
}
