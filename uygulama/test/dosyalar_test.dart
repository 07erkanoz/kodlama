import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/dosyalar.dart';
import 'package:atolye/ekran/dosyalar_parcalari.dart';
import 'package:atolye/model/aktarim.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Dosyalar sayfası sahte bir bilgisayarla. ATOLYE_KARE=klasör verilirse
/// ekranların resmi oraya yazılır.
final _kareler = Platform.environment['ATOLYE_KARE'];

/// Gerçek yazı tipi: testlerinki çok geniş, sığan yazı taşar.
final _yazilar =
    '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';

int get _simdi => DateTime.now().millisecondsSinceEpoch ~/ 1000;

class _Bilgisayar {
  final istekler = <(String, Map<String, dynamic>)>[];
  Object? hata;

  static Map _d(String ad, num mb, int sn) => {
    'ad': ad,
    'klasor': false,
    'boyut': (mb * 1048576).round(),
    'zaman': _simdi - sn,
  };
  static Map _k(String ad, int sayi, int sn) => {
    'ad': ad,
    'klasor': true,
    'boyut': 0,
    'sayi': sayi,
    'zaman': _simdi - sn,
  };
  static const g = 86400;

  final klasorler = <String, List<Map>>{
    '/home/u/İndirilenler': [
      _k('Faturalar', 18, g + 60),
      _k('Tatil fotoğrafları', 64, 17 * g),
      _d('Gün batımı.jpg', 4.1, 300),
      _d('Teklif 2026.pdf', .8, 2400),
      _d('Yayla yürüyüşü.mp4', 212, 7300),
      _d('Aylık giderler.xlsx', .094, 10900),
      _d('Yazı tipleri.zip', 38, g + 60),
      _d('Göl kenarı.jpg', 3.6, g + 90),
      _d('Notlar.txt', .002, 2 * g + 60),
    ],
    '/home/u/Resimler/Tatil fotoğrafları': [
      for (final (i, ad) in [
        'Gün batımı.jpg',
        'Yayla.jpg',
        'Sahil.jpg',
        'Gece.jpg',
        'Göl kenarı.jpg',
        'Bahar.jpg',
        'Köy yolu.mp4',
        'Dağ evi.jpg',
        'Akşam.jpg',
      ].indexed)
        _d(ad, 3.8, 100 * i),
    ],
  };

  Future<Map<String, dynamic>> iste(String op, Map<String, dynamic> a) async {
    istekler.add((op, a));
    if (hata case final h?) throw h;
    switch (op) {
      case 'dosyalar_yerler':
        return {
          'ev': '/home/u',
          'indirilenler': '/home/u/İndirilenler',
          'yerler': [
            for (final (t, ad, y) in [
              ('ev', 'Ev', '/home/u'),
              ('indirilenler', 'İndirilenler', '/home/u/İndirilenler'),
              ('masaustu', 'Masaüstü', '/home/u/Masaüstü'),
              ('belgeler', 'Belgeler', '/home/u/Belgeler'),
              ('resimler', 'Resimler', '/home/u/Resimler'),
              ('projeler', 'Projeler', '/home/u/Projeler'),
              ('cop', 'Çöp kutusu', ''),
            ])
              {'tur': t, 'ad': ad, 'yol': y},
          ],
          'diskler': [
            {'tur': 'sistem', 'ad': 'Sistem', 'yol': '/', 'bos': 84 << 30},
            {
              'tur': 'usb',
              'ad': 'USB bellek',
              'yol': '/run/media/u/USB bellek',
              'bos': 21 << 30,
            },
          ],
        };
      case 'dosyalar_listele':
        final l = klasorler[a['yol']] ?? const [];
        return {'yol': a['yol'], 'ogeler': l, 'toplam': l.length};
      case 'dosyalar_ara':
        return {
          'ogeler': [
            {
              ..._d('Teklif 2026.pdf', .8, 60),
              'yol': '/home/u/Belgeler/Teklif 2026.pdf',
            },
          ],
          'eksik': false,
        };
      case 'dosyalar_sil':
        klasorler.values.first.removeWhere(
          (d) => (a['yollar'] as List).any((y) => '$y'.endsWith('/${d['ad']}')),
        );
        return {
          'cop': ['k1'],
        };
      case 'dosyalar_cop':
        return {
          'ogeler': [
            {
              ..._d('Eski.pdf', 1, 60),
              'kimlik': 'k1',
              'asil': '/home/u/Belgeler/Eski.pdf',
              'dosya': '/x/Eski.pdf',
            },
          ],
          'toplam': 1,
        };
      case 'dosyalar_is':
        return {
          'bitti': true,
          'yollar': a['yollar'],
          'toplam': 0,
          'yapilan': 0,
        };
      case 'dosyalar_klasor':
        klasorler.values.first.insert(0, _k('${a['ad']}', 0, 1));
        return {'yol': '${a['yol']}/${a['ad']}'};
    }
    return {};
  }
}

