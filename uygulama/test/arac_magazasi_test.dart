import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atolye/arayuz/arac_kartlari.dart';
import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/araclar_ekrani.dart';
import 'package:atolye/ekran/ayarlar_ekrani.dart';
import 'package:atolye/model/arac_magazasi.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/model/zaman_yazisi.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/donus_dinleyici.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Köprünün araç işlemleri: istenenleri tutar, listeyi [araclar]'dan verir.
class SahteKopru extends KopruIstemci {
  SahteKopru() : super(port: 1, token: 't');
  final istenen = <(String, Map<String, dynamic>)>[];
  String? ret; // arac_ekle bu hatayla reddedilir
  List<Map<String, dynamic>> araclar = [], isler = [];
  List<String> ajanlar = ['claude', 'codex'];
  Map<String, dynamic> durumYaniti = {};

  List<String> get isimler => [for (final (op, _) in istenen) op];

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> params = const {},
  ]) async {
    istenen.add((op, params));
    if (op == 'arac_ekle' && ret != null) throw Exception(ret);
    if (op == 'durum') return durumYaniti;
    return op == 'arac_liste'
        ? {'araclar': araclar, 'ajanlar': ajanlar, 'isler': isler, 'hata': null}
        : {};
  }
}

class SahteCalisma extends Calisma {
  SahteCalisma(super.ayarlar, this.kopru) {
    istemci = kopru;
  }
  final SahteKopru kopru;
  final akis = StreamController<Map<String, dynamic>>.broadcast(sync: true);
  @override
  Stream<Map<String, dynamic>> get olaylar => akis.stream;

  /// Gerçeği bu bilgisayarda çalışan köprüyü yeniden başlatırdı.
  @override
  Future<bool> kopruyuGuncelle() async => false;
}

Future<SahteCalisma> kur() async {
  SharedPreferences.setMockInitialValues({});
  return SahteCalisma(await Ayarlar.yukle(), SahteKopru());
}

Map<String, dynamic> ekli(
  String ad, {
  String claude = 'hazir',
  String? codex = 'hazir',
  String? url = '',
  List<String> komut = const [],
}) => {
  'ad': ad,
  // boşsa mağazadakinin adresi
  'url': url == ''
      ? hazirAraclar.where((h) => h.ad == ad).firstOrNull?.url
      : url,
  'komut': komut,
  'ajanlar': {
    'claude': {'durum': claude, 'acik': true},
    if (codex != null) 'codex': {'durum': codex, 'acik': true},
  },
};

Map<String, dynamic> girisOlayi(
  String ad,
  String? kimlik,
  int kapi, {
  String ajan = 'claude',
  int sira = 1,
}) => {
  'ev': 'magaza',
  'hazir': true,
  'ad': ad,
  'kimlik': kimlik,
  'durum': 'giris',
  'ajan': ajan,
  'url': 'https://hesap.ornek/yetki?ajan=$ajan',
  'kapi': kapi,
  'yol': '/callback',
  'adim': sira,
  'sira': 1842, // olayın genel numarası
  'toplam': 2,
  'hata': null,
};

Future<int> bosKapi() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final k = s.port;
  await s.close();
  return k;
}

Future<(int, String)> tarayici(String adres) async {
  final c = HttpClient();
  try {
    final y = await (await c.getUrl(Uri.parse(adres))).close();
    return (y.statusCode, await utf8.decodeStream(y));
  } finally {
    c.close(force: true);
  }
}

