// Atölye'nin içindeki Tailscale ve Linux: ilk açılış, kurulum, "Bu cihaz"
// sayfası ve bağlantının yolu. KARE_DIZIN verilirse görüntüleri de yazar.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/mica.dart';
import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/arayuz/kurulum_parcalari.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/bu_cihaz.dart';
import 'package:atolye/ekran/gecis_seridi.dart';
import 'package:atolye/ekran/yerel_kurulum.dart';
import 'package:atolye/model/aktarim.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:atolye/servis/yerel_motor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _gb = 1 << 30, _mb = 1 << 20;

/// Android tarafının yerine geçer (YerelMotor.kt).
class _Motor {
  final cagrilar = <(String, Map)>[];
  Map<String, Object?> durum = {
    'destek': true,
    'cihaz': 'Galaxy Z Fold',
    'kopru': 'kapali',
    'ekran': true,
    'bos': 61 * _gb,
  };
  Map<String, Object?> ts = {'kurulu': false};
  Object? kurHatasi, hazirlanHatasi;

  /// Verilirse Tailscale'in durumu o bitince gelir.
  Completer<void>? tsBekle;

  List<Map> cagri(String ad) => [
    for (final x in cagrilar)
      if (x.$1 == ad) x.$2,
  ];

  Future<Object?> yanit(MethodCall c) async {
    cagrilar.add((c.method, c.arguments as Map? ?? const {}));
    if (c.method == 'tsDurum') await tsBekle?.future;
    return switch (c.method) {
      'hazirlan' when hazirlanHatasi != null => throw hazirlanHatasi!,
      'durum' => durum,
      'tsDurum' => ts,
      'tsKapi' => 20123,
      'tsMakineler' => <Object?>[],
      'baslat' => 8775,
      'boyutlar' => {
        'linux': 1434 * _mb,
        'ajanlar': 1126 * _mb,
        'projeler': 120 * _mb,
      },
      _ => null,
    };
  }

  Future<void> degistir(Map<String, Object?> yeni) async {
    durum = {...durum, ...yeni};
    await YerelMotor.ornek.yenile();
  }
}

class _Kopru extends KopruIstemci {
  _Kopru({this.ayarlar}) : super(port: 8775, token: 't') {
    durum.value = BaglantiDurumu.bagli;
  }

  /// Verilirse bu cihazın köprüsüdür: portu ve anahtarı oradaki.
  final Ayarlar? ayarlar;
  @override
  int get port => ayarlar?.port ?? super.port;
  @override
  String get token => ayarlar?.token ?? super.token;

  final istekler = <(String, Map<String, dynamic>)>[];
  final kurulu = <String>{}, girisli = <String>{};

  /// Termux'taki köprüden Tailscale'e girilmiş.
  bool tsIcBagli = false;
  String surum = Calisma.gerekenKopruSurumu;
  List<String> yetenekler = ['giris', 'cihaz_adi', 'ajan_guncelle'];

  @override
  Future<void> baglan() async {}
  @override
  Future<void> kapat() async {}

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> alanlar = const {},
    Duration? sure,
  ]) async {
    istekler.add((op, alanlar));
    return switch (op) {
      'durum' => {
        'surum': surum,
        'yetenekler': yetenekler,
        'makine': 'Galaxy Z Fold',
        'adi_verildi': false,
        'kok': '/home/atolye/projeler',
        'ajanlar': [
          for (final a in yerelAjanlar)
            {
              'ad': a,
              'kurulu': kurulu.contains(a),
              'giris': girisli.contains(a),
              if (a == 'opencode') 'saglayici': girisli.contains(a),
            },
        ],
      },
      'ts_ic_durum' when tsIcBagli => {'kurulu': true, 'bagli': true},
      'sunucu_kur_durum' => {'var': true, 'bitti': false},
      'cihaz_adi_yaz' => {'ad': alanlar['ad'], 'verildi': true},
      _ => {},
    };
  }
}

const _makineler = [
  {'ad': 'Dizüstü', 'adres': 'dizustu.tail1.ts.net', 'cevrimici': false},
  {
    'ad': 'Ofis',
    'adres': 'ofis.tail1.ts.net',
    'cevrimici': true,
    'kopru': true,
  },
  {'ad': 'Ev', 'adres': 'ev.tail1.ts.net', 'cevrimici': true, 'kopru': true},
  {
    'ad': 'bu telefon',
    'adres': 'fold.tail1.ts.net',
    'cevrimici': true,
    'kendi': true,
  },
];

class _Calisma extends Calisma {
  _Calisma(super.ayarlar);
  Object? eklemeHatasi;

  /// Verilirse bilgisayarlara gidilemez.
  bool yolYok = false;
  @override
  Future<({String host, int port, String token})> makineYolu(
    String id, {
    bool buyuk = false,
  }) async => yolYok
      ? throw KopruHatasi('ulaşılamadı')
      : (host: '127.0.0.1', port: 1, token: 't');

  List<Map<String, dynamic>> makineler = _makineler;
  final eklenen = <String>[];
  Completer<void>? bekle;

  @override
  Future<void> baslat() async {}
  @override
  Future<void> makineleriKur() async {}

  @override
  Future<List<Map<String, dynamic>>> tailscaleMakineleri() async => makineler;

