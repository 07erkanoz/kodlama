// Bilgisayarda ilk açılış: seçim, satır satır kurulum, yeniden deneme, giriş
// ve cihaza ad verme. KARE_DIZIN verilirse görüntüleri de yazar.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/masaustu_kurulum.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Kopru extends KopruIstemci {
  _Kopru({this.windows = true}) : super(port: 1, token: 't') {
    durum.value = BaglantiDurumu.bagli;
  }
  final bool windows;
  final istekler = <(String, Map<String, dynamic>)>[];
  final kurulu = <String>{}, girisli = <String>{};
  String ad = 'DESKTOP-7Q2K';
  int dusen = 0;
  bool verildi = false, tsBagli = false;

  List<(String, Map<String, dynamic>)> op(String ad) => [
    for (final x in istekler)
      if (x.$1 == ad) x,
  ];

  @override
  Future<void> kapat() async {}

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> alanlar = const {},
    Duration? sure,
  ]) async {
    istekler.add((op, alanlar));
    switch (op) {
      case 'durum':
        if (dusen-- > 0) throw KopruHatasi('bağlantı koptu');
        return {
          'surum': Calisma.gerekenKopruSurumu,
          'yetenekler': ['kur', 'giris', 'cihaz_adi'],
          'windows': windows,
          'makine': ad,
          'adi_verildi': verildi,
          'ajanlar': [
            for (final a in ['claude', 'codex', 'agy', 'opencode'])
              {
                'ad': a,
                'kurulu': kurulu.contains(a),
                'giris': girisli.contains(a),
              },
            {'ad': 'gemini', 'kurulu': true, 'api': true, 'giris': false},
          ],
        };
      case 'cihaz_adi_yaz':
        ad = alanlar['ad'] as String;
        verildi = true;
        return {'ad': ad, 'verildi': true};
      case 'kur_durum':
        return {'var': false};
      case 'tailscale_durum':
        return {'destek': true, 'windows': true, 'bagli': tsBagli};
    }
    return {};
  }
}

