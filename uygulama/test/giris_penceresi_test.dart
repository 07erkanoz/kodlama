// Ajan girişi: tarayıcıdayken uygulama kapansa da pencere döner, kod girilir.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/giris_penceresi.dart';
import 'package:atolye/ekran/kurulum_ekrani.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/kurulum.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _adres = 'https://ornek.test/oauth';
const _kod = 'ornekkod1234567890#durum0987654321';

/// Köprünün yerine: süren tek giriş.
class _Kopru extends KopruIstemci {
  _Kopru() : super(port: 1, token: 't') {
    durum.value = BaglantiDurumu.bagli;
  }
  final istenen = <String>[];
  Map<String, dynamic> giris = {'var': false};
  Object? kodHatasi;
  void Function(Map<String, dynamic>)? olay;
  String? kod;

  bool kapandi = false;

  @override
  Future<void> kapat() async {
    kapandi = true;
  }

  int say(String op) => istenen.where((x) => x == op).length;

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> alanlar = const {},
    Duration? sure,
  ]) async {
    istenen.add(op);
    if (durum.value != BaglantiDurumu.bagli) {
      throw KopruHatasi('bağlı değil', ulasmadi: true);
    }
    switch (op) {
      case 'giris_baslat':
        giris = {
          'var': true,
          'ajan': alanlar['ajan'],
          'calisiyor': true,
          'url': _adres,
          'kod_iste': true,
          'kimlik': alanlar['kimlik'],
        };
        olay?.call({
          'tur': 'url',
          'ajan': alanlar['ajan'],
          'url': _adres,
          'kimlik': alanlar['kimlik'],
        });
      case 'giris_durum':
        return giris;
      case 'giris_iptal':
        giris = {...giris, 'calisiyor': false, 'basarili': false};
      case 'giris_kod':
        if (kodHatasi case final h?) throw h;
        if (alanlar['kimlik'] != giris['kimlik']) {
          throw KopruHatasi('yerine yenisi başladı');
        }
        kod = alanlar['kod'] as String;
    }
    return {};
  }
}

