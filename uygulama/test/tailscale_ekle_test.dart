import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/cihaz_adi.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/kurulum_ekrani.dart';
import 'package:atolye/ekran/tailscale_ekle.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:atolye/servis/tailnet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _makineler = [
  {
    'ad': 'deniz-ofis',
    'adres': 'deniz-ofis.tail1.ts.net',
    'cevrimici': true,
    'kopru': true,
  },
  {
    'ad': 'ev-bilgisayari',
    'adres': 'ev-bilgisayari.tail1.ts.net',
    'cevrimici': true,
    'kopru': false,
  },
  {'ad': 'laptop', 'adres': 'laptop.tail1.ts.net', 'cevrimici': false},
];

class _Calisma extends Calisma {
  _Calisma(super.ayarlar);
  List<Map<String, dynamic>>? makineler;
  Object? eklemeHatasi, cikisHatasi;
  String? eklenen;
  Completer<void>? bekle;
  Map<String, dynamic>? ic;
  final istenen = <String>[];

  @override
  Future<Map<String, dynamic>?> tsIc([String op = 'durum']) async {
    istenen.add(op);
    if (op == 'gir') ic = {...ic!, 'suruyor': true, 'yuzde': 40};
    if (op == 'cik') {
      if (cikisHatasi case final h?) throw h;
      ic = {'kurulu': true, 'bagli': false};
    }
    return ic;
  }

  @override
  Future<List<Map<String, dynamic>>> tailscaleMakineleri() async =>
      makineler ?? (throw KopruHatasi('Bu makinede Tailscale yok'));