void main() {
  tearDown(() => Dil.ayarla('tr'));

  group('giriş', () {
    // Test bağı ağı kapatır; burada yerel kapıya gerçekten bağlanılır.
    setUp(() => HttpOverrides.global = null);

    test('iki ajana sırayla: sayfa açılır, dönüş köprüye iletilir', () async {
      final c = await kur();
      final acilan = <Uri>[];
      final m = AracMagazasi(c, tarayici: (u) async => acilan.add(u));
      final biten = <(String, bool)>[];
      m.hazirOldu = (ad, {required hazir}) => biten.add((ad, hazir));
      await m.ekle('sentry', url: 'https://mcp.sentry.dev/mcp');
      final (op, p) = c.kopru.istenen.last;
      expect(op, 'arac_ekle');
      expect(p['url'], 'https://mcp.sentry.dev/mcp');
      expect(p.containsKey('komut'), isFalse);
      final kimlik = p['kimlik'] as String;

      for (final (i, ajan) in ['claude', 'codex'].indexed) {
        final kapi = await bosKapi();
        c.akis.add(girisOlayi('sentry', kimlik, kapi, ajan: ajan, sira: i + 1));
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(acilan.last.queryParameters['ajan'], ajan);
        expect(acilan, hasLength(i + 1));
        // başka adresler (simge, yabancı yol) köprüye gitmez
        expect((await tarayici('http://127.0.0.1:$kapi/favicon.ico')).$1, 404);
        expect((await tarayici('http://127.0.0.1:$kapi/callback')).$1, 404);
        final (kod, sayfa) = await tarayici(
          'http://localhost:$kapi/callback?code=a%2Fb&state=s',
        );
        expect(kod, 200);
        expect(sayfa, contains('dönebilirsin'));
        final donusler = [
          for (final (op, p) in c.kopru.istenen)
            if (op == 'arac_donus') p,
        ];
        expect(donusler, hasLength(i + 1));
        expect(
          donusler.last['adres'],
          'http://localhost:$kapi/callback?code=a%2Fb&state=s',
        );
      }
      c.akis.add({
        'ev': 'magaza',
        'hazir': true,
        'ad': 'sentry',
        'kimlik': kimlik,
        'durum': 'hazir',
      });
      expect(biten, [('sentry', true)]);
      expect(m.isler, isEmpty);
      m.dispose();
    });

    test('başka cihazın başlattığı giriş burada sayfa açmaz', () async {
      final c = await kur();
      final acilan = <Uri>[];
      final m = AracMagazasi(c, tarayici: (u) async => acilan.add(u));
      c.akis.add(girisOlayi('notion', 'baskasi', await bosKapi()));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(acilan, isEmpty);
      expect(m.isler['notion']!.suruyor, isTrue);
      // satırına dokununca bu cihazda da açılabilir
      await m.girisiAc('notion');
      expect(acilan, hasLength(1));
      m.dispose();
    });

    test('iki araç: biri bitince ötekinin girişi kesilmez, sırayla', () async {
      final c = await kur();
      final acilan = <Uri>[];
      final m = AracMagazasi(c, tarayici: (u) async => acilan.add(u));
      await m.ekle('sentry', url: 'https://a');
      await m.ekle('notion', url: 'https://b');
      await m.ekle('context7', url: 'https://c');
      final kimlik = c.kopru.istenen.last.$2['kimlik'] as String;
      final (k1, k2) = (await bosKapi(), await bosKapi());
      c.akis.add(girisOlayi('sentry', kimlik, k1));
      c.akis.add(girisOlayi('notion', kimlik, k2, ajan: 'codex'));
      // sohbetteki ajanın komut olayı da "arac"tır, mağazayı ilgilendirmez
      c.akis.add({'ev': 'arac', 'aid': '1', 'ad': 'Komut', 'oturum': 'o'});
      c.kopru.isler = [
        girisOlayi('sentry', kimlik, k1),
        girisOlayi('notion', kimlik, k2, ajan: 'codex'),
      ];
      c.akis.add({
        'ev': 'magaza',
        'hazir': true,
        'ad': 'context7',
        'kimlik': kimlik,
        'durum': 'hazir',
      });
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(acilan, hasLength(1), reason: 'ikinci giriş sırasını bekler');
      expect(
        (await tarayici('http://127.0.0.1:$k1/callback?code=1')).$1,
        200,
        reason: 'Sentry girişi hâlâ bekliyor',
      );
      c.kopru.isler = [girisOlayi('notion', kimlik, k2, ajan: 'codex')];
      c.akis.add({
        'ev': 'magaza',
        'hazir': true,
        'ad': 'sentry',
        'kimlik': kimlik,
        'durum': 'hazir',
      });
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(acilan, hasLength(2));
      expect((await tarayici('http://127.0.0.1:$k2/callback?code=1')).$1, 200);
      // hat koptu, köprü yeniden başladı: giriş artık yok, dinleyici kapanır
      c.kopru.isler = [];
      await m.yukle();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await expectLater(
        tarayici('http://127.0.0.1:$k2/callback?code=1'),
        throwsA(isA<SocketException>()),
      );
      m.dispose();
    });

    test('sayfadan çıkıp dönünce yeniden açılan giriş sürer', () async {
      final c = await kur();
      c.kopru.isler = [girisOlayi('sentry', 'eski-sayfa', await bosKapi())];
      final acilan = <Uri>[];
      final m = AracMagazasi(c, tarayici: (u) async => acilan.add(u));
      await m.yukle();
      expect(acilan, isEmpty);
      await m.girisiAc('sentry');
      c.akis.add(
        girisOlayi('sentry', 'eski-sayfa', await bosKapi(), ajan: 'codex'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(acilan, hasLength(2), reason: 'Codex girişi kendiliğinden açılır');
      m.dispose();
    });

    test(
      'aynı girişe üst üste dokununca tek sayfa açılır ve dinlenir',
      () async {
        final c = await kur();
        final kapi = await bosKapi();
        c.kopru.isler = [girisOlayi('sentry', 'x', kapi)];
        final acilan = <Uri>[];
        final m = AracMagazasi(c, tarayici: (u) async => acilan.add(u));
        await m.yukle();
        await Future.wait([m.girisiAc('sentry'), m.girisiAc('sentry')]);
        expect(acilan, hasLength(1));
        expect(
          (await tarayici('http://127.0.0.1:$kapi/callback?code=1')).$1,
          200,
        );
        m.dispose();
      },
    );

    test(
      'vazgeçerken kapanan sayfa sıradaki girişi dinlemeye başlamaz',
      () async {
        final c = await kur();
        final acilan = <Uri>[];
        final m = AracMagazasi(c, tarayici: (u) async => acilan.add(u));
        await m.ekle('sentry', url: 'https://a');
        await m.ekle('notion', url: 'https://b');
        final kimlik = c.kopru.istenen.last.$2['kimlik'] as String;
        final (k1, k2) = (await bosKapi(), await bosKapi());
        c.akis.add(girisOlayi('sentry', kimlik, k1));
        c.akis.add(girisOlayi('notion', kimlik, k2, ajan: 'codex'));
        await Future<void>.delayed(const Duration(milliseconds: 80));
        final vazgec = m.vazgec('sentry');
        m.dispose();
        await vazgec;
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(acilan, hasLength(1));
        await (await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          k2,
        )).close();
      },
    );

    test(
      'hat kopukken biten iş, sonra başka cihazda açılınca bizim sayılmaz',
      () async {
        final c = await kur();
        final acilan = <Uri>[];
        final m = AracMagazasi(c, tarayici: (u) async => acilan.add(u));
        await m.ekle('sentry', url: 'https://a');
        await m.yukle(); // köprüde artık yok
        c.akis.add(girisOlayi('sentry', 'baska-cihaz', await bosKapi()));
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(acilan, isEmpty);
        m.dispose();
      },
    );

    test('dolu olan dönüş kapısı boşalınca yeniden denenir', () async {
      final c = await kur();
      final dolu = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final kapi = dolu.port;
      c.kopru.isler = [girisOlayi('sentry', 'x', kapi)];
      final m = AracMagazasi(c, tarayici: (_) async {});
      await m.yukle();
      await m.girisiAc('sentry');
      await dolu.close();
      await m.girisiAc('sentry');
      expect(
        (await tarayici('http://127.0.0.1:$kapi/callback?code=1')).$1,
        200,
      );
      m.dispose();
    });

    test('bağlantı gelince liste yenilenir', () async {
      final c = await kur();
      final m = AracMagazasi(c, tarayici: (_) async {});
      await m.yukle();
      final n = c.kopru.istenen.length;
      c.kopru.durum.value = BaglantiDurumu.bagli;
      c.notifyListeners();
      await Future<void>.delayed(Duration.zero);
      expect(c.kopru.istenen.length, greaterThan(n));
      m.dispose();
    });

    test('açılırken kapatılan dinleyici kapıyı tutmaz', () async {
      final d = DonusDinleyici();
      final kapi = await bosKapi();
      final acis = d.ac(kapi, '/callback', (_) async {}, sayfa: '');
      await d.kapat();
      expect(await acis, isFalse);
      await (await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        kapi,
      )).close();
      // üst üste iki açış: sonuncusu dinler
      final kapi2 = await bosKapi();
      final ilk = d.ac(kapi, '/callback', (_) async {}, sayfa: '');
      final son = d.ac(kapi2, '/callback', (_) async {}, sayfa: '');
      expect(await ilk, isFalse);
      expect(await son, isTrue);
      await d.kapat();
    });

    test('kapıda bekleyen program bu cihazdaysa araya girilmez', () async {
      final cli = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cli.listen(
        (i) => i.response
          ..write('cli')
          ..close(),
      );
      final d = DonusDinleyici();
      expect(
        await d.ac(cli.port, '/callback', (_) async {}, sayfa: ''),
        isFalse,
      );
      expect(
        (await tarayici('http://127.0.0.1:${cli.port}/callback?a=1')).$2,
        'cli',
      );
      await d.kapat();
      await cli.close(force: true);
      // yalnız IPv6'da bekleyen program: IPv4 kapısı da tutulmaz
      final cli6 = await Process.start('python3', [
        '-c',
        'import socket, time\n'
            's = socket.socket(socket.AF_INET6)\n'
            's.bind(("::1", 0)); s.listen()\n'
            'print(s.getsockname()[1], flush=True); time.sleep(30)',
      ]);
      addTearDown(cli6.kill);
      final kapi6 = int.parse(
        String.fromCharCodes(await cli6.stdout.first).trim(),
      );
      expect(await d.ac(kapi6, '/callback', (_) async {}, sayfa: ''), isFalse);
      await (await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        kapi6,
      )).close();
      await d.kapat();
    });
  });

  group('sayfa', () {
    Future<(SahteCalisma, AracMagazasi)> ac(
      WidgetTester t, {
      double en = 400,
      double yazi = 1,
      void Function(SahteKopru k)? hazirla,
      Set<String> ekYetenek = const {},
    }) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = Size(en, 5200);
      addTearDown(t.view.reset);
      final c = await kur();
      hazirla?.call(c.kopru);
      c.kopruYetenekleri = {...ekYetenek};
      final m = AracMagazasi(c, tarayici: (_) async {}, dinleyici: _Sessiz());
      await t.pumpWidget(
        MaterialApp(
          theme: Tema.koyu(),
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: yazi,
            maxScaleFactor: yazi,
            child: AraclarEkrani(calisma: c, magaza: m),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      return (c, m);
    }

    // Önerilen 4 + sekiz türün her birinden 3
    const ilkBakista = 28;

    test('katalog: adlar tek, türler tanımlı, adresler https', () {
      final l = hazirAraclar;
      expect({for (final h in l) h.ad}.length, l.length);
      expect({for (final h in l) h.tur}, {for (final (t, _) in aracTurleri) t});
      expect({for (final h in l) h.ad}, containsAll(onerilenler));
      for (final h in l) {
        expect(h.ad, matches(r'^[A-Za-z0-9_.-]{1,64}$'));
        expect([h.url, h.komut, h.belge].nonNulls, hasLength(1), reason: h.ad);
        if (h.url case final u?) expect(u, startsWith('https://'));
      }
      // Fiyatı sayfasından kesin anlaşılmayan iki araç etiketsizdir.
      expect(
        {
          for (final h in l)
            if (h.ucret == null) h.ad,
        },
        {'scenario', 'canva'},
      );
      Dil.ayarla('en');
      final en = {for (final h in hazirAraclar) h.ad: h.aciklama};
      for (final h in l) {
        expect(en[h.ad], isNot(h.aciklama), reason: 'çevrilmemiş: ${h.ad}');
      }
    });

    testWidgets('tür seçimi, arama ve sırada bekleyen giriş', (t) async {
      final (c, _) = await ac(t);
      expect(find.text('Runway'), findsNothing);
      await t.tap(find.text('4 araç daha').first); // Görsel ve ses
      await t.pumpAndSettle();
      expect(find.text('Runway'), findsOneWidget);
      expect(find.text('Tripo 3D'), findsNothing);
      expect(find.text('Figma'), findsNothing);
      for (final (ara, bulunan) in [
        ('tripo3d', 'Tripo 3D'), // boşluk ve tür fark etmez
        ('abonelik', 'RevenueCat'),
        ('jira', 'Jira'),
      ]) {
        await t.enterText(find.byType(TextField), ara);
        await t.pump();
        expect(find.text(bulunan), findsOneWidget, reason: ara);
      }
      // tür adıyla bulunan araç, eklenmeye başlayınca da görünür kalır
      await t.enterText(find.byType(TextField), 'ödeme');
      await t.pump();
      await t.tap(find.text('Ekle').first); // iyzico
      await t.pump();
      expect(c.kopru.istenen.last.$2['belge'], 'iyzico');
      expect(find.text('Ekleniyor…'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'böyle bir şey yok');
      await t.pump();
      expect(find.textContaining('Bu adla araç yok'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'tripo3d');
      await t.pump();
      await t.tap(find.text('Ekle'));
      await t.pump();
      final (op, p) = c.kopru.istenen.last;
      expect(op, 'arac_ekle');
      expect(p['url'], 'https://msapi.tripo3d.ai/mcp');
      c.akis.add({
        'ev': 'magaza',
        'hazir': true,
        'ad': 'tripo',
        'kimlik': p['kimlik'],
        'durum': 'sirada',
      });
      await t.pump();
      expect(find.text('Sırada: önce açık girişi bitir.'), findsOneWidget);
      expect(find.text('Vazgeç'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('ücretsiz süzgeci ve nasıl çalıştığı', (t) async {
      await ac(t);
      expect(find.text('Ajanlarına yeni beceriler ekle'), findsOneWidget);
      expect(find.text('Sohbette iste'), findsOneWidget);
      expect(find.text('Ücretli'), findsWidgets);
      await t.tap(find.widgetWithText(ChoiceChip, 'Ücretsiz'));
      await t.pumpAndSettle();
      expect(find.text('Ücretli'), findsNothing);
      expect(find.text('Satıştan komisyon'), findsNothing);
      expect(find.text('Tripo 3D'), findsNothing);
      expect(find.text('Poly Haven'), findsOneWidget);
      expect(
        find.text('Ekle'),
        findsNWidgets(hazirAraclar.where((h) => h.bedava).length),
      );
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('ayarlarda kendi satırı; eski köprüde nedeni yazar', (t) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(400, 1400);
      addTearDown(t.view.reset);
      final c = await kur();
      c.kopru.durumYaniti = {'surum': '0.75.0', 'yetenekler': <String>[]};
      c.istemci.durum.value = BaglantiDurumu.bagli;
      await t.pumpWidget(
        MaterialApp(
          theme: Tema.koyu(),
          home: AyarlarEkrani(calisma: c),
        ),
      );
      expect(find.text('Bağlı uygulamalar'), findsOneWidget);
      await t.tap(find.text('Araç mağazası'));
      await t.pumpAndSettle();
      expect(find.textContaining('köprü 0.75.0'), findsOneWidget);
      expect(find.text('Köprüyü güncelle'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      c.kopru.durumYaniti = {
        'surum': Calisma.gerekenKopruSurumu,
        'yetenekler': ['araclar'],
      };
      await c.yenile();
      await t.pump();
      await t.tap(find.text('Araç mağazası'));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(AraclarEkrani), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    });

    testWidgets('ekle, giriş, hazır, kaldır', (t) async {
      final (c, _) = await ac(t);
      expect(find.text('Önerilen'), findsOneWidget);
      expect(find.text('Araçların'), findsNothing);
      expect(find.text('Ekle'), findsNWidgets(ilkBakista));
      await t.tap(find.text('Ekle').at(1)); // Sentry
      await t.pump();
      expect(find.text('Ekleniyor…'), findsOneWidget);
      final kimlik = c.kopru.istenen.last.$2['kimlik'] as String;
      c.akis.add(girisOlayi('sentry', kimlik, 5));
      await t.pump();
      expect(
        find.text('Tarayıcıda hesabına gir… (Claude 1/2)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('kod ya da adres yapıştırmazsın'),
        findsOneWidget,
      );
      expect(find.textContaining('Adresini yapıştır'), findsNothing);
      await t.pump(const Duration(seconds: 26));
      await t.tap(find.textContaining('Adresini yapıştır'));
      await t.pumpAndSettle();
      await t.enterText(
        find.byType(TextField).last,
        'http://localhost:5/callback?code=1 ',
      );
      await t.tap(find.text('Tamam'));
      await t.pumpAndSettle();
      expect(c.kopru.istenen.last.$1, 'arac_donus');
      expect(
        c.kopru.istenen.last.$2['adres'],
        'http://localhost:5/callback?code=1',
      );
      c.kopru.araclar = [ekli('sentry')];
      c.akis.add({
        'ev': 'magaza',
        'hazir': true,
        'ad': 'sentry',
        'kimlik': kimlik,
        'durum': 'hazir',
      });
      await t.pump();
      await t.pump();
      expect(find.text('Hazır · Claude, Codex'), findsOneWidget);
      expect(
        find.text('Sentry hazır. Yeni sohbetlerde kullanılır.'),
        findsOneWidget,
      );
      await t.tap(find.byIcon(Icons.more_vert_rounded));
      await t.pumpAndSettle();
      await t.tap(find.text('Kaldır'));
      await t.pumpAndSettle();
      c.kopru.araclar = [];
      await t.tap(find.text('Kaldır'));
      await t.pumpAndSettle();
      expect(c.kopru.isimler, contains('arac_sil'));
      expect(find.text('Ekle'), findsNWidgets(ilkBakista));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('yeni araçlar eski köprüde eklenmez, nedeni yazar', (t) async {
      for (final yeni in [false, true]) {
        final (c, _) = await ac(t, ekYetenek: {if (yeni) 'oyun_araclari'});
        final tur = find.text('Oyun ve 3B').first;
        await t.ensureVisible(tur);
        await t.tap(tur);
        await t.pumpAndSettle();
        expect(
          find.text('Köprüyü güncelleyince kullanılabilir.'),
          yeni ? findsNothing : findsNWidgets(4),
        );
        expect(c.kopru.isimler, isNot(contains('arac_ekle')));
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('başarısız ekleme nedeniyle kendi yerinde durur', (t) async {
      final (c, _) = await ac(t);
      await t.tap(find.text('Ekle').at(1));
      c.kopru.isler = [
        {
          'ad': 'sentry',
          'hazir': true,
          'durum': 'hata',
          'hata': 'access_denied',
        },
      ];
      c.akis.add({
        'ev': 'magaza',
        'hazir': true,
        'ad': 'sentry',
        'kimlik': c.kopru.istenen.last.$2['kimlik'],
        'durum': 'hata',
        'hata': 'access_denied',
      });
      await t.pump();
      await t.pump();
      expect(find.text('access_denied'), findsOneWidget);
      expect(find.text('Ekle'), findsNWidgets(ilkBakista));
      expect(find.text('Araçların'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('hesap isteyen ajan ve eksik ajan tamamlanır', (t) async {
      final (c, _) = await ac(
        t,
        hazirla: (k) => k.araclar = [
          ekli('notion', codex: 'giris'),
          ekli('yerel', url: null, komut: ['uvx', 'x'], codex: null),
          ekli('sentry', claude: 'giris', codex: null),
          ekli(
            'godot',
            url: null,
            komut: ['/eski/python3', 'x', '--belge-mcp', 'godot'],
            codex: null,
          ),
        ],
      );
      expect(find.text('Hesap istiyor · Codex'), findsOneWidget);
      await t.tap(find.text('Gir').first);
      await t.pump();
      expect(c.kopru.istenen.last.$1, 'arac_ekle');
      expect(c.kopru.istenen.last.$2['ad'], 'notion');
      expect(c.kopru.istenen.last.$2['ajanlar'], ['codex']);
      // giriş, aracı bulunmadığı ajana eklemez
      await t.tap(find.text('Gir').last);
      await t.pump();
      expect(c.kopru.istenen.last.$2['ad'], 'sentry');
      expect(c.kopru.istenen.last.$2['ajanlar'], ['claude']);
      // köprünün kendi aracı: komutu yeniden kurulur, eski yol gönderilmez
      await t.tap(find.byIcon(Icons.more_vert_rounded).last);
      await t.pumpAndSettle();
      await t.tap(find.text('Şuna da ekle: Codex'));
      await t.pumpAndSettle();
      expect(c.kopru.istenen.last.$2['belge'], 'godot');
      expect(c.kopru.istenen.last.$2.containsKey('komut'), isFalse);
      expect(c.kopru.istenen.last.$2['ajanlar'], ['codex']);
      await t.tap(find.byIcon(Icons.more_vert_rounded).at(1));
      await t.pumpAndSettle();
      await t.tap(find.text('Şuna da ekle: Codex'));
      await t.pumpAndSettle();
      expect(c.kopru.istenen.last.$2['komut'], ['uvx', 'x']);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('mağazadakiyle aynı adı taşıyan kendi aracı karışmaz', (
      t,
    ) async {
      final (c, m) = await ac(
        t,
        hazirla: (k) => k.araclar = [
          ekli('iyzico', url: null, komut: ['uvx', 'benim'], codex: null),
        ],
      );
      expect(find.text('uvx benim'), findsOneWidget);
      expect(
        find.text('Belgelerini okuyup ödemeyi koda ekler'),
        findsNWidgets(2),
      );
      await t.tap(find.byIcon(Icons.more_vert_rounded).last);
      await t.pumpAndSettle();
      await t.tap(find.text('Şuna da ekle: Codex'));
      await t.pumpAndSettle();
      expect(c.kopru.istenen.last.$2['komut'], ['uvx', 'benim']);
      expect(c.kopru.istenen.last.$2['hazir'], false);
      // iki ajanda aynı adla ayrı araçlar: ayrı satır, biri kaldırılınca öteki kalır
      c.kopru.araclar = [
        ekli('iyzico', url: null, komut: ['uvx', 'benim'], codex: null),
        {
          'ad': 'iyzico',
          'url': null,
          'komut': ['python3', 'x', '--belge-mcp', 'iyzico'],
          'ajanlar': {
            'codex': {'durum': 'hazir', 'acik': true},
          },
        },
      ];
      await m.yukle();
      await t.pump();
      expect(find.text('Hazır · Claude'), findsOneWidget);
      expect(find.text('Hazır · Codex'), findsOneWidget);
      await t.tap(find.byIcon(Icons.more_vert_rounded).last);
      await t.pumpAndSettle();
      expect(find.textContaining('Şuna da ekle'), findsNothing);
      await t.tap(find.text('Kaldır'));
      await t.pumpAndSettle();
      await t.tap(find.text('Kaldır').last);
      await t.pumpAndSettle();
      final sil = c.kopru.istenen.lastWhere((x) => x.$1 == 'arac_sil');
      expect(sil.$2['ajanlar'], ['codex']);
      // aynı adlı iki kayıttan yalnız işin ait olduğu değişir; hiçbirine ait
      // değilse kendi satırı olur
      for (final (imza, kac) in [('a', 2), ('b', 2), ('c', 3)]) {
        c.kopru.araclar = [
          for (final (x, ajan) in [('a', 'claude'), ('b', 'codex')])
            {
              'ad': 'benim',
              'imza': x,
              'url': 'https://$x.ornek/mcp',
              'komut': <String>[],
              'ajanlar': {
                ajan: {'durum': 'hazir', 'acik': true},
              },
            },
        ];
        c.kopru.isler = [
          {
            'ad': 'benim',
            'hazir': false,
            'imza': imza,
            'durum': 'hata',
            'hata': 'olmadı',
          },
        ];
        await m.yukle();
        await t.pump();
        expect(find.text('benim'), findsNWidgets(kac));
        expect(find.text('olmadı'), findsOneWidget);
      }
      // köprünün hemen reddettiği ekleme: aynı adlı kayıtlara yazılmaz, kendi
      // satırında durur
      c.kopru
        ..isler = []
        ..ret = 'kurulu değil';
      await m.yukle();
      await m.ekle('benim', komut: ['yok']);
      await m.yukle(); // o sırada süren denetim bitti: neden ekranda kalır
      await t.pump();
      expect(find.text('benim'), findsNWidgets(3));
      expect(find.textContaining('kurulu değil'), findsOneWidget);
      // ekli aracın öteki ajana eklenmesi reddedilirse kendi satırında
      await m.tamamla(m.araclar!.first, ['claude', 'codex'], null);
      await t.pump();
      expect(find.text('benim'), findsNWidgets(2));
      expect(find.textContaining('kurulu değil'), findsOneWidget);
      // kaldırılınca o neden de gider
      c.kopru.araclar = [c.kopru.araclar.last];
      await m.sil(m.araclar!.first);
      await t.pump();
      expect(find.text('benim'), findsOneWidget);
      expect(find.textContaining('kurulu değil'), findsNothing);
      c.kopru.araclar = [
        {
          ...c.kopru.araclar.single,
          'imza': 'a',
          'ajanlar': {
            'claude': {'durum': 'hazir', 'acik': true},
          },
        },
        c.kopru.araclar.single,
      ];
      // birinin girişi sürerken reddedilen başka araç o girişi ekrandan silmez
      c.kopru.isler = [
        {...girisOlayi('benim', 'baska', 1), 'hazir': false, 'imza': 'a'},
      ];
      await m.yukle();
      await m.ekle('benim', komut: ['yok']);
      await t.pump();
      expect(m.isler['benim']!.durum, 'giris');
      expect(find.text('benim'), findsNWidgets(2));
      expect(find.text('Vazgeç'), findsOneWidget);
      expect(find.textContaining('kurulu değil'), findsOneWidget);
      await t.pump(const Duration(seconds: 1)); // uyarı açıldı
      await t.pump(const Duration(seconds: 5));
      await t.pump(const Duration(seconds: 1)); // kapandı
      c.kopru
        ..ret = null
        ..isler = [];
      await m.yukle();
      await m.sil(m.araclar!.last);
      expect(
        c.kopru.istenen.lastWhere((x) => x.$1 == 'arac_sil').$2['imza'],
        'b',
      );
      // yeni biten kendi aracı mağazadakinin adıyla duyurulmaz
      await m.ekle('atlassian', komut: ['uvx', 'x']);
      c.akis.add({
        'ev': 'magaza',
        'ad': 'atlassian',
        'hazir': false,
        'kimlik': c.kopru.istenen.last.$2['kimlik'],
        'durum': 'hazir',
      });
      await t.pump();
      await t.pump();
      expect(find.textContaining('atlassian hazır'), findsOneWidget);
      // "N araç daha"nın ardındaki adla eklenemeyen kendi aracı da görünür
      await m.ekle('polar', komut: ['olmayan-komut-x']);
      for (final hazir in [false, true]) {
        final olay = {
          'ev': 'magaza',
          'ad': 'polar',
          'hazir': hazir,
          'kimlik': c.kopru.istenen.last.$2['kimlik'],
          'durum': 'hata',
          'hata': 'kurulu değil',
        };
        c.kopru.isler = [olay];
        c.akis.add(olay);
        await t.pump();
        await t.pump();
        expect(find.text('kurulu değil'), findsOneWidget);
        expect(find.text('polar'), hazir ? findsNothing : findsOneWidget);
      }
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('kendi aracı: başlık verilince yalnız Claude\'a', (t) async {
      final (c, _) = await ac(t);
      await t.ensureVisible(find.text('Kendi aracını ekle'));
      await t.tap(find.text('Kendi aracını ekle'));
      await t.pumpAndSettle();
      final alan = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await t.enterText(alan.first, 'evim');
      await t.tap(find.text('Adres (HTTP)'));
      await t.pumpAndSettle();
      await t.enterText(alan.at(1), 'https://ev.ornek/mcp');
      await t.enterText(alan.at(2), 'X-Anahtar: 1');
      await t.pump();
      // Claude bırakılınca gizlenen başlıkla birlikte gider: yalnız Codex kalır
      Set<String> secili() => {
        for (final x in t.widgetList<FilterChip>(find.byType(FilterChip)))
          if (x.selected) (x.label as Text).data!,
      };
      await t.tap(find.widgetWithText(FilterChip, 'Claude'));
      await t.pump();
      expect(secili(), {'Codex'});
      await t.tap(find.widgetWithText(FilterChip, 'Claude'));
      await t.pump();
      expect(secili(), {'Claude', 'Codex'});
      await t.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Ekle'),
        ),
      );
      await t.pumpAndSettle();
      final (op, p) = c.kopru.istenen.last;
      expect((op, p['ad']), ('arac_ekle', 'evim'));
      expect(p['ajanlar'], ['claude']);
      expect(p['basliklar'], {'X-Anahtar': '1'});
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('beş ajan: hepsi hazır, eksik ve ortak giriş', (t) async {
      final (c, _) = await ac(
        t,
        hazirla: (k) => k
          ..ajanlar = ['claude', 'codex', 'agy', 'opencode', 'gemini']
          ..araclar = [
            ekli('linear')
              ..['ajanlar'] = {
                for (final a in k.ajanlar) a: {'durum': 'hazir', 'acik': true},
              },
            ekli('notion'),
          ],
      );
      expect(find.text('Hazır · bütün ajanlar'), findsOneWidget);
      expect(find.text('Hazır · Claude, Codex'), findsOneWidget);
      await t.tap(find.byIcon(Icons.more_vert_rounded).last);
      await t.pumpAndSettle();
      await t.tap(find.text('Şuna da ekle: Antigravity, OpenCode, Gemini'));
      await t.pumpAndSettle();
      expect(c.kopru.istenen.last.$2['ajanlar'], ['agy', 'opencode', 'gemini']);
      c.akis.add({
        ...girisOlayi('sentry', 'baska-cihaz', 1, ajan: 'agy,gemini', sira: 2),
      });
      await t.pump();
      expect(find.textContaining('(Antigravity, Gemini 2/2)'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Codex ayarında kapalı araç hazır görünmez', (t) async {
      await ac(
        t,
        hazirla: (k) {
          final a = ekli('linear');
          ((a['ajanlar'] as Map)['codex'] as Map)['acik'] = false;
          k.araclar = [a];
        },
      );
      expect(find.text('Hazır · Claude'), findsOneWidget);
      expect(find.text('Kapalı · Codex'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    for (final dil in ['tr', 'en']) {
      for (final (en, yazi) in [
        (320.0, 1.0),
        (344.0, 1.5),
        (780.0, 1.3),
        (1400.0, 1.0),
      ]) {
        testWidgets('taşma yok: $dil $en ×$yazi', (t) async {
          Dil.ayarla(dil);
          final (c, m) = await ac(
            t,
            en: en,
            yazi: yazi,
            hazirla: (k) => k.araclar = [
              ekli('context7', claude: 'hata', codex: 'giris'),
              ekli(
                'cok-uzun-adli-bir-arac-' * 2,
                url: 'https://${'uzun' * 30}',
              ),
            ],
          );
          c.akis.add(girisOlayi('sentry', 'x', 5));
          m.yapistirilabilir = true;
          await t.pump();
          expect(t.takeException(), isNull);
          expect(find.text('Sentry'), findsOneWidget);
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  });

  group('sohbet kartları', () {
    Future<Sohbet> sohbet() async {
      final c = await kur();
      return Sohbet(c.istemci, {
        'id': 'o1',
        'ajan': 'claude',
        'baslik': 'x',
        'cwd': '/p',
      });
    }

    Map<String, dynamic> izleme(String durum, [Map ek = const {}]) => {
      'ev': 'izleme',
      'id': 'i1',
      'ad': 'APK derlemesi',
      'komut': 'gh run watch 812 --exit-status',
      'makine': null,
      'basladi': DateTime.now().millisecondsSinceEpoch / 1000 - 245,
      'durum': durum,
      ...ek,
    };

    Future<void> ciz(
      WidgetTester t,
      Widget w, {
      double en = 372,
      double yazi = 1,
    }) => t.pumpWidget(
      MaterialApp(
        theme: Tema.koyu(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: MediaQuery.withClampedTextScaling(
              minScaleFactor: yazi,
              maxScaleFactor: yazi,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(width: en, child: w),
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('izleme: aynı kart sürüyorken biter', (t) async {
      final s = await sohbet();
      s.isle(izleme('suruyor'));
      final o = s.ogeler.single as IzlemeOge;
      var durduruldu = 0;
      Widget kart() => IzlemeKarti(oge: o, durdur: () async => durduruldu++);
      await ciz(t, kart());
      expect(
        find.text('İzleniyor · 4 dk · beklerken kota harcanmaz'),
        findsOneWidget,
      );
      await t.tap(find.text('Durdur'));
      await t.pump();
      expect(durduruldu, 1);
      s.isle(izleme('bitti', {'kod': 1, 'sure': 125.0, 'cikti': 'test düştü'}));
      expect(s.ogeler, hasLength(1));
      await ciz(t, kart());
      expect(
        find.text('Hata verdi · 2 dk sürdü · çıkış kodu 1'),
        findsOneWidget,
      );
      await t.tap(find.text('Çıktıyı göster'));
      await t.pump();
      expect(find.text('test düştü'), findsOneWidget);
      s.isle(izleme('bitti', {'kod': 0, 'sure': 420.0}));
      await ciz(t, kart());
      expect(find.text('Bitti · 7 dk sürdü'), findsOneWidget);
      expect(find.byType(TextButton), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    test(
      'zamanlama ve tablo: aynı iş tek kart, geçmiş iki kez gelmez',
      () async {
        final s = await sohbet();
        final is_ = {
          'id': 'z',
          'ad': 'Nöbet',
          'saat': '09:00',
          'gunler': [0],
          'aralik': 60,
        };
        s
          ..isle({'ev': 'zamanlama', 'id': 'z', 'durum': 'acik', 'is': is_})
          ..isle({'ev': 'zamanlama', 'id': 'z', 'durum': 'silindi', 'is': is_});
        final tablo = {
          'ev': 'tablo',
          'id': 't',
          'baslik': 'x',
          'sorgu': 'select 1',
          'kolonlar': ['a'],
          'satirlar': [
            [1],
          ],
        };
        s
          ..isle(tablo)
          ..isle(tablo);
        expect(s.ogeler, hasLength(2));
        expect((s.ogeler.first as ZamanlamaOge).durum, 'silindi');
      },
    );

    test('zaman yazısı', () {
      final b = DateTime(2027, 1, 1, 12);
      String y(Map m) => zamanYazisi({
        'saat': '09:00',
        'gunler': [0, 1, 2, 3, 4, 5, 6],
        ...m,
      }, simdi: b);
      expect(y({'tarih': '2027-01-02'}), 'Yarın 09:00 · bir kez');
      expect(y({'tarih': '2027-01-01'}), 'Bugün 09:00 · bir kez');
      expect(y({'tarih': '2027-02-12'}), '12 Şub 09:00 · bir kez');
      expect(
        y({'aralik': 60, 'kontrol': 'curl x'}),
        'Her 60 dakikada · yalnız sorun olursa çalışır',
      );
      expect(y({}), 'Her gün 09:00');
      expect(
        y({
          'gunler': [0, 1, 2, 3, 4],
        }),
        'Hafta içi 09:00',
      );
      expect(
        y({
          'gunler': [0, 5],
        }),
        'Pzt, Cmt 09:00',
      );
      expect(
        zamaniGecti({'tarih': '2027-01-01', 'saat': '09:00'}, simdi: b),
        isTrue,
      );
      expect(
        zamaniGecti({'tarih': '2027-01-02', 'saat': '09:00'}, simdi: b),
        isFalse,
      );
      expect(zamaniGecti({'saat': '09:00'}, simdi: b), isFalse);
    });

    testWidgets('tablo: ilk satırlar, hepsi, kopyala; taşma yok', (t) async {
      String? pano;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (c) async {
          if (c.method == 'Clipboard.setData')
            pano = (c.arguments as Map)['text'] as String;
          return null;
        },
      );
      final o = TabloOge(
        id: 't',
        baslik: 'Çok uzun bir tablo başlığı ' * 4,
        sorgu: 'select * from musteri',
        kolonlar: ['ad', 'sayı', for (var i = 0; i < 12; i++) 'uzun_kolon_$i'],
        satirlar: [
          for (var i = 0; i < 40; i++)
            [
              'Satır\t$i',
              i,
              for (var j = 0; j < 12; j++) j.isEven ? null : 'değer $j',
            ],
        ],
        fazla: true,
      );
      for (final (en, yazi) in [(290.0, 1.5), (700.0, 1.0)]) {
        await ciz(
          t,
          TabloKarti(oge: o),
          en: en,
          yazi: yazi,
        );
        expect(t.takeException(), isNull);
      }
      expect(find.text('ilk 40 satır · yalnız okundu'), findsOneWidget);
      expect(find.text('Satır\t11'), findsNothing);
      await t.tap(find.text('Hepsini göster'));
      await t.pump();
      expect(find.text('Satır\t11'), findsOneWidget);
      await t.ensureVisible(find.text('Kopyala'));
      await t.tap(find.text('Kopyala'));
      await t.pump();
      expect(pano!.split('\n'), hasLength(41));
      expect(pano!.split('\n')[1], startsWith('Satır 0\t0\t\tdeğer 1'));
      await t.pump(const Duration(seconds: 3));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('dar ekranda İngilizce kartlar taşmaz', (t) async {
      Dil.ayarla('en');
      final s = await sohbet();
      s
        ..isle(izleme('suruyor', {'makine': 'ofis-bilgisayari'}))
        ..isle({
          'ev': 'zamanlama',
          'id': 'z',
          'durum': 'duraklatildi',
          'is': {
            'ad': 'Site watch',
            'saat': '09:00',
            'gunler': [0, 2],
            'aralik': 60,
            'kontrol': 'curl ${'x' * 200}',
          },
        })
        ..isle({
          'ev': 'onizleme',
          'id': 'b',
          'baslik': 'Order page',
          'yollar': ['/a.png', '/b.png'],
          'tur': 'tarayici',
          'adim': 6,
          'sorun': 2,
        });
      await ciz(
        t,
        Column(
          children: [
            IzlemeKarti(oge: s.ogeler[0] as IzlemeOge, durdur: () async {}),
            ZamanlamaKarti(
              oge: s.ogeler[1] as ZamanlamaOge,
              duzenle: () async {},
              kaldir: () async {},
            ),
            TarayiciKarti(
              oge: s.ogeler[2] as OnizlemeOge,
              resim: (_) => MemoryImage(base64Decode(_nokta)),
              ac: (_) {},
            ),
          ],
        ),
        en: 290,
        yazi: 1.5,
      );
      expect(t.takeException(), isNull);
      expect(find.textContaining('Paused · Every 60 minutes'), findsOneWidget);
      expect(find.text('6 steps · 2 errors'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });
}

class _Sessiz implements DonusDinleyici {
  @override
  Future<bool> ac(
    int kapi,
    String yol,
    Future<void> Function(String adres) geldi, {
    required String sayfa,
  }) async => true;
  @override
  Future<void> kapat() async {}
}

const _nokta =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
