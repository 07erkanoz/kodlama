// Huawei/Honor: arka planda açılamayan köprü ekranda başlatılır; giriş sayfası
// başka tarayıcıda ya da başka telefonda açılabilir.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/huawei_karti.dart';
import 'package:atolye/arayuz/tarayici_secenekleri.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/tarayici.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _huawei = (
  paket: 'com.huawei.browser',
  ad: 'Huawei Browser',
  varsayilan: true,
);
const _firefox = (
  paket: 'org.mozilla.firefox',
  ad: 'Firefox',
  varsayilan: false,
);
const _edge = (paket: 'com.microsoft.emmx', ad: 'Edge', varsayilan: false);
const _chrome = (paket: 'com.android.chrome', ad: 'Chrome', varsayilan: false);

void main() {
  final b = TestWidgetsFlutterBinding.ensureInitialized();
  final dizin = Platform.environment['KARE_DIZIN'];
  final cagrilar = <MethodCall>[];
  void Function(MethodCall)? olunca;
  var marka = 'huawei';
  var tarayicilar = [_huawei, _firefox];

  setUp(() {
    cagrilar.clear();
    olunca = null;
    marka = 'huawei';
    tarayicilar = [_huawei, _firefox];
    SharedPreferences.setMockInitialValues({});
    b.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('atolye/termux'),
      (m) async {
        cagrilar.add(m);
        olunca?.call(m);
        return switch (m.method) {
          'marka' => marka,
          'baslatmaAyari' => 'uygulama',
          'tarayicilar' => [
            for (final t in tarayicilar)
              {'paket': t.paket, 'ad': t.ad, 'varsayilan': t.varsayilan},
          ],
          _ => true,
        };
      },
    );
    b.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('atolye/bildirim'),
      (m) async => null,
    );
  });

  int say(String yontem) => cagrilar.where((m) => m.method == yontem).length;

  group('tarayıcı seçimi', () {
    test('Huawei varsayılansa başka tarayıcı, yoksa sistem', () {
      expect(Tarayici.sec([_huawei, _firefox, _edge], null), _edge.paket);
      expect(Tarayici.sec([_huawei], null), isNull);
      expect(Tarayici.sec([], null), isNull);
    });
    test('başka cihazlarda varsayılana dokunulmaz', () {
      const c = (paket: 'com.android.chrome', ad: 'Chrome', varsayilan: true);
      expect(Tarayici.sec([c, _firefox], null), isNull);
      expect(Tarayici.sec([_chrome, _firefox], null), isNull);
    });
    test('kullanıcının seçtiği öne geçer, silindiyse geçmez', () {
      expect(
        Tarayici.sec([_huawei, _firefox], 'com.huawei.browser'),
        'com.huawei.browser',
      );
      expect(Tarayici.sec([_huawei, _firefox], 'yok'), _firefox.paket);
    });
  });

  group('köprü', () {
    late HttpServer? sunucu;
    late int port;
    setUp(() async {
      HttpOverrides.global = null;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      sunucu = null;
      final s = await ServerSocket.bind('127.0.0.1', 0);
      port = s.port;
      await s.close();
      b.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    tearDown(() async {
      debugDefaultTargetPlatformOverride = null;
      await sunucu?.close(force: true);
    });

    Future<void> kopruAc() async {
      sunucu = await HttpServer.bind('127.0.0.1', port);
      sunucu!.listen((i) {
        i.response.write('atolye');
        i.response.close();
      });
    }

    Future<Calisma> kur() async {
      final c = Calisma(await Ayarlar.yukle());
      c.ayarlar.port = port;
      return c;
    }

    test(
      'Huawei engellerse Termux bir kez kendiliğinden ekrana gelir',
      () async {
        olunca = (m) {
          if (m.method == 'ac') kopruAc();
        };
        final c = await kur();
        await c.baslat();
        for (
          var i = 0;
          i < 60 && (say('ac') == 0 || c.kopruBaslatiliyor);
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        expect(say('ac'), 1);
        expect(c.kopruUyanmadi, isFalse);
        // arka planda bir kez, Termux ekrandayken bir kez, bir de geri dönüş
        expect(say('calistir'), greaterThanOrEqualTo(3));
        c.dispose();
      },
    );

    test('başka marka: kendiliğinden geçilmez, kart çıkar', () async {
      marka = '';
      final c = await kur();
      await c.baslat();
      for (var i = 0; i < 70 && !c.kopruUyanmadi; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      expect(c.kopruUyanmadi, isTrue);
      expect(say('ac'), 0);
      c.dispose();
    });
  });

  Future<void> yaziTipi(WidgetTester t) async => t.runAsync(() async {
    final y =
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    for (final (aile, adlar) in const [
      ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']),
      ('MaterialIcons', ['MaterialIcons-Regular.otf']),
    ]) {
      final l = FontLoader(aile);
      for (final ad in adlar) {
        l.addFont(
          Future.value(ByteData.sublistView(File('$y/$ad').readAsBytesSync())),
        );
      }
      await l.load();
    }
  });

  Future<void> kare(WidgetTester t, String ad) async {
    if (dizin == null) return;
    await t.runAsync(() async {
      final r = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('kare')),
      );
      final img = await r.toImage(pixelRatio: 1.5);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  testWidgets('yalnız Huawei tarayıcısı varken Edge ya da Opera kurdurulur', (
    t,
  ) async {
    if (dizin != null) await yaziTipi(t);
    tarayicilar = [_huawei];
    t.view.physicalSize = const Size(360, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final gezgin = GlobalKey<NavigatorState>();
    Tarayici.kurdur = (a) =>
        TarayiciKurPenceresi.goster(gezgin.currentState, a);
    addTearDown(() => Tarayici.kurdur = null);
    await t.pumpWidget(
      RepaintBoundary(
        key: const Key('kare'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: gezgin,
          theme: ThemeData(fontFamily: 'Roboto'),
          home: const Scaffold(),
        ),
      ),
    );
    final adres = Uri.parse('https://ornek.test/oauth');
    expect(await Tarayici.ac(adres), isTrue);
    await t.pumpAndSettle();
    expect(say('adresAc'), 0);
    await kare(t, 'huawei_kur');
    await t.tap(find.text('Opera kur'));
    await t.pump();
    expect(
      cagrilar.lastWhere((m) => m.method == 'magazadaAc').arguments['paket'],
      'com.opera.browser',
    );
    // kurmadan dönüldü: pencere durur; kurulunca giriş orada açılır
    void don() {
      for (final s in const [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
    }

    don();
    await t.pumpAndSettle();
    expect(find.byType(TarayiciKurPenceresi), findsOneWidget);
    tarayicilar = [
      _huawei,
      (paket: 'com.opera.browser', ad: 'Opera', varsayilan: false),
    ];
    don();
    await t.pumpAndSettle();
    expect(find.byType(TarayiciKurPenceresi), findsNothing);
    final m = cagrilar.lastWhere((m) => m.method == 'adresAc').arguments;
    expect((m['paket'], m['adres']), ('com.opera.browser', '$adres'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('giriş bitince üstündeki karekodla birlikte kapanır', (t) async {
    late BuildContext sayfa, pencere;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            sayfa = c;
            return const Scaffold();
          },
        ),
      ),
    );
    Object? sonuc;
    showDialog<Object>(
      context: sayfa,
      builder: (c) {
        pencere = c;
        return const AlertDialog(title: Text('giris'));
      },
    ).then((s) => sonuc = s);
    await t.pumpAndSettle();
    baskaTelefondaAc(pencere, Uri.parse('https://ornek.test/a'));
    await t.pumpAndSettle();
    expect(find.byType(Karekod), findsOneWidget);
    girisPenceresiniKapat(pencere, true);
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(sonuc, true);

    // Kullanıcı tam o sırada kapattı: alttaki sayfa yerinde kalır.
    Navigator.of(sayfa).push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(key: Key('alt'))),
    );
    await t.pumpAndSettle();
    showDialog<Object>(
      context: t.element(find.byKey(const Key('alt'))),
      builder: (c) {
        pencere = c;
        return const AlertDialog(title: Text('giris'));
      },
    );
    await t.pumpAndSettle();
    Navigator.pop(pencere);
    await t.pump(const Duration(milliseconds: 20));
    expect(pencere.mounted, isTrue);
    girisPenceresiniKapat(pencere);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('alt')), findsOneWidget);
  });

  for (final (dil, en, yazi) in [('tr', 360.0, 1.0), ('en', 320.0, 1.5)]) {
    testWidgets('$dil: kart, ayar ve karekod ekrana sığar', (t) async {
      if (dizin != null) await yaziTipi(t);
      Dil.ayarla(dil);
      addTearDown(() => Dil.ayarla('tr'));
      t.view.physicalSize = Size(en, dizin == null ? 3200 : 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = Calisma(await Ayarlar.yukle())..cihazMarkasi = 'huawei';
      await t.pumpWidget(
        RepaintBoundary(
          key: const Key('kare'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'Roboto'),
            builder: (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: yazi,
              maxScaleFactor: yazi,
              child: child!,
            ),
            home: Scaffold(
              body: SafeArea(
                child: ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    KopruUyanmadiKarti(calisma: c),
                    const SizedBox(height: 20),
                    const BaslatmaAyari(marka: 'huawei'),
                    const SizedBox(height: 20),
                    TarayiciSecenekleri(
                      adres: Uri.parse(
                        'https://ornek.test/oauth/authorize?a=${'x' * 500}',
                      ),
                      kodGerek: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await kare(t, 'huawei_kart_$dil');
      await t.ensureVisible(find.text(tx('Başka telefon')));
      await t.tap(find.text(tx('Başka telefon')));
      await t.pumpAndSettle();
      expect(find.byType(Karekod), findsOneWidget);
      await kare(t, 'huawei_kod_$dil');
      await t.tap(find.text(tx('Kapat')));
      await t.pumpAndSettle();
      // seçilen tarayıcı hatırlanır ve hemen açılır
      await t.ensureVisible(find.text(tx('Başka tarayıcı')));
      await t.tap(find.text(tx('Başka tarayıcı')));
      await t.pumpAndSettle();
      await t.tap(find.text('Huawei Browser'));
      await t.pumpAndSettle();
      expect(await Tarayici.secili(), 'com.huawei.browser');
      expect(
        cagrilar.lastWhere((m) => m.method == 'adresAc').arguments['paket'],
        'com.huawei.browser',
      );
      expect(t.takeException(), isNull);
      c.dispose();
      await t.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