Map<String, dynamic> _is(String k, String durum, [String? neden]) => {
  'tur': 'is',
  'kimlik': k,
  'durum': durum,
  'neden': neden,
};

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];

  // Betiğin önbelleği önceki testin sahte saatine bağlı kalır.
  setUp(rootBundle.clear);

  Future<(Calisma, _Kopru, List<int>)> ac(
    WidgetTester t, {
    Size boyut = const Size(1180, 1000),
    String dil = 'tr',
    bool acik = false,
    bool windows = true,
    double yazi = 1,
    bool ekle = false,
    int dusen = 0,
  }) async {
    await t.runAsync(() async {
      for (final (aile, yol) in [
        ('Roboto', '/usr/share/fonts/TTF/Roboto-Regular.ttf'),
        ('Roboto', '/usr/share/fonts/TTF/Roboto-Medium.ttf'),
        ('Roboto', '/usr/share/fonts/TTF/Roboto-Bold.ttf'),
        ('MaterialIcons', Platform.environment['IKON'] ?? ''),
      ]) {
        final f = File(yol);
        if (!f.existsSync()) continue;
        await (FontLoader(
              aile,
            )..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync()))))
            .load();
      }
    });
    Dil.ayarla(dil);
    addTearDown(() => Dil.ayarla('tr'));
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final k = _Kopru(windows: windows)..dusen = dusen;
    c.istemci = k;
    final bitti = <int>[];
    t.view.physicalSize = boyut;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final tema = acik ? Tema.acik() : Tema.koyu();
    await t.pumpWidget(
      RepaintBoundary(
        key: const Key('kare'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: tema.copyWith(
            textTheme: tema.textTheme.apply(fontFamily: 'Roboto'),
          ),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: yazi,
            maxScaleFactor: yazi,
            child: child!,
          ),
          home: MasaustuKurulum(
            calisma: c,
            bitti: () => bitti.add(1),
            ekle: ekle,
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    return (c, k, bitti);
  }

  Future<void> kare(WidgetTester t, String ad) async {
    if (dizin == null) return;
    await t.runAsync(() async {
      final r = t.renderObject(
        find.byKey(const Key('kare')),
      ) as RenderRepaintBoundary;
      final png = await (await r.toImage(pixelRatio: 1.4))
          .toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  /// "Kur"a basar; betik paketten gerçekten okunur, ekran değişene dek beklenir.
  Future<void> kur(WidgetTester t, [String metin = 'Kur']) async {
    // Yazı tipine göre düğme ekranın altında kalabilir: sayfa kaydırılır.
    await t.ensureVisible(find.text(metin));
    await t.pump();
    await t.tap(find.text(metin));
    for (var i = 0; i < 50; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
      if (find.text(metin).evaluate().isEmpty) return;
    }
    fail('kurulum ekranına geçmedi');
  }

  void kurulumOrtasi(Calisma c) {
    c.kurulum.isle({
      'tur': 'basladi',
      'ajanlar': ['claude', 'codex'],
      'isler': [
        for (final x in [
          'git',
          'gh',
          'node',
          'claude',
          'codex',
          'tailscale',
          'java',
          'flutter',
        ])
          {'kimlik': x, 'durum': 'sirada'},
      ],
    });
    for (final (x, d) in [
      ('git', 'vardi'),
      ('gh', 'tamam'),
      ('node', 'tamam'),
      ('claude', 'tamam'),
      ('codex', 'tamam'),
      ('tailscale', 'tamam'),
      ('java', 'suruyor'),
    ]) {
      c.kurulum.isle(_is(x, d));
    }
  }

  testWidgets('seçilenler tek düğmeyle kurulur, satırlar ayrı izlenir', (
    t,
  ) async {
    final (c, k, bitti) = await ac(t);
    expect(find.text('DESKTOP-7Q2K'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Ofis bilgisayarı');
    await t.tap(find.text('Web sitesi'));
    await t.tap(find.text('Android ve Flutter'));
    await t.pump(const Duration(seconds: 1));
    expect(k.op('cihaz_adi_yaz').single.$2['ad'], 'Ofis bilgisayarı');
    expect(c.makineAdi('yerel'), 'Ofis bilgisayarı');
    await kare(t, 'secim');
    await kur(t);
    final istenen = k.op('kur').single.$2;
    expect(istenen['ajanlar'], ['claude', 'codex']);
    expect(istenen['araclar'], [
      'node',
      'java',
      'flutter',
      'androidstudio',
      'tailscale',
    ]);

    kurulumOrtasi(c);
    k
      ..kurulu.addAll(['claude', 'codex'])
      ..girisli.add('claude');
    await c.yenile();
    await t.pump();
    expect(find.text('Hazır'), findsOneWidget);
    expect(find.text('Giriş yap'), findsNWidgets(2)); // Codex ve Tailscale
    expect(find.text('Zaten vardı'), findsOneWidget);
    expect(find.text('Sırada'), findsOneWidget);
    await kare(t, 'kurulum');

    // Flutter kurulamadı: nedeni yazar, kurulum bitince yalnız o denenir.
    c.kurulum.isle(_is('java', 'tamam'));
    c.kurulum.isle(_is('flutter', 'hata', 'fatal: unable to access'));
    await t.pump();
    expect(find.text('fatal: unable to access'), findsOneWidget);
    await t.tap(find.text('Yeniden dene'));
    await t.pump();
    expect(k.op('kur'), hasLength(1), reason: 'kurulum hâlâ sürüyor');
    c.kurulum.isle({'tur': 'bitti', 'kod': 1});
    await t.pump();
    expect(find.text('Bazıları kurulamadı'), findsOneWidget);
    await kare(t, 'hata');
    await t.tap(find.text('Yeniden dene'));
    await t.pump();
    await t.pump();
    expect(k.op('kur').last.$2['ajanlar'], isEmpty);
    expect(k.op('kur').last.$2['araclar'], ['flutter']);
    expect(find.text('Zaten vardı'), findsOneWidget, reason: 'liste kalır');

    await t.tap(find.text("Atölye'ye başla"));
    expect(bitti, [1]);
    expect(c.ayarlar.kurulumBitti, isTrue);
  });

  testWidgets('Tailscale girişi tarayıcıda açılır', (t) async {
    final acilan = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (m) async {
        if (m.method == 'launch') acilan.add((m.arguments as Map)['url']);
        return true;
      },
    );
    final (c, k, _) = await ac(t);
    await kur(t);
    kurulumOrtasi(c);
    await t.pump();
    await t.tap(find.text('Giriş yap').last);
    await t.pump();
    expect(k.op('kopru_tailscale'), hasLength(1));
    c.sunucuKurulum['']!.isle({'tur': 'url', 'url': 'https://giris.test/a'});
    await c.yenile();
    await c.yenile();
    await t.pump();
    expect(acilan, ['https://giris.test/a'], reason: 'bir kez açılır');
    k.tsBagli = true;
    c.sunucuKurulum['']!.isle({'tur': 'bitti', 'kod': 0});
    await c.yenile();
    await t.pump();
    await t.pump();
    expect(find.text('Bağlı'), findsOneWidget);
  });

  testWidgets('ayarlardan sonradan ekleme: ad sorulmaz, seçim boş başlar', (
    t,
  ) async {
    final (c, k, bitti) = await ac(t, ekle: true);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Şimdi değil'), findsNothing);
    final dugme = find.widgetWithText(FilledButton, 'Kur');
    expect(t.widget<FilledButton>(dugme).onPressed, isNull);
    await t.tap(find.text('Oyun (Godot)'));
    await t.pump();
    await kare(t, 'ekle');
    await kur(t);
    expect(k.op('kur').single.$2['ajanlar'], isEmpty);
    expect(k.op('kur').single.$2['araclar'], ['godot']);
    c.kurulum.isle({'tur': 'bitti', 'kod': 0});
    await t.pump();
    await t.tap(find.text('Tamam'));
    expect(bitti, [1]);
    expect(c.ayarlar.kurulumBitti, isFalse);
  });

  testWidgets('ilk soru yanıtsız kalırsa kurulum atlanmaz', (t) async {
    final (c, _, bitti) = await ac(t, dusen: 2);
    expect(find.text('Kur'), findsNothing);
    expect(find.text('Şimdi değil'), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(find.text('Kur'), findsOneWidget);
    expect(bitti, isEmpty);
    expect(c.ayarlar.kurulumBitti, isFalse);
  });

  testWidgets('Linux yalnız ad sorar', (t) async {
    final (c, k, bitti) = await ac(t, windows: false);
    expect(find.text('Kur'), findsNothing);
    await t.enterText(find.byType(TextField), 'Ev');
    await kare(t, 'linux');
    // Yazar yazmaz ilerlendi: ad yine kaydedilir.
    await t.tap(find.text("Atölye'ye başla"));
    expect(bitti, [1]);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    expect(k.op('cihaz_adi_yaz').single.$2['ad'], 'Ev');
    expect(c.ayarlar.cihazAdi, 'Ev');
  });

  for (final (ad, boyut, dil, acik, yazi) in [
    ('dar', const Size(420, 1900), 'tr', false, 1.0),
    ('orta_en', const Size(900, 1000), 'en', true, 1.0),
    ('buyuk_yazi', const Size(900, 2200), 'en', false, 1.5),
  ]) {
    testWidgets('taşmadan sığar: $ad', (t) async {
      final (c, _, _) = await ac(
        t,
        boyut: boyut,
        dil: dil,
        acik: acik,
        yazi: yazi,
      );
      await kare(t, 'secim_$ad');
      await kur(t, dil == 'tr' ? 'Kur' : 'Install');
      kurulumOrtasi(c);
      c.kurulum.isle(_is('flutter', 'hata', 'fatal: unable to access ' * 9));
      await t.pump();
      await kare(t, 'kurulum_$ad');
      await t.pumpWidget(const SizedBox());
    });
  }

  test('başka cihazdan verilen ad listeye yansır', () async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    c.ayarlar.kopruProfilleri = [
      {'id': 'p1', 'ad': 'DESKTOP-7Q2K', 'makine': 'DESKTOP-7Q2K'},
      {'id': 'p2', 'ad': 'ofis', 'makine': 'eski-ad'},
    ];
    for (final id in ['p1', 'p2']) {
      c.ayarlar.etkinProfil = id;
      c.istemci = _Kopru()
        ..ad = 'Yeni ad'
        ..verildi = true;
      await c.yenile();
    }
    expect(c.makineAdi('p1'), 'Yeni ad');
    expect(c.makineAdi('p2'), 'ofis', reason: 'kullanıcının burada verdiği ad');
    expect(c.ayarlar.cihazAdi, isNull);
  });
}