  @override
  Future<void> tailscaleProfilEkle(
    String adres, {
    int port = 8765,
    bool Function()? vazgecildi,
  }) async {
    await bekle?.future;
    eklenen.add(adres);
    if (eklemeHatasi case final h?) throw h;
    ayarlar.kopruProfilleri = [
      {'id': 'p1', 'ad': 'Ofis', 'ts_adres': adres, 'token': 'x'},
    ];
    ayarlar.etkinProfil = 'p1';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dizin = Platform.environment['KARE_DIZIN'];
  const kanal = MethodChannel('atolye/yerel');
  final haberci =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Motor motor;

  setUp(() async {
    rootBundle.clear();
    motor = _Motor();
    haberci.setMockMethodCallHandler(kanal, motor.yanit);
    await YerelMotor.ornek.sifirla();
    Calisma.tsIcDene = true;
    YerelMotor.dene = true;
  });
  tearDown(() {
    Calisma.tsIcDene = false;
    YerelMotor.dene = false;
    haberci.setMockMethodCallHandler(kanal, null);
    Dil.ayarla('tr');
  });

  Future<(_Calisma, _Kopru)> calisma([
    Map<String, Object> ayar = const {},
  ]) async {
    SharedPreferences.setMockInitialValues(ayar);
    final c = _Calisma(await Ayarlar.yukle());
    final k = _Kopru(ayarlar: c.ayarlar);
    c.istemci = k;
    return (c, k);
  }

  Future<void> yaziTipleri(WidgetTester t) => t.runAsync(() async {
    for (final (aile, yol) in [
      for (final k in ['Regular', 'Medium', 'Bold'])
        ('Roboto', '/usr/share/fonts/TTF/Roboto-$k.ttf'),
      ('MaterialIcons', Platform.environment['IKON'] ?? ''),
    ]) {
      final f = File(yol);
      if (!f.existsSync()) continue;
      await (FontLoader(aile)
            ..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync()))))
          .load();
    }
  });

  Future<void> ac(
    WidgetTester t,
    Widget ekran, {
    Size boyut = const Size(884, 980),
    bool koyu = true,
    double yazi = 1,
  }) async {
    await yaziTipleri(t);
    t.view
      ..physicalSize = boyut
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    if (dizin != null) {
      Tema.saydam = .6;
      addTearDown(() => Tema.saydam = 0);
      await t.runAsync(Mica.ornek.yenile);
    }
    var tema = koyu ? Tema.koyu() : Tema.acik();
    const ys = TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w600);
    tema = tema.copyWith(
      appBarTheme: tema.appBarTheme.copyWith(titleTextStyle: ys),
      filledButtonTheme: FilledButtonThemeData(
        style: tema.filledButtonTheme.style?.copyWith(
          textStyle: const WidgetStatePropertyAll(ys),
        ),
      ),
    );
    await t.pumpWidget(
      RepaintBoundary(
        key: const Key('kare'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: tema,
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: yazi,
            maxScaleFactor: yazi,
            child: MicaZemin(child: child!),
          ),
          home: ekran,
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
  }

  Future<void> kare(WidgetTester t, String ad) async {
    if (dizin == null) return;
    await t.pump(const Duration(milliseconds: 300));
    await t.runAsync(() async {
      final r = t.renderObject(
        find.byKey(const Key('kare')),
      ) as RenderRepaintBoundary;
      final png = await (await r.toImage(pixelRatio: 1.25))
          .toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> bas(WidgetTester t, String metin) async {
    await t.ensureVisible(find.text(metin).first);
    await t.pump();
    await t.tap(find.text(metin).first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 20));
  }

  Future<void> kapat(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  }

  group('ekranlar', () {
    for (final (ad, koyu, boyut, dil, yazi) in [
      ('fold', true, const Size(884, 980), 'tr', 1.0),
      ('folden', false, const Size(884, 980), 'en', 1.0),
      ('tel', true, const Size(400, 1060), 'tr', 1.0),
      ('tablet', false, const Size(1280, 800), 'tr', 1.0),
      ('dar', false, const Size(340, 640), 'tr', 1.4),
      ('daren', true, const Size(340, 640), 'en', 1.4),
    ]) {
      // Roboto yoksa deneme yazı tipi geniştir, dar ekrana sığmaz (CI).
      final skip =
          boyut.width < 360 &&
          !File('/usr/share/fonts/TTF/Roboto-Regular.ttf').existsSync();
      testWidgets('ilk açılıştan bilgisayara ($ad)', (t) async {
        Dil.ayarla(dil);
        final tr = dil == 'tr';
        final (c, _) = await calisma();
        final bitti = <int>[];
        await ac(
          t,
          IlkKurulum(calisma: c, bitti: () => bitti.add(1)),
          koyu: koyu,
          boyut: boyut,
          yazi: yazi,
        );
        expect(
          find.text(
            tr ? 'Ajanlar nerede çalışsın?' : 'Where should agents run?',
          ),
          findsOneWidget,
        );
        expect(c.ayarlar.yerelMotor, 'yok'); // Termux aranmaz
        await kare(t, '${ad}_0');
        motor.ts = {
          'kurulu': true,
          'suruyor': true,
          'url': 'https://login.tailscale.com/a/x',
        };
        await bas(t, tr ? 'Bilgisayarıma bağlan' : 'Connect to my computer');
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        expect(motor.cagri('tsGir'), isEmpty); // zaten sürüyordu
        expect(find.text(tr ? 'Bekliyor' : 'Waiting'), findsOneWidget);
        await kare(t, '${ad}_1');
        motor.ts = {'kurulu': true, 'girildi': true, 'bagli': true};
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        await t.pump();
        expect(find.text('bu telefon'), findsNothing);
        expect(find.text(tr ? 'Bağlan' : 'Connect'), findsNWidgets(2));
        await kare(t, '${ad}_2');
        await bas(t, tr ? 'Listede yok mu?' : 'Not in the list?');
        await bas(t, tr ? 'Bağlan' : 'Connect');
        expect(c.eklenen, ['ofis.tail1.ts.net']);
        expect(bitti, [1]);
        expect(c.ayarlar.kurulumBitti, isTrue);
        await kapat(t);
      }, skip: skip);

      testWidgets('bu cihaza kurulum ($ad)', (t) async {
        Dil.ayarla(dil);
        final tr = dil == 'tr';
        final (c, k) = await calisma();
        final bitti = <int>[];
        await ac(
          t,
          IlkKurulum(calisma: c, bitti: () => bitti.add(1)),
          koyu: koyu,
          boyut: boyut,
          yazi: yazi,
        );
        await bas(t, tr ? 'Bu cihaza kur' : 'Install on this device');
        expect(find.text('Galaxy Z Fold'), findsOneWidget);
        // Araç seçmek gerekmez: "Sonra ekle" seçili gelir.
        await bas(t, tr ? 'Listeden seç' : 'Choose from the list');
        await t.pump(const Duration(milliseconds: 400));
        await bas(t, tr ? 'Web sitesi' : 'Websites');
        await bas(t, 'Python');
        expect(
          find.text(
            tr ? '2 araç · yaklaşık 139 MB' : '2 selected · about 139 MB',
          ),
          findsOneWidget,
        );
        await kare(t, '${ad}_6');
        await bas(t, 'Python');
        await bas(t, tr ? 'Tamam' : 'OK');
        await t.pump(const Duration(milliseconds: 400));
        if (dizin != null && yazi == 1) {
          await t.pump(const Duration(milliseconds: 300));
        }
        await kare(t, '${ad}_3');
        await bas(t, tr ? 'Kur' : 'Install');
        await t.pump();
        final istek = motor.cagri('kur').single;
        expect(istek['alanlar'], ['web']);
        expect(istek['anahtar'], c.ayarlar.token);
        expect(motor.cagri('ayar').single, {'ad': 'yedek', 'acik': true});
        expect(c.ayarlar.yerelMotor, 'linux');
        expect(c.ayarlar.kurulacakAjanlar, ['claude', 'codex']);

        await motor.degistir({
          'is': 'kurulum',
          'adim': 'paket',
          'oran': .5,
          'ayrinti': '12 / 47',
          'alanlar': ['web'],
          'yarim': true,
        });
        await t.pump();
        expect(find.text('12 / 47'), findsOneWidget);

        // Köprü açıldı: ajanlar sırayla kurulur, kurulana girilebilir.
        k.kurulu.add('claude');
        await motor.degistir({
          'kurulu': true,
          'adim': 'arac',
          'kurulanAlan': 'web',
          'oran': .9,
          'ayrinti': null,
          'kopru': 'acik',
          'port': 8775,
        });
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 20));
        }
        expect(c.ayarlar.port, 8775);
        expect(c.ayarlar.kurulacakAjanlar, ['codex']);
        expect(c.kurulanAjan, 'codex');
        c.sunucuKurulum['']!.isle({'tur': 'satir', 'metin': '84 / 131 MB'});
        await motor.degistir({});
        await t.pump();
        expect(find.text('84 / 131 MB'), findsOneWidget);
        // Claude Code'un ve Tailscale'in girişi
        expect(find.text(tr ? 'Giriş yap' : 'Sign in'), findsNWidgets(2));
        motor.ts = {'kurulu': true, 'suruyor': true, 'url': 'https://x'};
        await t.pump(const Duration(seconds: 2));
        await t.pump();
        await kare(t, '${ad}_4');

        // Tailscale kurulumla indi; girişi sürerken kurulum devam eder.
        expect(motor.cagri('tsGir'), hasLength(1));
        motor.ts = {'kurulu': true, 'girildi': true, 'bagli': true};
        await t.pump(const Duration(seconds: 2));
        await t.pump();
        await bas(t, tr ? 'Seç' : 'Choose');
        await t.pump();
        await t.pump();
        expect(find.text('Ofis'), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pump();
        expect(find.text('84 / 131 MB'), findsOneWidget);

        k.kurulu.add('codex');
        k.girisli.addAll(['claude', 'codex']);
        c.sunucuKurulum['']!.isle({'tur': 'bitti', 'kod': 0});
        await motor.degistir({
          'is': null,
          'adim': null,
          'yarim': false,
          'kuruluAlanlar': ['web'],
        });
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        expect(c.ayarlar.kurulacakAjanlar, isEmpty);
        expect(find.text(tr ? 'Hazır' : 'Ready'), findsNWidgets(2));
        await bas(t, tr ? 'Atölye\'ye başla' : 'Start using Atölye');
        expect(bitti, [1]);
        await kapat(t);
      }, skip: skip);

      testWidgets('Bu cihaz sayfası ($ad)', (t) async {
        Dil.ayarla(dil);
        final (c, _) = await calisma({'yerelMotor': 'linux'});
        final n = DateTime.now();
        motor.ts = {'kurulu': true, 'girildi': true, 'bagli': true};
        await motor.degistir({
          'kurulu': true,
          'kopru': 'acik',
          'port': 8775,
          'alanlar': ['web'],
          'kuruluAlanlar': ['web'],
          'yedek': true,
          'sonYedek': DateTime(
            n.year,
            n.month,
            n.day,
            14,
            20,
          ).millisecondsSinceEpoch,
          'sonYedekBoyu': 38 * _mb,
          'denetim': n.millisecondsSinceEpoch,
        });
        await ac(
          t,
          BuCihazEkrani(calisma: c),
          koyu: koyu,
          boyut: boyut,
          yazi: yazi,
        );
        await t.pump();
        await kare(t, '${ad}_5');
        final yedek = find.text(
          dil == 'tr'
              ? 'Son yedek: bugün 14.20 · 38 MB'
              : 'Last backup: today 2:20 pm · 38 MB',
        );
        await t.scrollUntilVisible(yedek, 200);
        expect(yedek, findsOneWidget);
        final depolama = find.text(
          dil == 'tr' ? '2,6 GB kullanılıyor' : '2.6 GB used',
        );
        await t.scrollUntilVisible(depolama, 300);
        expect(depolama, findsOneWidget);
        await kapat(t);
      }, skip: skip);
    }
  });

  group("Termux'tan geçiş", () {
    const termux = MethodChannel('atolye/termux');
    final termuxCagrilari = <MethodCall>[];
    var izin = true;
    setUp(() {
      izin = true;
      termuxCagrilari.clear();
      haberci.setMockMethodCallHandler(termux, (c) async {
        termuxCagrilari.add(c);
        return switch (c.method) {
          'kurulu' => true,
          'izinVar' || 'izinIste' => izin,
          _ => null,
        };
      });
    });
    tearDown(() {
      haberci.setMockMethodCallHandler(termux, null);
    });

    for (final (ad, koyu, boyut, dil, yazi) in [
      ('fold', true, const Size(884, 980), 'tr', 1.0),
      ('tablet', false, const Size(1280, 800), 'en', 1.0),
      ('dar', false, const Size(340, 640), 'tr', 1.4),
    ]) {
      final skip =
          boyut.width < 360 &&
          !File('/usr/share/fonts/TTF/Roboto-Regular.ttf').existsSync();
      testWidgets('kurulumda projeler ve sohbetler gelir ($ad)', (t) async {
        Dil.ayarla(dil);
        final tr = dil == 'tr';
        final (c, k) = await calisma();
        k.kurulu.addAll(yerelAjanlar);
        await ac(
          t,
          YerelKurulum(
            calisma: c,
            bitti: () {},
            ilk: YerelAdim.secim,
            ekle: true,
          ),
          koyu: koyu,
          boyut: boyut,
          yazi: yazi,
        );
        for (var i = 0; i < 5; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
        final getir = tr
            ? "Termux'takileri getir"
            : 'Bring over what is in Termux';
        await t.ensureVisible(find.text(getir));
        await kare(t, 'gecis_${ad}_1');
        // İzin verilmezse kurulum başlamaz, neden söylenir
        izin = false;
        await bas(t, tr ? 'Kur' : 'Install');
        expect(motor.cagri('kur'), isEmpty);
        expect(
          find.textContaining(tr ? 'istenen izni ver' : 'Grant the requested'),
          findsOneWidget,
        );
        izin = true;
        await bas(t, tr ? 'Kur' : 'Install');
        expect(motor.cagri('kur').single['termuxtan'], isTrue);
        await motor.degistir({
          'is': 'kurulum',
          'adim': 'termux',
          'tasima': 'bekliyor',
          'ayrinti': '120 MB',
          'yarim': true,
        });
        await t.pump();
        final satir = find.text(tr ? "Termux'takiler" : 'Files from Termux');
        await t.ensureVisible(satir);
        await kare(t, 'gecis_${ad}_2');
        // Gelmedi: nedeni kendi satırında, ötekiler sürer; yeniden denenir
        const neden =
            "Termux yanıt vermedi; Termux'u bir kez açıp yeniden dene";
        await motor.degistir({
          'is': null,
          'adim': null,
          'ayrinti': null,
          'yarim': false,
          'kurulu': true,
          'tasima': 'hata',
          'tasimaHatasi': neden,
        });
        await t.pump();
        expect(find.text(neden), findsOneWidget);
        await t.ensureVisible(find.text(neden));
        await kare(t, 'gecis_${ad}_3');
        await bas(t, tr ? 'Yeniden dene' : 'Try again');
        expect(motor.cagri('termuxtan'), hasLength(1));
        await motor.degistir({'tasima': 'oldu', 'tasimaHatasi': null});
        await t.pump();
        expect(find.text(tr ? 'Geldi' : 'Done'), findsOneWidget);
        await kapat(t);
      }, skip: skip);
    }

    for (final (ad, koyu, boyut, dil, yazi) in [
      ('fold', true, const Size(884, 980), 'tr', 1.0),
      ('tel', false, const Size(400, 900), 'en', 1.0),
      ('tablet', false, const Size(1280, 800), 'tr', 1.0),
      ('dar', false, const Size(340, 640), 'tr', 1.4),
      ('daren', true, const Size(340, 640), 'en', 1.4),
    ]) {
      final skip =
          boyut.width < 360 &&
          !File('/usr/share/fonts/TTF/Roboto-Regular.ttf').existsSync();
      testWidgets('güncellemeden sonra tek dokunuşla geçilir ($ad)', (t) async {
        Dil.ayarla(dil);
        final tr = dil == 'tr';
        final (c, k) = await calisma();
        // Termux'ta yalnız ikisi kurulu: burada da onlar kurulur.
        k.kurulu.addAll(['claude', 'opencode']);
        late BuildContext ana;
        await ac(
          t,
          Builder(
            builder: (x) {
              ana = x;
              return Scaffold(
                body: Column(
                  children: [
                    const Expanded(child: Text('ana ekran')),
                    GecisSeridi(calisma: c),
                  ],
                ),
              );
            },
          ),
          koyu: koyu,
          boyut: boyut,
          yazi: yazi,
        );
        Future<void> oner() async {
          unawaited(YerelKurulum.gecisiOner(Navigator.of(ana), c));
          for (var i = 0; i < 12; i++) {
            await t.pump(const Duration(milliseconds: 50));
          }
        }

        final baslik = find.text(
          tr ? 'Artık Termux gerekmiyor' : 'Termux is no longer needed',
        );
        await oner();
        expect(baslik, findsOneWidget);
        expect(find.text('Claude Code, OpenCode'), findsOneWidget);
        await kare(t, 'tasin_${ad}_1');
        // Sonra: sayfa kendiliğinden bir daha açılmaz, şeritten dönülür.
        await bas(t, tr ? 'Sonra' : 'Later');
        await t.pumpAndSettle();
        expect(baslik, findsNothing);
        expect(motor.cagri('kur'), isEmpty);
        await oner();
        expect(baslik, findsNothing);
        final serit = find.text(tr ? 'Geçir' : 'Move');
        expect(serit, findsOneWidget);
        await kare(t, 'tasin_${ad}_2');
        await bas(t, tr ? 'Geçir' : 'Move');
        await t.pump(const Duration(milliseconds: 400));
        expect(baslik, findsOneWidget);
        await bas(t, tr ? 'Şimdi geçir' : 'Move now');
        expect(motor.cagri('kur').single['termuxtan'], isTrue);
        // İstek, çalışma yeri değişmeden önce diske yazılır.
        expect(motor.cagri('hazirlan').single['termuxtan'], isTrue);
        expect(c.ayarlar.yerelMotor, 'linux');
        expect(c.ayarlar.kurulacakAjanlar, ['claude', 'opencode']);
        await kapat(t);
        // Geçtikten sonra sorulmaz.
        expect(await c.gecisGerekli(), isFalse);
      }, skip: skip);
    }

    testWidgets('telefonun geri tuşu geçişi kaybettirmez', (t) async {
      final (c, k) = await calisma();
      k.kurulu.addAll(yerelAjanlar);
      late BuildContext ana;
      await ac(
        t,
        Builder(
          builder: (x) {
            ana = x;
            return Scaffold(body: GecisSeridi(calisma: c));
          },
        ),
      );
      Future<void> bekle() async {
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
      }

      Future<void> geri() async {
        await t.binding.handlePopRoute();
        await bekle();
      }

      final baslik = find.text('Artık Termux gerekmiyor');
      unawaited(YerelKurulum.gecisiOner(Navigator.of(ana), c));
      await bekle();
      // Ajan seçiminden geri: geçiş sayfasına döner, kapanmaz.
      await bas(t, 'Ajanların');
      await geri();
      expect(baslik, findsOneWidget);
      // Geçiş sayfasından geri: Termux'la sürer, şerit kalır.
      await geri();
      expect(baslik, findsNothing);
      expect(c.ayarlar.yerelMotor, 'termux');
      expect(motor.cagri('kur'), isEmpty);
      expect(find.text('Geçir'), findsOneWidget);

      // Kurulum başlayınca geri: arkada sürer, şerit sayfaya döndürür.
      await bas(t, 'Geçir');
      await bekle();
      await bas(t, 'Şimdi geçir');
      await motor.degistir({
        'is': 'kurulum',
        'yarim': true,
        'adim': 'linux',
        'tasima': 'bekliyor',
      });
      await bekle();
      await geri();
      expect(find.text("Termux'tan geçiş arkada sürüyor"), findsOneWidget);
      await bas(t, 'Göster');
      await bekle();
      expect(find.text('Bu cihazdaki Linux'), findsOneWidget);
      await geri();
      // Kurulum hatayla durduysa o da söylenir.
      await motor.degistir({'is': null, 'adim': null});
      await bekle();
      expect(find.text('Bu cihazdaki kurulum tamamlanmadı'), findsOneWidget);
      // Gelmediyse söylenir; gelince şerit kalkar.
      await motor.degistir({
        'is': null,
        'adim': null,
        'yarim': false,
        'kurulu': true,
        'kopru': 'acik',
        'tasima': 'hata',
      });
      await bekle();
      expect(find.textContaining('daha gelmedi'), findsOneWidget);
      await motor.degistir({'tasima': 'oldu'});
      await bekle();
      expect(find.text('Göster'), findsNothing);
      await kapat(t);
    });

    for (final ekli in [true, false]) {
      testWidgets('geçişte Tailscale girişi kurulum sayfasını kapatmaz '
          '(bilgisayar ${ekli ? 'ekli' : 'ekli değil'})', (t) async {
        final (c, k) = await calisma();
        k.kurulu.addAll(yerelAjanlar);
        if (ekli) {
          c.ayarlar.kopruProfilleri = [
            {'id': 'p1', 'ad': 'Ofis', 'ts_adres': 'ofis.x', 'token': 't'},
          ];
        }
        var bitti = 0;
        await ac(
          t,
          YerelKurulum(
            calisma: c,
            bitti: () => bitti++,
            ilk: YerelAdim.gecis,
            ekle: true,
          ),
        );
        await t.pump(const Duration(milliseconds: 50));
        if (!ekli) {
          await bas(t, 'Ajanların');
          await bas(t, 'Tailscale');
          await bas(t, 'Geri');
        }
        await bas(t, 'Şimdi geçir');
        await motor.degistir({'is': 'kurulum', 'yarim': true});
        motor.ts = {'kurulu': true};
        await t.pump(const Duration(seconds: 3));
        await bas(t, 'Giriş yap');
        motor.ts = {'kurulu': true, 'bagli': true, 'ad': 'fold.tail1.ts.net'};
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        if (!ekli) {
          await bas(t, 'Bağlan');
          await t.pump(const Duration(milliseconds: 300));
        }
        expect(bitti, 0);
        expect(find.text('Bu cihazdaki Linux'), findsOneWidget);
        expect(find.text('Bağlı'), findsOneWidget);
        // Sonraki denemelerin motorunu dinlemeyi sürdürür: işi kalmasın.
        c.ayarlar
          ..kurulacakAjanlar = const []
          ..yerelMotor = 'yok';
        await kapat(t);
      });
    }

    testWidgets('Termux\'taki Tailscale girişi yenisininki sayılmaz', (
      t,
    ) async {
      final (c, k) = await calisma();
      k.kurulu.addAll(yerelAjanlar);
      k.tsIcBagli = true;
      c.ayarlar.kopruProfilleri = [
        {'id': 'p1', 'ad': 'Ofis', 'ts_adres': 'ofis.x', 'token': 't'},
      ];
      await ac(
        t,
        YerelKurulum(
          calisma: c,
          bitti: () {},
          ilk: YerelAdim.gecis,
          ekle: true,
        ),
      );
      await t.pump(const Duration(seconds: 1));
      expect((await c.tsIc())?['bagli'], isTrue);
      await bas(t, 'Şimdi geçir');
      await t.pump(const Duration(milliseconds: 100));
      expect(c.ayarlar.bekleyenTailscale, isTrue);
      expect(motor.cagri('tsGir'), isNotEmpty);
      c.ayarlar
        ..kurulacakAjanlar = const []
        ..yerelMotor = 'yok';
      await kapat(t);
    });

    testWidgets('Şimdi geçir\'den hemen sonra geri basılsa da kurulur', (
      t,
    ) async {
      final (c, k) = await calisma();
      k.kurulu.addAll(yerelAjanlar);
      late BuildContext ana;
      await ac(
        t,
        Builder(
          builder: (x) {
            ana = x;
            return Scaffold(body: GecisSeridi(calisma: c));
          },
        ),
      );
      unawaited(YerelKurulum.gecisiAc(Navigator.of(ana), c));
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      motor.tsBekle = Completer<void>();
      await t.tap(find.text('Şimdi geçir'));
      await t.binding.handlePopRoute();
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      motor.tsBekle!.complete();
      motor.tsBekle = null;
      await t.pump(const Duration(milliseconds: 100));
      expect(motor.cagri('kur'), hasLength(1));
      c.ayarlar
        ..kurulacakAjanlar = const []
        ..yerelMotor = 'yok';
      await kapat(t);
    });

    testWidgets('yarıda kalan her adım şeritten bulunur', (t) async {
      // Uygulama tarayıcıdayken kapandı, yeniden açıldı.
      final (c, k) = await calisma({
        'yerelMotor': 'linux',
        'bekleyenTailscale': true,
      });
      k.kurulu.addAll(yerelAjanlar);
      motor.durum = {
        ...motor.durum,
        'is': 'kurulum',
        'adim': 'arac',
        'yarim': true,
        'kopru': 'acik',
        'port': 8775,
      };
      await YerelMotor.ornek.yenile();
      await ac(t, Scaffold(body: GecisSeridi(calisma: c)));
      Future<void> bekle() async {
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
      }

      // Köprü açık ama araçlar iniyor.
      await bekle();
      expect(find.text('Kurulum arkada sürüyor'), findsOneWidget);
      // Ajan sırada.
      c.kurulanAjan = 'codex';
      await motor.degistir({'is': null, 'yarim': false, 'kurulu': true});
      await bekle();
      expect(find.text('Kurulum arkada sürüyor'), findsOneWidget);
      // Ajanlar bitti, Tailscale girişi kaldı: sayfada satırı durur.
      c.kurulanAjan = null;
      await motor.degistir({'oran': 1.0});
      await bekle();
      expect(find.textContaining('Tailscale girişi kaldı'), findsOneWidget);
      await bas(t, 'Göster');
      await bekle();
      expect(find.text('Giriş yap'), findsOneWidget);
      // Girilip sayfa kapanınca şerit de kalkar.
      c.ayarlar.kopruProfilleri = [
        {'id': 'p1', 'ad': 'Ofis', 'ts_adres': 'ofis.x', 'token': 't'},
      ];
      motor.ts = {'kurulu': true, 'bagli': true, 'ad': 'fold.tail1.ts.net'};
      await t.pump(const Duration(seconds: 3));
      await bekle();
      expect(c.ayarlar.bekleyenTailscale, isFalse);
      await t.binding.handlePopRoute();
      await bekle();
      expect(find.text('Göster'), findsNothing);

      // Bazı dosyalar gelmedi: sayfada nedeni ve yeniden deneme var.
      await motor.degistir({
        'tasima': 'oldu',
        'tasimaEksik': ['proje/gizli.txt'],
      });
      await bekle();
      expect(find.textContaining('bazı dosyalar gelmedi'), findsOneWidget);
      await bas(t, 'Göster');
      await bekle();
      expect(find.textContaining('proje/gizli.txt'), findsOneWidget);
      await bas(t, 'Yeniden dene');
      expect(motor.cagrilar.map((x) => x.$1), contains('termuxtan'));
      await t.binding.handlePopRoute();
      await bekle();
      await t.tap(find.byTooltip('Kapat'));
      await bekle();
      expect(find.text('Göster'), findsNothing);
      c.ayarlar.yerelMotor = 'yok';
      await kapat(t);
    });

    testWidgets('şerit kapatılırsa bir daha çıkmaz', (t) async {
      final (c, _) = await calisma({'gecisErtelendi': 1});
      await ac(t, Scaffold(body: GecisSeridi(calisma: c)));
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(find.byTooltip('Kapat'));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Geçir'), findsNothing);
      expect(c.ayarlar.gecisKapali, isTrue);
      await kapat(t);
    });

    testWidgets('geçiş ajan seçiminden geri dönülebilir', (t) async {
      final (c, k) = await calisma();
      k.kurulu.add('codex');
      await ac(
        t,
        YerelKurulum(
          calisma: c,
          bitti: () {},
          ilk: YerelAdim.gecis,
          ekle: true,
        ),
      );
      await t.pump(const Duration(milliseconds: 50));
      await bas(t, 'Ajanların');
      expect(find.text('Köprüyü bu cihaza kuralım'), findsOneWidget);
      await bas(t, 'Geri');
      expect(find.text('Artık Termux gerekmiyor'), findsOneWidget);
      expect(find.text('Codex'), findsOneWidget);
      await kapat(t);
    });

    testWidgets('istek yazılamazsa Termux bırakılmaz', (t) async {
      final (c, k) = await calisma();
      k.kurulu.add('codex');
      motor.hazirlanHatasi = PlatformException(code: 'x', message: 'yer yok');
      addTearDown(() => motor.hazirlanHatasi = null);
      await ac(
        t,
        YerelKurulum(
          calisma: c,
          bitti: () {},
          ilk: YerelAdim.gecis,
          ekle: true,
        ),
      );
      await t.pump(const Duration(milliseconds: 50));
      await bas(t, 'Şimdi geçir');
      expect(c.ayarlar.yerelMotor, 'termux');
      expect(motor.cagri('kur'), isEmpty);
      expect(find.textContaining('yer yok'), findsOneWidget);
      await kapat(t);
    });

    for (final yolYok in [true, false]) {
      testWidgets(
        'bitirirken Tailscale hatırlatılır (${yolYok ? 'yol yok' : 'var'})',
        (t) async {
          final (c, k) = await calisma({'yerelMotor': 'linux'});
          k.kurulu.addAll(yerelAjanlar);
          c.yolYok = yolYok;
          c.ayarlar.kopruProfilleri = [
            {'id': 'p1', 'ad': 'Ofis', 'ts_adres': 'ofis.x', 'token': 't'},
          ];
          await motor.degistir({'kurulu': true, 'kopru': 'acik', 'port': 8775});
          var bitti = 0;
          await ac(
            t,
            YerelKurulum(
              calisma: c,
              bitti: () => bitti++,
              ilk: YerelAdim.kurulum,
              ekle: true,
            ),
          );
          await t.pump(const Duration(milliseconds: 50));
          await bas(t, 'Tamam');
          await t.pump(const Duration(milliseconds: 300));
          if (yolYok) {
            expect(bitti, 0);
            expect(find.text("Ofis için Tailscale'e gir"), findsOneWidget);
            await bas(t, 'Sonra');
            await t.pump(const Duration(milliseconds: 300));
          }
          expect(bitti, 1);
          await kapat(t);
        },
      );
    }

    testWidgets('istenmezse getirilmez', (t) async {
      final (c, k) = await calisma();
      // Önceki denemelerin Calisma'sı da motoru dinler: kurulacak ajan kalmasın
      k.kurulu.addAll(yerelAjanlar);
      await ac(
        t,
        YerelKurulum(
          calisma: c,
          bitti: () {},
          ilk: YerelAdim.secim,
          ekle: true,
        ),
      );
      await t.pump(const Duration(milliseconds: 50));
      await bas(t, "Termux'takileri getir");
      await bas(t, 'Kur');
      expect(motor.cagri('kur').single.containsKey('termuxtan'), isFalse);
      await kapat(t);
    });

    testWidgets('Bu cihaz sayfasından sonradan getirilir', (t) async {
      final (c, k) = await calisma({'yerelMotor': 'linux'});
      k.kurulu.addAll(yerelAjanlar);
      await motor.degistir({'kurulu': true, 'kopru': 'acik', 'port': 8775});
      await ac(t, BuCihazEkrani(calisma: c));
      await t.pump(const Duration(milliseconds: 50));
      await bas(t, 'Getir');
      expect(motor.cagri('termuxtan'), hasLength(1));
      await motor.degistir({'is': 'tasima', 'ayrinti': '40 MB'});
      await t.pump();
      expect(find.text('Getiriliyor… 40 MB'), findsOneWidget);
      await motor.degistir({
        'is': null,
        'sonIs': 'tasima',
        'tasima': 'oldu',
        'gelenler': <String>['site', 'oyun'],
        'gelenSohbet': 12,
      });
      await t.pump();
      await t.pump();
      await kare(t, 'gecis_cihaz');
      // Gelmeyen dosya varken Termux'u kaldırmak önerilmez.
      await motor.degistir({
        'tasimaEksik': ['projeler/site/a.txt'],
      });
      await t.pump();
      expect(find.text("Termux'u kaldırabilirsin"), findsNothing);
      expect(find.textContaining('1 dosya Termux'), findsOneWidget);
      await motor.degistir({'tasimaEksik': <String>[]});
      await t.pump();
      // Geldikten sonra iş Termux'u kaldırmaktır; eskiye dönme kalkar.
      expect(find.text("Termux'u kaldırabilirsin"), findsOneWidget);
      expect(find.text("Termux'taki köprüye dön"), findsNothing);
      await t.ensureVisible(find.text("Termux'u kaldırabilirsin"));
      await bas(t, 'Aç');
      expect(termuxCagrilari.last.method, 'termuxAyarlari');
      await kapat(t);
    });
  });

  testWidgets('kurulum hatası satırında yazar, yeniden denenir', (t) async {
    final (c, k) = await calisma({
      'yerelMotor': 'linux',
      'kurulacakAjanlar': <String>['claude'],
    });
    await motor.degistir({
      'yarim': true,
      'hata': 'Paketler inemedi; internet bağlantısına bak',
      'hataIsi': 'kurulum',
      'hataAdimi': 'paket',
      'alanlar': <String>['python'],
    });
    await ac(t, IlkKurulum(calisma: c, bitti: () {}));
    // Yarım kalan kurulum sorulmadan sürdü.
    expect(motor.cagri('kur').single['alanlar'], ['python']);
    expect(find.text('Bazıları kurulamadı'), findsOneWidget);
    expect(
      find.text('Paketler inemedi; internet bağlantısına bak'),
      findsOneWidget,
    );
    await bas(t, 'Yeniden dene');
    expect(motor.cagri('kur'), hasLength(2));

    // Ajan kurulamadı: nedeni kendi satırında, öteki işler sürer.
    await motor.degistir({
      'hata': null,
      'hataIsi': null,
      'yarim': false,
      'kurulu': true,
      'kopru': 'acik',
      'port': 8776,
    });
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(c.ayarlar.port, 8776);
    c.sunucuKurulum['']!.isle({
      'tur': 'bitti',
      'kod': 1,
      'hata': 'İndirilemedi',
    });
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(find.text('İndirilemedi'), findsOneWidget);
    expect(c.ayarlar.kurulacakAjanlar, ['claude']);
    k.kurulu.add('claude');
    await bas(t, 'Yeniden dene');
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(c.ayarlar.kurulacakAjanlar, isEmpty);
    expect(find.text('Giriş yap'), findsNWidgets(2)); // Claude, Tailscale
    await kapat(t);
  });

  testWidgets('OpenCode girişsiz çalışır ama hesap da bağlanabilir', (t) async {
    final (c, k) = await calisma({
      'yerelMotor': 'linux',
      'kurulacakAjanlar': <String>['opencode'],
    });
    k.kurulu.add('opencode');
    await motor.degistir({'yarim': true, 'is': 'kurulum', 'adim': 'paket'});
    await ac(t, IlkKurulum(calisma: c, bitti: () {}));
    await motor.degistir({
      'yarim': false,
      'is': null,
      'kurulu': true,
      'kopru': 'acik',
      'port': 8775,
    });
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    final satir = find.ancestor(
      of: find.text('OpenCode'),
      matching: find.byType(SecimSatiri),
    );
    Finder icinde(String m) =>
        find.descendant(of: satir, matching: find.text(m));
    expect(icinde('Ücretsiz modelleri girişsiz çalışır'), findsOneWidget);
    expect(icinde('Giriş yap'), findsOneWidget);
    k.girisli.add('opencode');
    await c.yenile();
    await t.pump();
    expect(icinde('Giriş yapıldı'), findsOneWidget);
    expect(icinde('Hazır'), findsOneWidget);
    await kapat(t);
  });

  testWidgets('geliştirme aracı sonradan eklenir', (t) async {
    final (c, _) = await calisma({'yerelMotor': 'linux'});
    await motor.degistir({
      'kurulu': true,
      'kopru': 'acik',
      'port': 8775,
      'alanlar': ['web'],
      'kuruluAlanlar': ['web'],
    });
    await ac(t, BuCihazEkrani(calisma: c));
    await t.pump();
    expect(find.text('Kurulu: Web sitesi'), findsOneWidget);
    await bas(t, 'Ekle');
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Kuruldu'), findsOneWidget); // Web sitesi seçilemez
    await bas(t, 'Go');
    await bas(t, 'Kur');
    await t.pump(const Duration(milliseconds: 400));
    expect(motor.cagri('kur').single['alanlar'], ['web', 'go']);
    await motor.degistir({
      'is': 'kurulum',
      'adim': 'arac',
      'kurulanAlan': 'go',
      'alanlar': ['web', 'go'],
    });
    await t.pump();
    expect(find.text('Kuruluyor: Go'), findsOneWidget);
    expect(find.text('Çalışıyor'), findsOneWidget); // köprü kapanmadı
    await motor.degistir({
      'is': null,
      'kurulanAlan': null,
      'hata': 'internet yok',
      'hataIsi': 'kurulum',
      'hataAdimi': 'arac',
    });
    await t.pump();
    expect(find.text('internet yok'), findsOneWidget);
    await kapat(t);
  });

  for (final dil in ['tr', 'en']) {
    testWidgets('eski cihazda yalnız bilgisayara bağlanılır ($dil)', (t) async {
      Dil.ayarla(dil);
      motor.durum = {'destek': false};
      Calisma.tsIcDene = false;
      final (c, _) = await calisma();
      final bitti = <int>[];
      await ac(t, IlkKurulum(calisma: c, bitti: () => bitti.add(1)));
      expect(find.textContaining('Termux'), findsNothing);
      expect(find.textContaining('Android 10'), findsOneWidget);
      await kare(t, 'eski_$dil');
      await t.enterText(find.byType(TextField), 'ofis.tail1.ts.net');
      await bas(t, dil == 'tr' ? 'Bağlan' : 'Connect');
      await t.pump(const Duration(milliseconds: 100));
      expect(c.eklenen, ['ofis.tail1.ts.net']);
      expect(c.ayarlar.yerelMotor, 'yok');
      await kapat(t);
      expect(bitti, hasLength(1));
    });
  }

  testWidgets('yer yoksa kurulamaz', (t) async {
    motor.durum = {...motor.durum, 'bos': 2 * _gb};
    final (c, _) = await calisma();
    await ac(t, IlkKurulum(calisma: c, bitti: () {}));
    await bas(t, 'Bu cihaza kur');
    final d = t.widget<FilledButton>(
      find.ancestor(of: find.text('Kur'), matching: find.byType(FilledButton)),
    );
    expect(d.onPressed, isNull);
    await kapat(t);
  });

  testWidgets('Linux kaldırılınca bilgisayar etkin kalır', (t) async {
    final (c, _) = await calisma({
      'yerelMotor': 'linux',
      'kopruProfilleri': '[{"id":"p1","ad":"Ofis","token":"x"}]',
      'etkinProfil': 'p1',
    });
    await motor.degistir({'kurulu': true, 'kopru': 'kapali'});
    await ac(t, BuCihazEkrani(calisma: c));
    await t.scrollUntilVisible(find.text("Linux'u kaldır"), 300);
    await bas(t, "Linux'u kaldır");
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('sohbetlerin önce'), findsOneWidget);
    await bas(t, 'Vazgeç');
    await t.pump(const Duration(milliseconds: 300));
    expect(motor.cagri('kaldir'), isEmpty);
    await bas(t, "Linux'u kaldır");
    await t.pump(const Duration(milliseconds: 300));
    await bas(t, 'Kaldır');
    expect(motor.cagri('kaldir'), hasLength(1));
    await motor.degistir({'is': 'silme'});
    await t.pump();
    await motor.degistir({'is': null, 'kurulu': false});
    await t.pump();
    await t.pump();
    expect(c.ayarlar.yerelMotor, 'yok');
    expect(c.ayarlar.etkinProfil, 'p1');
    expect(c.makineListesi, [('p1', 'Ofis')]);
    expect(c.makinesiz, isFalse);
    await kapat(t);
  });

  group('ekran açık değilken', () {
    Future<void> bekle(WidgetTester t, [int sn = 2]) async {
      for (var i = 0; i < sn * 2; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
    }

    List<Object?> kurulan(_Kopru k) => [
      for (final x in k.istekler)
        if (x.$1 == 'sunucu_kur') x.$2['ajanlar'],
    ];

    testWidgets('köprü durunca ajan kuyrukta bekler, açılınca sürer', (
      t,
    ) async {
      final (c, k) = await calisma({
        'yerelMotor': 'linux',
        'kurulacakAjanlar': <String>['claude'],
      });
      const acik = {'kurulu': true, 'kopru': 'acik', 'port': 8775};
      await motor.degistir(acik);
      await bekle(t);
      expect(kurulan(k), [
        ['claude'],
      ]);
      expect(c.kurulanAjan, 'claude');
      await motor.degistir({'kopru': 'kapali'});
      await bekle(t);
      expect(c.kurulanAjan, isNull); // bildirim de kapanır
      expect(c.ajanHatalari, isEmpty);
      expect(c.ayarlar.kurulacakAjanlar, ['claude']);
      await motor.degistir(acik);
      await bekle(t);
      expect(kurulan(k), hasLength(2));
      k.kurulu.add('claude');
      c.sunucuKurulum['']!.isle({'tur': 'bitti', 'kod': 0});
      await bekle(t);
      expect(c.ayarlar.kurulacakAjanlar, isEmpty);
      c.dispose();
      await bekle(t);
    });

    testWidgets('makine değişirken kurulum bilgisayara gitmez', (t) async {
      final (c, k) = await calisma({
        'yerelMotor': 'linux',
        'kurulacakAjanlar': <String>['claude'],
      });
      final ofis = _Kopru(); // başka anahtar
      c.istemci = ofis;
      await motor.degistir({'kurulu': true, 'kopru': 'acik', 'port': 8775});
      await bekle(t, 8);
      expect(ofis.istekler.where((x) => x.$1.startsWith('sunucu_')), isEmpty);
      c.istemci = k;
      await bekle(t);
      expect(kurulan(k), [
        ['claude'],
      ]);
      c.dispose();
      await bekle(t);
    });

    test('kaldırma bitince Linux seçili kalmaz', () async {
      final (c, _) = await calisma({'yerelMotor': 'linux'});
      await motor.degistir({'kurulu': true, 'is': 'silme'});
      await motor.degistir({'is': null, 'hata': 'Yedek alınamadı'});
      expect(c.ayarlar.yerelMotor, 'linux'); // silinmedi
      await motor.degistir({'is': 'silme', 'hata': null});
      await motor.degistir({'is': null, 'kurulu': false});
      expect(c.ayarlar.yerelMotor, 'yok');
      expect(c.makinesiz, isTrue);
      c.dispose();
    });

    test('kaldırılırken kapanmışsa açılışta düzelir', () async {
      SharedPreferences.setMockInitialValues({'yerelMotor': 'linux'});
      final c = Calisma(await Ayarlar.yukle());
      await c.baslat();
      expect(c.ayarlar.yerelMotor, 'yok');
      expect(motor.cagri('baslat'), isEmpty);
      c.dispose();
    });

    test('köprü değişince yarım aktarım yenisine gitmez', () async {
      final g = await Directory.systemTemp.createTemp('yerel');
      addTearDown(() => g.delete(recursive: true));
      final a = Aktarimlar(
        yol: (_) async => throw const SocketException('kapalı'),
        iste: (_, _, _) async => {},
        klasor: g,
      );
      await a.yukle();
      Aktarim yeni(String id, String makine) => Aktarim(
        id: id,
        makine: makine,
        makineAdi: makine,
        gonder: true,
        ad: 'a.txt',
        hedef: '/home/x',
        dosyalar: [AktarimDosyasi(kaynak: 'yok', ad: 'a.txt')],
      )..hal = AktarimHali.durdu;
      a.liste.addAll([yeni('1', 'yerel'), yeni('2', 'p1')]);
      await a.kopruDegisti('yerel');
      expect(
        [for (final x in a.liste) x.hal],
        [AktarimHali.hata, AktarimHali.durdu],
      );
      a.surdur(a.liste.first); // "Yeniden dene" de yenisine göndermez
      expect(a.liste.first.hal, AktarimHali.hata);
      a.dispose();
    });

    test('bu cihazda köprü yokken bilgisayardan ayrılınmaz', () async {
      final (c, _) = await calisma({
        'yerelMotor': 'yok',
        'kopruProfilleri': '[{"id":"p1","ad":"Ofis","token":"x"}]',
        'etkinProfil': 'p1',
      });
      await c.profilSec(null);
      expect(c.ayarlar.etkinProfil, 'p1');
      // "Durdur"dan sonra Linux yeniden seçilirse açılır.
      YerelMotor.ornek.durduruldu = true;
      await c.yerelMotorSec('linux');
      expect(YerelMotor.ornek.durduruldu, isFalse);
      c.dispose();
    });
  });

  testWidgets('deneme uygulaması bilgisayarın köprüsünü güncellemez', (
    t,
  ) async {
    addTearDown(() => Calisma.denemeSurumu = false);
    for (final (deneme, surum, gider) in [
      (true, '0.79.0', false),
      (true, '0.70.0', false),
      (false, '0.79.0', true),
    ]) {
      Calisma.denemeSurumu = deneme;
      final (c, k) = await calisma({
        'yerelMotor': 'yok',
        'kopruProfilleri': '[{"id":"p1","ad":"Ofis","token":"x"}]',
        'etkinProfil': 'p1',
      });
      k
        ..surum = surum
        ..yetenekler = ['kopru_guncelle'];
      await t.runAsync(() async {
        await c.yenile();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      expect(
        k.istekler.any((x) => x.$1 == 'kopru_guncelle'),
        gider,
        reason: '$deneme $surum',
      );
      await t.pump(const Duration(seconds: 5));
      c.dispose();
    }
  });

  group('bağlantının yolu', () {
    test("girilmişse Atölye'nin kendi Tailscale'inden geçer", () async {
      final (c, k) = await calisma();
      final sunucu = await HttpServer.bind('127.0.0.1', 0);
      sunucu.listen(
        (r) => r.response
          ..write('atolye')
          ..close(),
      );
      addTearDown(() => sunucu.close(force: true));
      haberci.setMockMethodCallHandler(
        kanal,
        (x) async => x.method == 'tsKapi' ? sunucu.port : await motor.yanit(x),
      );
      motor.ts = {'kurulu': true, 'girildi': true, 'bagli': true};
      final eski = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = eski);
      final y = await c.profilYoluBul({
        'ad': 'ofis',
        'ts_adres': 'ofis.tail1.ts.net',
        'token': 'a',
      });
      expect((y.host, y.port, y.token), ('127.0.0.1', sunucu.port, 'a'));
      expect(k.istekler.where((x) => x.$1 == 'ts_ic_kapi'), isEmpty);
    });

    test("Termux'tan girmiş olan onunla sürer", () async {
      SharedPreferences.setMockInitialValues({});
      final c = Calisma(await Ayarlar.yukle());
      c.istemci = _TermuxKoprusu();
      expect((await c.tsIc())?['ad'], 'termux-tel');
      expect(motor.cagri('tsGir'), isEmpty);
      // Termux'ta girilmemişse Atölye'ninki kullanılır.
      c.istemci = _Kopru();
      expect(await c.tsIc(), motor.ts);
      await c.tsIc('gir');
      expect(motor.cagri('tsGir'), hasLength(1));
    });

    test('bu cihazda köprü yokken yalnız bilgisayarlar görünür', () async {
      final (c, _) = await calisma({
        'yerelMotor': 'yok',
        'kopruProfilleri': '[{"id":"p1","ad":"Ofis","token":"x"}]',
        'etkinProfil': 'p1',
      });
      expect(c.makineListesi, [('p1', 'Ofis')]);
      await expectLater(c.yereldeIste('durum'), throwsA(isA<KopruHatasi>()));
      expect(c.makinesiz, isFalse);
    });

    test(
      "iki köprünün portu ayrı; varsayılan Termux'taki gibi kalır",
      () async {
        final (c, _) = await calisma({'port': 8765});
        expect(c.termuxKoprusu, isTrue);
        expect(c.ayarlar.port, 8765);
        c.ayarlar.yerelMotor = 'linux';
        c.ayarlar.port = 8780;
        c.ayarlar.yerelMotor = 'termux';
        expect(c.ayarlar.port, 8765);
      },
    );
  });
}

class _TermuxKoprusu extends _Kopru {
  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> alanlar = const {},
    Duration? sure,
  ]) async => op == 'ts_ic_durum'
      ? {'kurulu': true, 'bagli': true, 'ad': 'termux-tel'}
      : super.iste(op, alanlar, sure);
}
