// Çalışma alanı ve iş panosu: canlı olaylardan tablo, ekranların iki dilde ve
// her boyutta taşmadan çizilmesi, animasyon seçimi.
//   KARE_DIZIN=/bir/klasor verilirse ekranların görüntüsü de alınır.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/sahne/sahne.dart';
import 'package:atolye/arayuz/sahne/sahne_secimi.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/dil/en.dart';
import 'package:atolye/ekran/calisma_alani.dart';
import 'package:atolye/ekran/is_panosu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/is_durumu.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> oturum(
  String id,
  String baslik,
  String ajan, {
  String? ana,
  String durum = 'calisiyor',
  String cwd = '/p/web-sitesi',
}) => {
  'id': id,
  'baslik': baslik,
  'ajan': ajan,
  'durum': durum,
  'cwd': cwd,
  'model': ajan == 'claude' ? 'opus' : null,
  'ana_oturum': ana,
};

void main() {
  tearDown(() => Dil.ayarla('tr'));
  final dizin = Platform.environment['KARE_DIZIN'];

  Future<Calisma> kur() async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    c.oturumlar = [
      oturum('a', 'Yeni sürüm', 'claude'),
      oturum('b', 'Giriş ekranı', 'agy', ana: 'a'),
      oturum('c', 'Testler', 'codex', ana: 'a@ofis'),
      oturum('d', 'Kira listesi', 'gemini', cwd: '/p/kira'),
      oturum('e', 'Eski iş', 'codex', durum: 'bosta'),
    ];
    return c;
  }

  Map<String, dynamic> arac(String o, String ad, String ozet, [Object? g]) => {
    'ev': 'arac',
    'oturum': o,
    'aid': '$o$ad$ozet',
    'ad': ad,
    'ozet': ozet,
    'girdi': g ?? <String, dynamic>{},
  };

  testWidgets('olaylardan iş tablosu', (t) async {
    final c = await kur();
    final d = IsDurumu(c);
    final m = c.etkinMakine;
    AjanIsi al(String id) => d.tablo.is_('$m/$id')!;
    Future<void> isle(Map<String, dynamic> e) async {
      d.olay(m, e);
      await t.pump(const Duration(milliseconds: 120));
    }

    expect(d.tablo.isler.length, 4, reason: 'boştaki sohbet görünmez');
    expect(d.tablo.sef!.oturum, 'a');
    expect(al('c').ana, al('a').kimlik, reason: 'başka makineden yöneten');

    await isle(arac('b', 'Read', '/p/lib/giris.dart'));
    expect(
      (al('b').eylem, al('b').dosya, al('b').adim),
      ('oku', 'giris.dart', 1),
    );
    expect(al('b').ne, 'giris.dart okuyor');
    await isle(
      arac('b', 'TodoWrite', '', {
        'todos': [
          {'status': 'completed'},
          {'status': 'pending'},
        ],
      }),
    );
    expect(al('b').plan, (1, 2));

    await isle({
      'ev': 'onay',
      'oturum': 'd',
      'rid': 'r1',
      'arac': 'Bash',
      'ozet': 'make',
    });
    expect(al('d').hal, IsHali.bekliyor);
    await isle({'ev': 'onay_kapandi', 'oturum': 'd', 'rid': 'r1'});
    expect(al('d').hal, IsHali.calisiyor);

    await isle(
      arac('a', 'mcp__atolye__oturuma_yaz', '', {
        'oturum': 'b',
        'metin': 'Düğmeyi büyüt',
      }),
    );
    expect(
      (d.tablo.soz!.kime, d.tablo.soz!.metin),
      (al('b').kimlik, 'Düğmeyi büyüt'),
    );

    c.oturumlar = [
      for (final o in c.oturumlar)
        o['id'] == 'b' ? {...o, 'durum': 'bosta'} : o,
    ];
    await isle({'ev': 'metin', 'oturum': 'b', 'metin': 'Oldu.'});
    await isle({'ev': 'bitti', 'oturum': 'b'});
    expect(al('b').hal, IsHali.bitti);
    expect(d.tablo.soz!.metin, 'Oldu.');
    expect(d.tablo.yalniz(al('a').kimlik).isler.length, 3);
    d.dispose();
  });

  test('yeni ekranların bütün metinleri İngilizce tabloda var', () {
    final desen = RegExp(r"tx\(\s*'((?:[^'\\]|\\.)*)'");
    final eksik = <String>{};
    for (final p in [
      'lib/arayuz/is_satiri.dart',
      'lib/ekran/is_panosu.dart',
      'lib/ekran/calisma_alani.dart',
      'lib/model/is_durumu.dart',
      'lib/model/widget_akisi.dart',
      for (final f in Directory('lib/arayuz/sahne').listSync()) f.path,
    ]) {
      for (final m in desen.allMatches(File(p).readAsStringSync())) {
        final k = m[1]!.replaceAll(r"\'", "'");
        if (!ingilizceMetinler.containsKey(k)) eksik.add('$p: $k');
      }
    }
    expect(eksik, isEmpty);
  });

  const boyutlar = {
    'telefon': Size(384, 854),
    'yatay': Size(854, 384),
    'kat': Size(884, 800),
    'tablet': Size(800, 1280),
    'masaustu': Size(1360, 800),
  };

  Future<void> yazilar() async {
    final f = File('/usr/share/fonts/noto/NotoSans-Regular.ttf');
    final i = File(
      '/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (dizin == null || !f.existsSync()) return;
    for (final (ad, d) in [
      ('Noto', f),
      ('monospace', f),
      ('MaterialIcons', i),
    ]) {
      await (FontLoader(ad)
            ..addFont(Future.value(ByteData.sublistView(d.readAsBytesSync()))))
          .load();
    }
  }

  Future<void> cek(WidgetTester t, String ad) async {
    if (dizin == null) return;
    final r = t.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('kare')),
    );
    await t.runAsync(() async {
      final i = await r.toImage();
      final d = await i.toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(d!.buffer.asUint8List());
      i.dispose();
    });
  }

  for (final tur in SahneTuru.values) {
    testWidgets('${tur.name}: ekran her boyutta taşmadan çizilir', (t) async {
      await t.runAsync(yazilar);
      final c = await kur();
      c.ayarlar.sahne = tur.name;
      final d = IsDurumu(c);
      final m = c.etkinMakine;
      d
        ..olay(m, arac('a', 'Read', '/p/plan.md'))
        ..olay(m, arac('b', 'Edit', '/p/lib/giris.dart'))
        ..olay(m, arac('c', 'Bash', 'flutter test'))
        ..olay(m, {
          'ev': 'onay',
          'oturum': 'd',
          'rid': 'r1',
          'arac': 'Bash',
          'ozet': 'git push origin main',
        });
      addTearDown(t.view.reset);
      t.view.devicePixelRatio = 1;
      for (final e in boyutlar.entries) {
        final dil = e.key == 'tablet' || e.key == 'masaustu' ? 'en' : 'tr';
        Dil.ayarla(dil);
        d.olay(m, {'ev': 'dusunce', 'oturum': 'yok'});
        await t.pump(const Duration(milliseconds: 120));
        t.view.physicalSize = e.value;
        await t.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('kare'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(fontFamily: dizin == null ? null : 'Noto'),
              home: CalismaAlani(calisma: c, durum: d),
            ),
          ),
        );
        for (var i = 0; i < 40; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await t.pump(const Duration(milliseconds: 200));
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
              i > 12) {
            break;
          }
        }
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(t.takeException(), isNull);
        expect(find.text(dil == 'en' ? 'Allow' : 'İzin ver'), findsOneWidget);
        await cek(t, 'ekran_${tur.name}_${e.key}');
      }
      await t.pumpWidget(const SizedBox());
      d.dispose();
    });
  }

  testWidgets('seçim: üstteki simgeler ve ayarlar aynı seçimi değiştirir', (
    t,
  ) async {
    await t.runAsync(yazilar);
    final c = await kur();
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(420, 1000);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('kare'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: Brightness.dark,
            fontFamily: dizin == null ? null : 'Noto',
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  SahneSecici(calisma: c),
                  const SizedBox(height: 20),
                  SahneAyari(calisma: c),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(c.ayarlar.sahne, 'agac');
    await t.tap(find.byIcon(Icons.account_tree_outlined));
    await t.pumpAndSettle();
    expect(c.ayarlar.sahne, 'akis');
    await t.tap(find.text('Şehir').last);
    await t.pumpAndSettle();
    expect(c.ayarlar.sahne, 'sehir');
    expect(find.text('Şehir'), findsNWidgets(2));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await t.pumpAndSettle();
    await cek(t, 'ayar');
  });

  testWidgets('iş panosu: bekleyen üstte, yönetenin işleri altında', (t) async {
    await t.runAsync(yazilar);
    final c = await kur();
    final d = IsDurumu(c);
    d.olay(c.etkinMakine, {
      'ev': 'onay',
      'oturum': 'd',
      'rid': 'r1',
      'arac': 'Bash',
      'ozet': 'git push origin main',
    });
    await t.pump(const Duration(milliseconds: 120));
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(384, 760);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('kare'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: dizin == null ? null : 'Noto'),
          home: IsPanosu(calisma: c, durum: d),
        ),
      ),
    );
    expect(find.text('İzin bekleyenler'), findsOneWidget);
    double y(String s) => t.getTopLeft(find.text(s)).dy;
    expect(y('Kira listesi'), lessThan(y('Yeni sürüm')));
    expect(y('Yeni sürüm'), lessThan(y('Giriş ekranı')));
    expect(t.takeException(), isNull);
    await cek(t, 'pano');
    await t.pumpWidget(const SizedBox());
    d.dispose();
  });
}