  @override
  Future<void> tailscaleProfilEkle(
    String adres, {
    int port = 8765,
    bool Function()? vazgecildi,
  }) async {
    await bekle?.future;
    if (vazgecildi!()) return;
    eklenen = adres;
    if (eklemeHatasi case final h?) throw h;
  }
}

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];
  final durum = Tailnet.durum, agdaVar = Tailnet.agdaVar, yol = Tailnet.yol;
  tearDown(() {
    Tailnet.durum = durum;
    Tailnet.agdaVar = agdaVar;
    Tailnet.yol = yol;
    Dil.ayarla('tr');
  });

  test('yazılan ad tamamlanır', () {
    const a = 'tail123.ts.net';
    expect(Tailnet.tamamla(' Ofis ', a), 'ofis.$a');
    expect(Tailnet.tamamla('Galaxy Tab', a), 'galaxy-tab.$a');
    expect(Tailnet.tamamla('ofis.tail9.ts.net.', a), 'ofis.tail9.ts.net');
    expect(Tailnet.tamamla('http://ofis:8765/x', a), 'ofis.$a');
    expect(Tailnet.tamamla('100.100.1.2', a), '100.100.1.2');
    expect(Tailnet.tamamla('ofis', null), 'ofis');
    expect(Tailnet.tamamla('  ', a), '');
    expect(Tailnet.alan('ofis.$a'), a);
    expect(Tailnet.alan('ofis.local'), isNull);
    expect(Tailnet.tailscaleIp('100.127.0.1'), isTrue);
    expect(Tailnet.tailscaleIp('100.128.0.1'), isFalse);
    expect(Tailnet.tailscaleIp('ofis'), isFalse);
  });

  test('ad sunucusunun yanıtı çözülür, bozuğu çökertmez', () {
    final soru = [1, 65, 0, 0, 12, 0, 1];
    final d = Uint8List.fromList([
      0, 7, 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0, ...soru, //
      0xc0, 12, 0, 12, 0, 1, 0, 0, 0, 5, 0, 10, //
      3, ...'Tab'.codeUnits, 2, ...'ts'.codeUnits, 0xc0, 12, 0,
    ]);
    expect(Tailnet.yanitiCoz(d, 19), (kod: 0, ad: 'tab.ts.a', ip: null));
    expect(Tailnet.yanitiCoz(d.sublist(0, 30), 19), (
      kod: 0,
      ad: null,
      ip: null,
    ));
    d[31] = 0xc0; // kendine dönen ad
    d[32] = 31;
    expect(Tailnet.yanitiCoz(d, 19).ad, isNull);
  });

  test('bağlanamayınca neden söylenir', () async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    Future<String> dene() async {
      try {
        await c.tailscaleProfilEkle('ofis.tail0.ts.net', port: 1);
      } catch (e) {
        return '$e';
      }
      return '';
    }

    Tailnet.yol = (a) async => '127.0.0.1';
    Tailnet.durum = () async => (ip: null, ad: null);
    expect(await dene(), contains("Tailscale'e girilmemiş"));
    Tailnet.durum = () async => (ip: '100.99.1.2', ad: 'tab.tail1.ts.net');
    Tailnet.agdaVar = (_) async => false;
    expect(await dene(), contains('ayrı Tailscale hesabıyla'));
    expect(await dene(), contains('tab.tail1.ts.net'));
  });

  test('gerçek Tailscale: bu cihazın adı ve ağdaki adlar', () async {
    final d = await Tailnet.durum();
    if (d.ad == null) return markTestSkipped('bu makinede Tailscale yok');
    expect(d.ad, endsWith('.ts.net'));
    expect(await Tailnet.adi(d.ip!), d.ad);
    expect(await Tailnet.agdaVar(d.ad!), isTrue);
    final yok = 'boyle-bir-makine-yok.${Tailnet.alan(d.ad)}';
    expect(await Tailnet.agdaVar(yok), isFalse);
    expect(await Tailnet.yol(d.ip!), d.ad);
    expect(await Tailnet.yol(yok), yok);
  });

  Future<_Calisma> ac(
    WidgetTester t, {
    List<Map<String, dynamic>>? makineler,
    Map<String, dynamic>? ic,
    Size boyut = const Size(884, 800),
    double yazi = 1,
    bool bekleme = true,
  }) async {
    await t.runAsync(() async {
      final y =
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
      for (final (aile, ad) in const [
        ('Roboto', 'Roboto-Regular.ttf'),
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
      ]) {
        final b = ByteData.sublistView(File('$y/$ad').readAsBytesSync());
        await (FontLoader(aile)..addFont(Future.value(b))).load();
      }
    });
    SharedPreferences.setMockInitialValues({});
    final c = _Calisma(await Ayarlar.yukle())
      ..makineler = makineler
      ..ic = ic;
    t.view.physicalSize = boyut;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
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
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => TailscaleEklePenceresi(calisma: c),
                ),
                child: const Text('AÇ'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('AÇ'));
    await (bekleme
        ? t.pumpAndSettle()
        : t.pump(const Duration(milliseconds: 500)));
    return c;
  }

  Future<void> resim(WidgetTester t, String ad) async {
    if (dizin == null) return;
    await t.runAsync(() async {
      final s = t.renderObject(
        find.byKey(const Key('kare')),
      ) as RenderRepaintBoundary;
      final p = await (await s.toImage()).toByteData(
        format: ui.ImageByteFormat.png,
      );
      File('$dizin/$ad.png').writeAsBytesSync(p!.buffer.asUint8List());
    });
  }

  testWidgets('tek düğme: girilince liste gelir, dokununca bağlanır', (
    t,
  ) async {
    final acilan = <Object?>[];
    const kanal = MethodChannel('plugins.flutter.io/url_launcher');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('atolye/termux'),
      (m) async => null,
    );
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanal, (m) async {
      if (m.method == 'launch') acilan.add((m.arguments as Map)['url']);
      return true;
    });
    Tailnet.durum = () async => (ip: null, ad: null);
    final c = await ac(t, ic: {'kurulu': false, 'bagli': false});
    expect(find.byType(TextField), findsNothing);
    await resim(t, 'ts_1_gir');
    await t.tap(find.text("Tailscale'e gir"));
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(c.istenen, contains('gir'));
    expect(find.text('Hazırlanıyor… %40'), findsOneWidget);
    c.ic = {
      'kurulu': true,
      'bagli': false,
      'suruyor': true,
      'url': 'https://login.tailscale.com/a/x',
    };
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(acilan, ['https://login.tailscale.com/a/x']); // bir kez açılır
    await resim(t, 'ts_2_tarayici');
    c.ic = {'kurulu': true, 'bagli': true, 'suruyor': false};
    c.makineler = _makineler;
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('Atölye açık'), findsOneWidget);
    expect(find.textContaining('.ts.net'), findsNothing); // uzun ad yok
    await resim(t, 'ts_3_liste');
    await t.tap(find.text('deniz-ofis'));
    await t.pumpAndSettle();
    expect(c.eklenen, 'deniz-ofis.tail1.ts.net');
    expect(find.byType(AlertDialog), findsNothing);
    expect(c.istenen, isNot(contains('iptal')));
  });

  testWidgets(
    'listeyi başka makine verse de bu cihaz ağda değilse giriş sorulur',
    (t) async {
      Tailnet.durum = () async => (ip: null, ad: null);
      await ac(t, makineler: _makineler, ic: {'kurulu': true, 'bagli': false});
      expect(find.text("Tailscale'e gir"), findsOneWidget);
      expect(find.text('deniz-ofis'), findsNothing);
      // Tailscale uygulaması bağlıysa giriş gerekmez
      await t.tap(find.text('Vazgeç'));
      await t.pumpAndSettle();
      Tailnet.durum = () async => (ip: '100.99.1.2', ad: 'tab.tail1.ts.net');
      await t.tap(find.text('AÇ'));
      await t.pumpAndSettle();
      expect(find.text('deniz-ofis'), findsOneWidget);
      expect(find.text("Tailscale'e gir"), findsNothing);
    },
  );

  testWidgets('yanlış hesapla girildiyse başka hesapla girilir', (t) async {
    Tailnet.durum = () async => (ip: null, ad: null);
    final c = await ac(
      t,
      makineler: [],
      ic: {'kurulu': true, 'bagli': true, 'suruyor': false},
    );
    expect(find.textContaining('başka bilgisayar yok'), findsOneWidget);
    // çıkılamazsa söylenir, yeniden giriş açılmaz
    c.cikisHatasi = KopruHatasi('çıkılamadı');
    await t.tap(find.text('Başka hesapla gir'));
    await t.pumpAndSettle();
    expect(find.text('çıkılamadı'), findsOneWidget);
    expect(c.istenen, isNot(contains('gir')));
    c.cikisHatasi = null;
    c.istenen.clear();
    await t.tap(find.text('Başka hesapla gir'));
    await t.pump();
    await t.pump();
    expect(c.istenen.where((x) => x != 'durum'), ['cik', 'gir']);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await t.tap(find.text('Vazgeç'));
    await t.pumpAndSettle();
  });

  testWidgets('girişten vazgeçilir; hata yazılır, yeniden denenir', (t) async {
    Tailnet.durum = () async => (ip: null, ad: null);
    final c = await ac(t, ic: {'kurulu': true, 'bagli': false});
    await t.tap(find.text("Tailscale'e gir"));
    await t.pump();
    c.ic = {'kurulu': true, 'bagli': false, 'suruyor': false, 'hata': 'ağ yok'};
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('ağ yok'), findsOneWidget);
    await t.tap(find.text("Tailscale'e gir"));
    await t.pump();
    await t.tap(find.text('Vazgeç'));
    await t.pump(const Duration(seconds: 1));
    expect(c.istenen, contains('iptal'));
    await t.pumpAndSettle();
  });

  testWidgets('liste yokken kısa ad yeter; hata pencerede kalır', (t) async {
    Tailnet.durum = () async => (ip: '100.99.1.2', ad: 'tab.tail1.ts.net');
    final c = await ac(t);
    expect(find.textContaining('Bu makinede Tailscale yok'), findsNothing);
    await t.enterText(find.byType(TextField), 'Ofis');
    await t.pump();
    expect(find.text('ofis.tail1.ts.net'), findsOneWidget);
    c.eklemeHatasi = KopruHatasi('nedeni bu');
    await t.tap(find.text('Bağlan'));
    await t.pumpAndSettle();
    expect(c.eklenen, 'ofis.tail1.ts.net');
    expect(find.text('nedeni bu'), findsOneWidget);
    expect(find.text('Ofis'), findsOneWidget);
    await resim(t, 'ts_genis');
    c.eklemeHatasi = null;
    await t.tap(find.text('Bağlan'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('ağ adı geç gelse de kısa ad tamamlanır; vazgeçilen eklenmez', (
    t,
  ) async {
    final d = Completer<TailnetDurumu>();
    Tailnet.durum = () => d.future;
    final c = await ac(t, bekleme: false);
    await t.pump();
    await t.enterText(find.byType(TextField), 'ofis');
    await t.pump();
    await t.tap(find.text('Bağlan'));
    await t.pump();
    expect(c.eklenen, isNull);
    c.bekle = Completer();
    d.complete((ip: '100.99.1.2', ad: 'tab.tail1.ts.net'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Vazgeç'));
    await t.pumpAndSettle();
    c.bekle!.complete();
    await t.pumpAndSettle();
    expect(c.eklenen, isNull);
    await t.tap(find.text('AÇ'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'ofis');
    await t.pump();
    await t.tap(find.text('Bağlan'));
    await t.pumpAndSettle();
    expect(c.eklenen, 'ofis.tail1.ts.net');
  });

  testWidgets('hesap değişince kısa ad yeni ağın adıyla tamamlanır', (t) async {
    Tailnet.durum = () async => (ip: '100.99.1.2', ad: 'tab.eski.ts.net');
    final c = await ac(t);
    await t.enterText(find.byType(TextField), 'ofis');
    await t.pump();
    expect(find.text('ofis.eski.ts.net'), findsOneWidget);
    final yeni = Completer<TailnetDurumu>();
    Tailnet.durum = () => yeni.future;
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await t.pump();
    await t.tap(find.text('Bağlan'));
    await t.pump();
    yeni.complete((ip: '100.99.1.3', ad: 'tab.yeni.ts.net'));
    await t.pumpAndSettle();
    expect(c.eklenen, 'ofis.yeni.ts.net');
  });

  testWidgets('bağlı makine varsa liste gelir, dokununca eklenir', (t) async {
    Tailnet.durum = () async => (ip: null, ad: null);
    final c = await ac(
      t,
      makineler: [
        {'ad': 'ofis', 'adres': 'ofis.tail1.ts.net', 'cevrimici': true},
        {'ad': 'ev', 'adres': 'ev.tail1.ts.net', 'cevrimici': false},
      ],
    );
    await t.tap(find.text('ev'));
    expect(c.eklenen, isNull);
    await t.tap(find.text('ofis'));
    await t.pumpAndSettle();
    expect(c.eklenen, 'ofis.tail1.ts.net');
    expect(find.byType(AlertDialog), findsNothing);
  });

  for (final dil in ['tr', 'en']) {
    testWidgets('dar ekranda ve büyük yazıda taşmaz ($dil)', (t) async {
      Dil.ayarla(dil);
      Tailnet.durum = () async => (ip: null, ad: null);
      final c = await ac(
        t,
        boyut: const Size(344, 760),
        yazi: 1.3,
        ic: {'kurulu': false, 'bagli': false},
      );
      expect(t.takeException(), isNull);
      expect(
        find.textContaining(dil == 'tr' ? "Tailscale'e gir" : 'Sign in to'),
        findsOneWidget,
      );
      c.makineler = _makineler;
      c.ic = {'kurulu': true, 'bagli': true, 'suruyor': false};
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('deniz-ofis'), findsOneWidget);
      await resim(t, 'ts_dar_$dil');
    });
  }

  Future<void> kare(WidgetTester t, String ad) async {
    if (dizin == null) return;
    await t.runAsync(() async {
      final o = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('kare')),
      );
      final g = await o.toImage();
      final b = await g.toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(b!.buffer.asUint8List());
    });
  }

  for (final dil in ['tr', 'en']) {
    testWidgets('ilk kurulumun giriş adımı: tek dokunuşla Tailscale ($dil)', (
      t,
    ) async {
      Dil.ayarla(dil);
      await t.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final c = _Calisma(await Ayarlar.yukle())
        ..ic = {'kurulu': false, 'bagli': false, 'suruyor': false};
      c.ayarlar.surenGiris = {
        'makine': 'yerel',
        'ajan': 'claude',
        'kimlik': 'k1',
        'zaman': DateTime.now().millisecondsSinceEpoch,
      };
      await t.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('kare'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'Roboto'),
            builder: (x, w) => MediaQuery(
              data: MediaQuery.of(x)
                  .copyWith(textScaler: const TextScaler.linear(1.2)),
              child: w!,
            ),
            home: KurulumEkrani(calisma: c, bitti: () {}),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      final dugme = find.text(tx("Tailscale'e gir"));
      // Cihazın adı da burada sorulur; o alan da kendi içinde kayar.
      expect(find.byType(CihazAdiAlani), findsOneWidget);
      await t.scrollUntilVisible(
        dugme,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pump();
      await kare(t, 'ts_kurulum_$dil');
      // Tek dokunuş: pencere açılır, giriş kendiliğinden başlar.
      await t.tap(dugme);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(c.istenen.where((x) => x == 'gir'), hasLength(1));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
      await kare(t, 'ts_kurulum_giris_$dil');
      // Tarayıcıda girildi: pencere kapanır, satır yeşile döner.
      c.ic = {'kurulu': true, 'bagli': true, 'suruyor': false};
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text(tx('Girildi; bilgisayarlarına her yerden ulaşırsın.')),
        findsOneWidget,
      );
      expect(dugme, findsNothing);
      await t.pumpWidget(const SizedBox());
      await c.istemci.kapat();
      await t.pump(const Duration(seconds: 10)); // bağlantı denemesi biter
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets(
    'ayarlardaki satır: bilgisayar ekler, çıkar; köprü yoksa söyler',
    (t) async {
      await t.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => t.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      Tailnet.durum = () async => (ip: null, ad: null);
      final c = _Calisma(await Ayarlar.yukle())
        ..makineler = _makineler
        ..ic = {'kurulu': true, 'bagli': true, 'suruyor': false};
      Future<void> kur() => t.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('kare'),
          child: MaterialApp(
            key: UniqueKey(),
            theme: ThemeData(fontFamily: 'Roboto'),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: TailscaleCihazSatiri(calisma: c, ekle: true),
              ),
            ),
          ),
        ),
      );
      await kur();
      await t.pumpAndSettle();
      await kare(t, 'ts_satir');
      await t.tap(find.text('Bilgisayar ekle'));
      await t.pumpAndSettle();
      expect(find.text('deniz-ofis'), findsOneWidget);
      await t.tap(find.text('Vazgeç'));
      await t.pumpAndSettle();
      await t.tap(find.text('Çıkış yap'));
      await t.pumpAndSettle();
      expect(c.istenen, contains('cik'));
      expect(find.text("Tailscale'e gir"), findsOneWidget);
      c.ic = null;
      await kur();
      await t.pumpAndSettle();
      expect(find.text('Bu cihazın köprüsüne ulaşılamadı.'), findsOneWidget);
    },
  );
}