var _yaziTipi = false;
var _tarayici = 0;

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];

  Future<void> yaziTipi(WidgetTester t) async {
    if (_yaziTipi) return;
    _yaziTipi = true;
    await t.runAsync(() async {
      final y =
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
      for (final (aile, adlar) in const [
        ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']),
        ('MaterialIcons', ['MaterialIcons-Regular.otf']),
      ]) {
        final l = FontLoader(aile);
        for (final ad in adlar) {
          l.addFont(
            Future.value(
              ByteData.sublistView(File('$y/$ad').readAsBytesSync()),
            ),
          );
        }
        await l.load();
      }
    });
  }

  /// Uygulamayı açar; [kayit] verilirse o tercihlerle (yeniden açılış).
  Future<(Calisma, _Kopru, GirisYoneticisi)> ac(
    WidgetTester t, {
    _Kopru? kopru,
    bool yeni = true,
    String dil = 'tr',
    Size boyut = const Size(884, 700),
    double yazi = 1,
  }) async {
    await yaziTipi(t);
    const kanal = MethodChannel('plugins.flutter.io/url_launcher');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanal, (m) async {
      if (m.method == 'launch') _tarayici++;
      return true;
    });
    _tarayici = 0;
    GirisDurumu.pencerede = false;
    Dil.ayarla(dil);
    addTearDown(() => Dil.ayarla('tr'));
    if (yeni) SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final k = kopru ?? _Kopru();
    c.istemci = k;
    k.olay = c.giris.isle;
    c.kopruYetenekleri = {'giris'};
    final gezgin = GlobalKey<NavigatorState>();
    final y = GirisYoneticisi(c, gezgin);
    addTearDown(y.birak);
    t.view.physicalSize = boyut;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RepaintBoundary(
        key: const Key('kare'),
        child: MaterialApp(
          key: UniqueKey(),
          navigatorKey: gezgin,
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
                onPressed: () => girisPenceresi(context, c, 'claude'),
                child: const Text('AÇ'),
              ),
            ),
          ),
        ),
      ),
    );
    return (c, k, y);
  }

  Future<void> adim(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  void pano(WidgetTester t, String? metin) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (m) async => m.method == 'Clipboard.getData' && metin != null
          ? {'text': metin}
          : null,
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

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

  for (final dil in ['tr', 'en']) {
    final gonder = dil == 'tr' ? 'Yapıştır ve gönder' : 'Paste and send';

    testWidgets('$dil: uygulama tarayıcıdayken kapandı, pencere döner', (
      t,
    ) async {
      final (_, k, y) = await ac(t, dil: dil);
      await t.tap(find.text('AÇ'));
      await adim(t);
      expect(find.text(gonder), findsOneWidget);
      // Android uygulamayı kapattı; yeniden açıldı, köprüde giriş sürüyor.
      y.birak();
      final (c2, _, _) = await ac(t, dil: dil, kopru: k, yeni: false);
      expect(find.text(gonder), findsNothing);
      await c2.girisiYokla(); // bağlanınca kendiliğinden çağrılır
      await adim(t);
      expect(find.text(gonder), findsOneWidget);
      expect(_tarayici, 0); // tarayıcı ikinci kez açılmadı
      expect(k.say('giris_baslat'), 1); // yenisi başlamadı: kod geçerli
      await kare(t, 'giris_$dil');
      // panoda kod yok: söylenir; kod gelince tek dokunuş yeter
      pano(t, 'bir şeyler yazıyor');
      await t.tap(find.text(gonder));
      await adim(t);
      expect(k.kod, isNull);
      await kare(t, 'giris_bos_$dil');
      pano(t, ' $_kod\n');
      await t.tap(find.text(gonder));
      await adim(t);
      expect(k.kod, _kod);
      k.giris = {...k.giris, 'calisiyor': false, 'basarili': true};
      await c2.girisiYokla();
      await t.pump(const Duration(seconds: 2));
      await adim(t);
      expect(find.byType(AlertDialog), findsNothing);
      expect(c2.ayarlar.surenGiris, isNull);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('pencere kapandıysa öne gelince ya da düğmeyle geri gelir', (
    t,
  ) async {
    final (c, k, _) = await ac(t);
    await t.tap(find.text('AÇ'));
    await adim(t);
    void kapat() => t
        .state<NavigatorState>(find.byType(Navigator).first)
        .popUntil((r) => r.isFirst);
    kapat(); // bildirimden ya da widget'tan başka sayfaya gidildi
    await adim(t);
    expect(find.byType(AlertDialog), findsNothing);
    await t.tap(find.text('AÇ'));
    await adim(t);
    expect(find.byType(AlertDialog), findsOneWidget);
    kapat();
    await adim(t);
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
    await adim(t);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(k.say('giris_baslat'), 1);
    // vazgeçince bir daha açılmaz
    await t.tap(find.text('İptal'));
    await adim(t);
    await c.girisiYokla();
    await adim(t);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('eski girişin iptali yenisini kapatmaz; kopukken kod durur', (
    t,
  ) async {
    final (c, k, _) = await ac(t);
    await t.tap(find.text('AÇ'));
    await adim(t);
    // Eski köprü, durdurulan önceki girişin sonucunu da yollar.
    c.giris.isle({
      'tur': 'bitti',
      'ajan': 'claude',
      'basarili': false,
      'hata': 'İptal edildi.',
    });
    await c.girisiYokla();
    await adim(t);
    expect(find.text('Yapıştır ve gönder'), findsOneWidget);
    // bağlantı kopukken: kod kutuda kalır, bağlanınca yeniden gider
    k.kodHatasi = KopruHatasi('koptu', ulasmadi: true);
    await t.enterText(find.byType(TextField), _kod);
    await t.pump();
    await t.tap(find.text('Gönder'));
    await adim(t);
    expect(find.textContaining('Yeniden gönder'), findsOneWidget);
    expect(find.text(_kod), findsOneWidget);
    k.kodHatasi = null;
    await t.tap(find.text('Gönder'));
    await adim(t);
    expect(k.kod, _kod);
    // köprü yeniden başladı: giriş bitti denir, takılı kalmaz
    k.giris = {'var': false};
    await c.girisiYokla();
    await adim(t);
    expect(find.textContaining('yarıda kesildi'), findsOneWidget);
    await t.tap(find.text('Yeniden dene'));
    await adim(t);
    expect(find.text('Yapıştır ve gönder'), findsOneWidget);
  });

  testWidgets('başka cihazın girişi ve eski kod karışmaz', (t) async {
    final (c, k, _) = await ac(t);
    await t.tap(find.text('AÇ'));
    await adim(t);
    // Kod bağlantıyı beklerken baştan başlandı: eski kod yenisine gitmez.
    k.durum.value = BaglantiDurumu.kapali;
    await t.enterText(find.byType(TextField), _kod);
    await t.pump();
    await t.tap(find.text('Gönder'));
    await t.pump();
    k.durum.value = BaglantiDurumu.bagli;
    await t.tap(find.text('Baştan başla'));
    await adim(t);
    expect(k.kod, isNull);
    expect(find.text('Yapıştır ve gönder'), findsOneWidget);
    // Başka cihaz aynı köprüde yeni giriş başlattı: onun adresi gösterilmez.
    k.giris = {...k.giris, 'kimlik': 'baska', 'url': 'https://baska.test'};
    k.olay!({
      'tur': 'url',
      'ajan': 'claude',
      'url': 'https://baska.test',
      'kimlik': 'baska',
    });
    expect(c.giris.url, _adres);
    await c.girisiYokla();
    await adim(t);
    expect(c.giris.url, _adres);
    expect(find.textContaining('yarıda kesildi'), findsOneWidget);
  });

  testWidgets('yanıt kaybolur, bağlantı geç gelirse giriş unutulmaz', (
    t,
  ) async {
    final (c, k, _) = await ac(t);
    await t.tap(find.text('AÇ'));
    await adim(t);
    k.durum.value = BaglantiDurumu.kapali;
    expect(await c.girisiYokla(), GirisYoklama.bilinmiyor);
    expect(c.ayarlar.surenGiris, isNotNull);
    t
        .state<NavigatorState>(find.byType(Navigator).first)
        .popUntil((r) => r.isFirst);
    await adim(t);
    await t.tap(find.text('AÇ')); // kopukken: yenisi başlatılmaz
    await adim(t);
    expect(find.text('Yapıştır ve gönder'), findsOneWidget);
    expect(k.say('giris_baslat'), 1);
  });

  testWidgets('başka makinenin ayarlarından başlatılan giriş de döner', (
    t,
  ) async {
    final (c, _, y) = await ac(t);
    y.birak();
    c.ayarlar.kopruProfilleri = [
      {'id': 'p1', 'ad': 'ofis', 'token': 'x'},
    ];
    c.ayarlar.surenGiris = {
      'makine': 'p1',
      'ajan': 'claude',
      'sunucu': null,
      'kimlik': 'k1',
      'zaman': DateTime.now().millisecondsSinceEpoch,
    };
    // Öteki makineye bağlı ayrı çalışma: etkin makinesi p1.
    SharedPreferences.setMockInitialValues({
      'flutter.kopruProfilleri': '[{"id":"p1","ad":"ofis","token":"x"}]',
      'flutter.etkinProfil': 'p1',
    });
    final oteki = Calisma(await Ayarlar.yukle());
    final k2 = _Kopru()
      ..giris = {
        'var': true,
        'ajan': 'claude',
        'calisiyor': true,
        'url': _adres,
        'kod_iste': true,
        'kimlik': 'k1',
      };
    oteki.istemci = k2;
    oteki.ayarlar.surenGiris = c.ayarlar.surenGiris;
    var baglandi = 0;
    final gezgin = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      MaterialApp(key: UniqueKey(), navigatorKey: gezgin, home: const Text('')),
    );
    final y2 = GirisYoneticisi(
      c,
      gezgin,
      baglan: (m) {
        expect(m, 'p1');
        baglandi++;
        return oteki;
      },
    );
    addTearDown(y2.birak);
    c.basladiSay();
    c.basladiSay();
    expect(baglandi, 1);
    await oteki.girisiYokla();
    await adim(t);
    expect(find.text('Yapıştır ve gönder'), findsOneWidget);
    await t.enterText(find.byType(TextField), _kod);
    await t.pump();
    await t.tap(find.text('Gönder'));
    await adim(t);
    expect(k2.kod, _kod);
    // Vazgeçilince ayrı bağlantı da kapanır.
    c.ayarlar.surenGiris = null; // gerçekte iki çalışma aynı kaydı paylaşır
    await t.tap(find.text('İptal'));
    await adim(t);
    await t.pump(const Duration(seconds: 2));
    expect(k2.kapandi, isTrue);
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('ilk kurulumda uygulama kapandıysa giriş adımına dönülür', (
    t,
  ) async {
    final (c, _, y) = await ac(t);
    y.birak();
    c.ayarlar.surenGiris = {
      'makine': 'yerel',
      'ajan': 'claude',
      'kimlik': 'k1',
      'zaman': DateTime.now().millisecondsSinceEpoch,
    };
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: KurulumEkrani(calisma: c, bitti: () {}),
      ),
    );
    await t.pump();
    expect(find.text('Bitti, başla'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('vazgeçilen ya da başka makineye kalan kod gitmez', (t) async {
    final (c, k, _) = await ac(t);
    await t.tap(find.text('AÇ'));
    await adim(t);
    k.durum.value = BaglantiDurumu.kapali;
    await t.enterText(find.byType(TextField), _kod);
    await t.pump();
    await t.tap(find.text('Gönder'));
    await t.pump();
    // Beklerken başka makineye geçildi.
    c.ayarlar.surenGiris = {...c.ayarlar.surenGiris!, 'makine': 'p1'};
    k.durum.value = BaglantiDurumu.bagli;
    await adim(t);
    expect(k.kod, isNull);
    expect(find.textContaining('Başka makineye'), findsOneWidget);
    expect(find.text(_kod), findsOneWidget);
    c.ayarlar.surenGiris = {...c.ayarlar.surenGiris!, 'makine': 'yerel'};
    // Beklerken vazgeçildi.
    k.durum.value = BaglantiDurumu.kapali;
    await t.pump();
    await t.tap(find.text('Gönder'));
    await t.pump();
    await t.tap(find.text('İptal'));
    k.durum.value = BaglantiDurumu.bagli;
    await adim(t);
    expect(k.kod, isNull);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('eski köprüde başka cihazın girişi bizim sanılmaz', (t) async {
    final (c, k, y) = await ac(t);
    await t.tap(find.text('AÇ'));
    await adim(t);
    k.giris = {...k.giris}..remove('kimlik');
    expect(await c.girisiYokla(), GirisYoklama.suruyor); // burada başlatıldı
    y.birak();
    final (c2, _, _) = await ac(t, kopru: k, yeni: false);
    expect(await c2.girisiYokla(), GirisYoklama.yok);
    await adim(t);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('süresi dolan giriş takılı kalmaz, yarıda çıkılan açılmaz', (
    t,
  ) async {
    final (c, k, _) = await ac(t);
    await t.tap(find.text('AÇ'));
    await adim(t);
    c.ayarlar.surenGiris = {
      ...c.ayarlar.surenGiris!,
      'zaman': DateTime.now().millisecondsSinceEpoch - 20 * 60 * 1000,
    };
    await c.girisiYokla();
    await adim(t);
    expect(find.textContaining('Süre doldu'), findsOneWidget);
    // eski köprü: başka cihazın başlattığı giriş adresinden anlaşılır
    await t.tap(find.text('Yeniden dene'));
    await adim(t);
    k.olay!({'tur': 'url', 'ajan': 'claude', 'url': 'https://baska.test'});
    expect(c.giris.url, _adres);
    k.giris = {...k.giris, 'url': 'https://baska.test'}..remove('kimlik');
    expect(await c.girisiYokla(), GirisYoklama.yok);
    await adim(t);
    expect(find.textContaining('yarıda kesildi'), findsOneWidget);
  });

  testWidgets('dar ekranda ve büyük yazıda taşmaz', (t) async {
    for (final (en, yazi) in [(320.0, 1.0), (344.0, 1.6), (344.0, 2.0)]) {
      for (final dil in ['tr', 'en']) {
        await ac(t, dil: dil, boyut: Size(en, 740), yazi: yazi);
        await t.tap(find.text('AÇ'));
        await adim(t);
        expect(t.takeException(), isNull, reason: '$en $yazi $dil');
        await kare(t, 'giris_${en.toInt()}_${yazi}_$dil');
      }
    }
  });
}