/// Düğme yazıları da gerçek yazı tipiyle: testin varsayılanı kutu çizer.
ThemeData _yazili(ThemeData t) => t.copyWith(
  filledButtonTheme: FilledButtonThemeData(
    style: t.filledButtonTheme.style!.copyWith(
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w600),
      ),
    ),
  ),
);

void main() {
  late _Bilgisayar pc;
  late Calisma c;

  Future<void> yazilar(WidgetTester t) => t.runAsync(() async {
    Future<void> font(String aile, List<String> yollar) async {
      final l = FontLoader(aile);
      for (final y in yollar.where((y) => File(y).existsSync())) {
        l.addFont(
          Future.value(ByteData.sublistView(File(y).readAsBytesSync())),
        );
      }
      await l.load();
    }

    await font('Roboto', [
      for (final x in ['Regular', 'Medium', 'Bold']) '$_yazilar/Roboto-$x.ttf',
    ]);
    await font('MaterialIcons', ['$_yazilar/MaterialIcons-Regular.otf']);
  });

  Future<void> ac(
    WidgetTester t,
    Size boy, {
    bool acik = false,
    bool aktarim = false,
    Map<String, Object> ayar = const {},
  }) async {
    await yazilar(t);
    SharedPreferences.setMockInitialValues({
      'kopruProfilleri':
          '[{"id":"p","ad":"ofis","sunucu":"ofis","port":1,"token":"t"}]',
      'etkinProfil': 'p',
      ...ayar,
    });
    pc = _Bilgisayar();
    c = Calisma(await Ayarlar.yukle());
    addTearDown(() => c.dispose());
    c.aktarimlar.yalnizListe = true;
    if (aktarim) {
      for (final (ad, mb, oran, gonder) in [
        ('Drone çekimi.mp4', 920, .64, false),
        ('Ekran kaydı.mp4', 300, .22, true),
      ]) {
        final a = Aktarim(
          id: ad,
          makine: 'p',
          makineAdi: 'ofis',
          gonder: gonder,
          ad: ad,
          hedef: '',
          dosyalar: [AktarimDosyasi(kaynak: '', ad: ad, boyut: mb << 20)],
        );
        final d = a.dosyalar.single, an = DateTime.now();
        final son = (d.boyut! * oran).ceil();
        d.yapilan = son - (8.2 * 5 * 1048576).round();
        if (!gonder) a.izle(an.subtract(const Duration(seconds: 5)));
        d.yapilan = son;
        a.izle(an);
        c.aktarimlar.liste.add(a);
      }
    }
    final resimler = <int, ui.Image>{};
    if (_kareler != null) {
      for (var i = 0; i < 6; i++) {
        final k = ui.PictureRecorder();
        _Manzara(i).paint(Canvas(k), const Size(360, 300));
        resimler[i] = k.endRecording().toImageSync(360, 300);
      }
    }
    var sira = 0;
    final hangi = <String, int>{};
    DosyaKaresi.deneme = (o) => resimler.isEmpty
        ? null
        : _Hazir(resimler[(hangi[o.ad] ??= sira++) % 6]!);
    addTearDown(() => DosyaKaresi.deneme = null);
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = boy * 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('kare'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _yazili(acik ? Tema.acik() : Tema.koyu()),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      DosyalarSayfasi(calisma: c, makine: 'p', iste: pc.iste),
                ),
              ),
              child: const Text('aç'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('aç'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 100));
  }

  Future<void> kare(WidgetTester t, String ad) async {
    if (_kareler == null) return;
    await t.runAsync(() async {
      final img = await (t.renderObject(
        find.byKey(const ValueKey('kare')),
      ) as RenderRepaintBoundary).toImage(pixelRatio: 2);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$_kareler/$ad.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> bitir(WidgetTester t) async {
    await t.pump(const Duration(seconds: 13));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  DosyalarSayfasiState durum(WidgetTester t) =>
      t.state(find.byType(DosyalarSayfasi));

  tearDown(() {
    Dil.ayarla('tr');
    DosyalarSayfasiState.unut();
  });

  testWidgets('telefon: liste, yerler, süren aktarım', (t) async {
    debugDisableShadows = _kareler == null;
    await ac(t, const Size(411, 929), aktarim: true);
    expect(find.text('18 öge · dün'), findsOneWidget);
    expect(find.text('4,1 MB · 5 dk'), findsOneWidget);
    expect(find.text('Buraya gönder'), findsOneWidget);
    expect(
      find.textContaining('Telefona iniyor · %64 · 8,2 MB/sn · '),
      findsOneWidget,
    );
    expect(find.textContaining('ve 1 aktarım daha'), findsOneWidget);
    await kare(t, 'telefon');
    await bitir(t);
    debugDisableShadows = true;
  });

  testWidgets('açık Fold: ızgara, seçim, panel', (t) async {
    debugDisableShadows = _kareler == null;
    await ac(
      t,
      const Size(832, 719),
      aktarim: true,
      ayar: {'dosyaIzgara': true},
    );
    await t.tap(find.text('Resimler'));
    await t.pump();
    pc.klasorler['/home/u/Resimler'] = [
      _Bilgisayar._k('Tatil fotoğrafları', 9, 60),
    ];
    await t.tap(find.text('Resimler').first);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Tatil fotoğrafları'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.longPress(find.text('Yayla.jpg'));
    await t.pump();
    await t.tap(find.text('Sahil.jpg'));
    await t.tap(find.text('Göl kenarı.jpg'));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('3 seçildi'), findsOneWidget);
    expect(find.text('11,4 MB'), findsOneWidget);
    expect(find.text('84 GB boş'), findsOneWidget);
    expect(find.text('Telefona al'), findsOneWidget);
    await kare(t, 'fold');
    await bitir(t);
    debugDisableShadows = true;
  });

  testWidgets('silinen geri alınır, taşınan hedefte bırakılır', (t) async {
    await ac(t, const Size(411, 929));
    await t.longPress(find.text('Notlar.txt'));
    await t.pump();
    await t.tap(find.text('Sil'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Notlar.txt'), findsNothing);
    await t.tap(find.text('Geri al'));
    await t.pump();
    expect(pc.istekler.map((x) => x.$1), contains('dosyalar_cop_geri'));

    await t.longPress(find.text('Göl kenarı.jpg'));
    await t.pump();
    await t.tap(find.text('Taşı'));
    await t.pump();
    await t.tap(find.text('Belgeler'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Buraya taşı'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    final is_ = pc.istekler.lastWhere((x) => x.$1 == 'dosyalar_is').$2;
    expect(is_['tur'], 'tasi');
    expect(is_['hedef'], '/home/u/Belgeler');
    expect(is_['yollar'], ['/home/u/İndirilenler/Göl kenarı.jpg']);
    await bitir(t);
  });

  testWidgets('geri: seçim, klasör, sonra çıkış', (t) async {
    await ac(t, const Size(411, 929));
    await t.tap(find.text('Faturalar'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Bu klasör boş.'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.longPress(find.text('Faturalar'));
    await t.pump();
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.text('1 seçildi'), findsNothing);
    expect(durum(t).mounted, isTrue);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(DosyalarSayfasi), findsNothing);
    await bitir(t);
  });

  testWidgets('çöp kutusu, arama ve kopuk bağlantı', (t) async {
    await ac(t, const Size(411, 929));
    await t.tap(find.byIcon(Icons.search));
    await t.pump();
    await t.enterText(find.byType(TextField), 'teklif');
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(find.text('Ev/Belgeler'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pump();
    await t.dragUntilVisible(
      find.text('Çöp kutusu'),
      find.byType(ListView).first,
      const Offset(-120, 0),
    );
    await t.tap(find.text('Çöp kutusu'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Eski.pdf'));
    await t.pump();
    expect(find.text('Kalıcı sil'), findsOneWidget);
    await t.tap(find.text('Kalıcı sil'));
    await t.pump(const Duration(milliseconds: 400));
    expect(
      pc.istekler.any((x) => x.$1 == 'dosyalar_cop_sil'),
      isFalse,
      reason: 'önce sorulur',
    );
    await t.tap(find.widgetWithText(FilledButton, 'Kalıcı sil'));
    await t.pump(const Duration(milliseconds: 400));
    expect(pc.istekler.any((x) => x.$1 == 'dosyalar_cop_sil'), isTrue);
    pc.hata = KopruHatasi('bağlı değil', ulasmadi: true);
    await t.dragUntilVisible(
      find.text('Masaüstü'),
      find.byType(ListView).first,
      const Offset(120, 0),
    );
    await t.tap(find.text('Masaüstü'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Yeniden dene'), findsOneWidget);
    await bitir(t);
  });

  // Taşma olursa test düşer: her ekran, iki dil, iki tema, büyük yazı.
  for (final (ad, boy) in [
    ('kapalı Fold', const Size(344, 820)),
    ('telefon', const Size(360, 740)),
    ('açık Fold', const Size(717, 840)),
    ('tablet', const Size(1280, 800)),
    ('bilgisayar', const Size(1900, 1000)),
  ]) {
    testWidgets('İngilizce ve açık tema: $ad', (t) async {
      Dil.ayarla('en');
      debugDisableShadows = _kareler == null;
      await ac(t, boy, acik: true, aktarim: true);
      expect(find.text('Send here'), findsOneWidget);
      await kare(t, 'en ${boy.width.toInt()}');
      t.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.longPress(find.text('Göl kenarı.jpg'));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('1 selected'), findsOneWidget);
      await kare(t, 'en secim ${boy.width.toInt()}');
      await bitir(t);
      debugDisableShadows = true;
    });
  }
}

class _Hazir extends ImageProvider<_Hazir> {
  const _Hazir(this.resim);
  final ui.Image resim;
  @override
  Future<_Hazir> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);
  @override
  ImageStreamCompleter loadImage(_Hazir key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: resim.clone())),
      );
}

/// Küçük resim yerine çizilen manzara (tasarım taslağındaki gibi).
class _Manzara {
  _Manzara(this.n);
  final int n;
  static const gok = [
    [Color(0xFFFFB56B), Color(0xFF7A4A8C)],
    [Color(0xFF9AD5F5), Color(0xFF3D7FC1)],
    [Color(0xFFFCE3B4), Color(0xFFE9876B)],
    [Color(0xFF2B3A67), Color(0xFF0E1430)],
    [Color(0xFFD6F0E0), Color(0xFF69B7A8)],
    [Color(0xFFF7C9D4), Color(0xFF8E7CC3)],
  ];
  static const yer = [
    [Color(0xFF56345F), Color(0xFF2E1C3B)],
    [Color(0xFF4F8F5B), Color(0xFF23573A)],
    [Color(0xFFB25A4C), Color(0xFF6B2F35)],
    [Color(0xFF1D2A52), Color(0xFF0A1026)],
    [Color(0xFF3B8474), Color(0xFF1B4F49)],
    [Color(0xFF6B5A9E), Color(0xFF3C3166)],
  ];
  void paint(Canvas c, Size s) {
    final z = math.Random(n * 7 + 3);
    c.drawRect(
      Offset.zero & s,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, s.height * .75),
          Offset.zero,
          gok[n],
        ),
    );
    c.drawCircle(
      Offset(s.width * (.2 + z.nextDouble() * .6), s.height * .3),
      s.shortestSide * .09,
      Paint()..color = const Color(0xFFFFF4D6),
    );
    for (var k = 0; k < 2; k++) {
      final p = Path()..moveTo(0, s.height);
      final f = z.nextDouble() * 6, y = s.height * (.55 + k * .18);
      for (var x = 0.0; x <= s.width + 2; x += 2) {
        final a = x / s.width;
        p.lineTo(x, y + math.sin(a * (4 + k * 2) + f) * s.height * .09);
      }
      p
        ..lineTo(s.width, s.height)
        ..close();
      c.drawPath(p, Paint()..color = yer[n][k]);
    }
  }
}
