import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/kota_karti.dart';
import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/inceleyen.dart';
import 'package:atolye/model/kota_surdurme.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _a(String ad, {bool kurulu = true, bool giris = true}) => {
  'ad': ad,
  'kurulu': kurulu,
  'giris': giris,
  if (ad == 'gemini') 'api': true,
};

class _Kopru extends KopruIstemci {
  _Kopru() : super(port: 1, token: 't');
  final istenen = <Map<String, Object?>>[];
  Completer<void>? bekle;
  String? hata;

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> alanlar = const {},
    Duration? sure,
  ]) async {
    istenen.add({'op': op, ...alanlar});
    await bekle?.future;
    if (hata != null) throw StateError(hata!);
    return {};
  }
}

/// Hiçbir yazı "Varsa…" diye kesilmiyor, hiçbir sözcük ortasından bölünmüyor.
void kesikYok(WidgetTester t) {
  for (final e in find.byType(RichText).evaluate()) {
    final p = e.renderObject! as RenderParagraph;
    final metin = p.text.toPlainText();
    if (!p.hasSize || metin.isEmpty) continue;
    expect(p.didExceedMaxLines, isFalse, reason: 'kesildi: $metin');
    expect(
      p.size.width + .5,
      greaterThanOrEqualTo(p.getMinIntrinsicWidth(double.infinity)),
      reason: 'sözcük bölündü: $metin',
    );
  }
}

var _yaziTipi = false;

final _an = DateTime(2026, 12, 30, 17, 25);
final _acilis = DateTime(2026, 12, 30, 19, 40);
double _sn(DateTime d) => d.millisecondsSinceEpoch / 1000;

/// Kotası dolan işin kartı, "Kiminle sürdürelim?" listesi, geçiş çizgisi ve
/// "Claude'a dön" şeridi. KARE_DIZIN verilirse görüntüler de yazılır.
void main() {
  setUp(() => kotaSaati = () => _an);
  tearDown(() {
    kotaSaati = DateTime.now;
    Dil.ayarla('tr');
  });

  group('metinler', () {
    test('Türkçe ekler okunuşa uyar', () {
      Dil.ayarla('tr');
      String v(int s, int d, {int gun = 30}) =>
          kotaVakti(DateTime(2026, 12, gun, s, d));
      expect(v(19, 40), "19:40'ta");
      expect(v(19, 45), "19:45'te");
      expect(v(20, 0), "20:00'de");
      expect(v(19, 0), "19:00'da");
      expect(v(23, 10), "23:10'da");
      expect(v(23, 6), "23:06'da");
      expect(v(23, 53), "23:53'te");
      expect(v(4, 10, gun: 31), "yarın 04:10'da");
      expect(kotaVakti(DateTime(2027, 1, 3, 12, 30)), "3 Ocak 12:30'da");
      expect(kotaVakti(DateTime(2027, 1, 1, 0, 0)), "1 Ocak 00:00'da");
      String y(int bos) =>
          Surduren('codex', InceleyenHali.hazir, bos: bos).aciklama;
      expect(y(62), "Hazır · kotasının %62'si boş");
      expect(y(90), "Hazır · kotasının %90'ı boş");
      expect(y(100), "Hazır · kotasının %100'ü boş");
      expect(y(5), "Hazır · kotasının %5'i boş");
      expect(y(40), "Hazır · kotasının %40'ı boş");
    });

    test('İngilizcede ek yok', () {
      Dil.ayarla('en');
      expect(kotaVakti(_acilis), 'at 19:40');
      expect(kotaVakti(DateTime(2026, 12, 31, 4, 10)), 'tomorrow at 04:10');
      expect(kotaVakti(DateTime(2027, 1, 3, 12, 30)), 'on Jan 3 at 12:30');
      expect(
        const Surduren('codex', InceleyenHali.hazir, bos: 62).aciklama,
        'Ready · 62% of quota left',
      );
      expect(
        kotaAciklamasi(KotaDurusu('claude', '5 saat', _acilis)),
        '5-hour limit resets at 19:40 · 2h\u00a015m',
      );
      expect(
        kotaAciklamasi(KotaDurusu('claude', 'hafta', DateTime(2027, 1, 3, 12))),
        'Weekly limit resets on Jan 3 at 12:00 · 3d\u00a018h',
      );
    });
  });

  test('önerilen ajan: hazır, kotası açık, ücretsiz; asıl ajan önce', () {
    final gelecek =
        DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch ~/
        1000;
    List<Map> dolu(String ad) => [
      {'ad': ad, 'kullanim': 100, 'sifirlanma': gelecek},
    ];
    final hepsi = [
      for (final a in ['claude', 'codex', 'agy', 'opencode', 'gemini']) _a(a),
    ];
    String? sec(
      String simdiki, {
      Map<String, List> k = const {},
      KotaDurusu? asil,
      List<Map<String, dynamic>>? l,
    }) => surdurenSec(
      surdurenler(l ?? hepsi, simdiki: simdiki, kotalar: k, gemini: true),
      simdiki: simdiki,
      asil: asil,
    );
    expect(sec('claude'), 'codex');
    expect(sec('claude', k: {'codex': dolu('hafta')}), 'agy');
    // tek modelin sınırı ajanı durdurmaz; Antigravity'de öteki grup yeter
    expect(sec('claude', k: {'codex': dolu('5 saat · Spark')}), 'codex');
    expect(
      sec(
        'claude',
        k: {
          'codex': dolu('5 saat'),
          'agy': [
            ...dolu('5 saat · Gemini'),
            {'ad': '5 saat · Claude/GPT', 'kullanim': 10},
          ],
        },
      ),
      'agy',
    );
    expect(sec('claude', l: [_a('claude'), _a('gemini')]), null);
    // Codex'in de kotası doldu: Claude'unki açılmadıysa önerilmez
    expect(sec('codex', asil: KotaDurusu('claude', null, _acilis)), 'agy');
    kotaSaati = () => _acilis;
    expect(sec('agy', asil: KotaDurusu('claude', null, _acilis)), 'claude');
  });

  test('geçmiş: eski yanıtlar eski ajanın, yazı iki kez görünmez', () {
    final s = Sohbet(_Kopru(), {
      'id': 'o1',
      'ajan': 'codex',
      'cwd': '/p',
      'ajan_gecmisi': [
        {'ajan': 'claude', 'bitis': 20},
      ],
    });
    void isle(num zaman, Map<String, dynamic> e) =>
        s.isle({'zaman': zaman, ...e});
    isle(1, {'ev': 'metin', 'anahtar': 'a', 'metin': 'başladım'});
    isle(2, {'ev': 'metin', 'anahtar': 'b', 'metin': "You've hit your limit"});
    isle(3, {
      'ev': 'bitti',
      'hata': "You've hit your limit",
      'kota': {'ajan': 'claude'},
    });
    isle(20, {'ev': 'ajan_degisti', 'ajan': 'codex', 'onceki': 'claude'});
    isle(21, {'ev': 'metin', 'anahtar': 'c', 'metin': 'sürdürdüm'});
    expect(s.ogeler.whereType<MetinOge>().map((o) => (o.metin, o.kaynak)), [
      ('başladım', 'claude'),
      ('sürdürdüm', null),
    ]);
    // canlı: Antigravity devralır, sonra iş yapmadan Codex'e dönülür
    isle(30, {'ev': 'ajan_degisti', 'ajan': 'agy', 'onceki': 'codex'});
    expect(s.ogeler.whereType<MetinOge>().last.kaynak, 'codex');
    expect(s.ogeler.whereType<GecisOge>(), hasLength(2));
    isle(31, {'ev': 'ajan_degisti', 'ajan': 'codex', 'onceki': 'agy'});
    expect(s.ogeler.whereType<GecisOge>().map((g) => g.ajan), ['codex']);
    // Geçiş soru ve uyarı bırakıp başlayamadı: çizgi kalmaz, son durak kart.
    isle(40, {
      'ev': 'bitti',
      'hata': 'usage limit',
      'kota': {'ajan': 'codex'},
    });
    isle(41, {'ev': 'ajan_degisti', 'ajan': 'agy', 'onceki': 'codex'});
    isle(42, {'ev': 'onay', 'rid': 'r', 'arac': 'guven'});
    isle(43, {'ev': 'uyari', 'metin': 'başlayamadı'});
    expect(s.ogeler.whereType<OnayOge>(), hasLength(1));
    expect(s.ogeler.whereType<UyariOge>(), hasLength(1));
    isle(44, {'ev': 'ajan_degisti', 'ajan': 'codex', 'onceki': 'agy'});
    expect(s.ogeler.whereType<GecisOge>(), hasLength(1));
    expect(s.sonDurak, isA<BittiOge>());
  });

  final dizin = Platform.environment['KARE_DIZIN'];

  Future<(Calisma, Sohbet, _Kopru)> ac(
    WidgetTester t, {
    Size boyut = const Size(380, 640),
    String dil = 'tr',
    double yazi = 1,
    List<Map<String, dynamic>>? ajanlar,
    Object? sifirlanma = 1,
    bool eskiKopru = false,
  }) async {
    // Yazıların sığması gerçek yazı tipiyle ölçülür (test yazı tipi çok geniş).
    if (!_yaziTipi) {
      _yaziTipi = true;
      await t.runAsync(() async {
        final y =
            '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
        for (final (aile, adlar) in const [
          ('Roboto', ['Roboto-Regular', 'Roboto-Medium', 'Roboto-Bold']),
          ('MaterialIcons', ['MaterialIcons-Regular']),
        ]) {
          final l = FontLoader(aile);
          for (final ad in adlar) {
            final f = [
              '$y/$ad.ttf',
              '$y/$ad.otf',
            ].map(File.new).firstWhere((f) => f.existsSync());
            l.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
          }
          await l.load();
        }
      });
    }
    Dil.ayarla(dil);
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = boyut;
    addTearDown(t.view.reset);
    final c = Calisma(await Ayarlar.yukle())
      ..kopruYetenekleri = {'gemini_ajan', if (!eskiKopru) 'kota_surdur'}
      ..kotalar = {
        'codex': [
          {'ad': '5 saat', 'kullanim': 38},
          {'ad': 'hafta', 'kullanim': 12},
        ],
        'agy': [
          {'ad': '5 saat · Gemini', 'kullanim': 10},
        ],
      }
      ..ajanlar =
          ajanlar ??
          [
            _a('claude'),
            _a('codex'),
            _a('agy'),
            _a('opencode', giris: false),
            _a('gemini'),
          ];
    final k = _Kopru();
    final s = Sohbet(k, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/home/u/proje',
    });
    s.isle({
      'ev': 'kullanici',
      'metin': dil == 'en'
          ? 'Add a filter to the orders page'
          : 'Sipariş sayfasına filtre ekle',
    });
    s.isle({
      'ev': 'metin',
      'anahtar': 'm1',
      'metin': dil == 'en'
          ? 'I added the filter; it works by date and status. Writing its tests now.'
          : 'Filtreyi ekledim, tarih ve duruma göre süzüyor. Şimdi testlerini yazıyorum.',
    });
    s.isle({
      'ev': 'bitti',
      'hata': "You've hit your 5-hour limit · resets 7:40pm",
      'kota': {
        'ajan': 'claude',
        'pencere': '5 saat',
        'sifirlanma': sifirlanma == null ? null : _sn(_acilis),
      },
    });
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('kare'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Tema.koyu().copyWith(platform: TargetPlatform.android),
          builder: (context, w) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(yazi)),
            child: w!,
          ),
          home: Scaffold(
            body: SohbetGorunumu(calisma: c, sohbet: s),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    return (c, s, k);
  }

  Future<void> kare(WidgetTester t, String ad) async {
    if (dizin == null) return;
    final b = t.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('kare')),
    );
    await t.runAsync(() async {
      final v = await (await b.toImage(pixelRatio: 2))
          .toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(v!.buffer.asUint8List());
    });
  }

  void ozet(Sohbet s, Map<String, dynamic> d) => s.isle({
    'ev': 'oturum',
    'ozet': {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/home/u/proje',
      ...d,
    },
  });

  /// Codex devraldı ve işi bitirdi.
  void codexBitirdi(Sohbet s, {String metin = 'Kalan iki testi yazdım.'}) {
    s.isle({
      'ev': 'ajan_degisti',
      'zaman': _sn(_an) + 1,
      'ajan': 'codex',
      'onceki': 'claude',
    });
    ozet(s, {
      'ajan': 'codex',
      'ajan_gecmisi': [
        {'ajan': 'claude', 'bitis': _sn(_an) + 1},
      ],
      'kota_oncesi': {'ajan': 'claude', 'sifirlanma': _sn(_acilis)},
    });
    s.isle({
      'ev': 'metin',
      'zaman': _sn(_an) + 9,
      'anahtar': 'm2',
      'metin': metin,
    });
    s.isle({'ev': 'bitti', 'zaman': _sn(_an) + 10});
  }

  Future<void> bitir(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  }

  for (final (dil, m) in [
    (
      'tr',
      (
        doldu: "Claude'un kotası doldu",
        alt: "5 saatlik sınır 19:40'ta açılır · 2\u00a0sa\u00a015\u00a0dk",
        surdur: "Codex'le sürdür",
        bekle: "19:40'ta kendiliğinden sürsün",
        ok: 'Başka ajan seç',
        baslik: 'Kiminle sürdürelim?',
        satirlar: [
          "Hazır · kotasının %62'si boş",
          "Hazır · kotasının %90'ı boş",
          'Hazır · kullandıkça ücretli',
          'Giriş yapılmamış',
          "Kotası 19:40'ta açılır",
        ],
        bekliyor: "Claude 19:40'ta sürdürecek",
        kaldi: '2\u00a0sa\u00a015\u00a0dk kaldı · başlayınca bildirim gelir',
        simdi: "Şimdi Codex'le sürdür",
        vazgec: 'Vazgeç',
        cizgi: 'Buradan sonrası Codex',
        acildi: "Claude'un kotası açıldı",
        don: "Claude'a dön",
        incelet: "Claude'a incelet",
        devam: 'Devam et',
        kodex: "Claude'un eklediği filtreye baktım, kalan iki testi yazdım. Hepsi geçti.",
      ),
    ),
    (
      'en',
      (
        doldu: "Claude's quota is used up",
        alt: '5-hour limit resets at 19:40 · 2h\u00a015m',
        surdur: 'Continue with Codex',
        bekle: 'Continue automatically at 19:40',
        ok: 'Choose another agent',
        baslik: 'Who should continue?',
        satirlar: [
          'Ready · 62% of quota left',
          'Ready · 90% of quota left',
          'Ready · pay per use',
          'Not signed in',
          'Quota resets at 19:40',
        ],
        bekliyor: 'Claude will continue at 19:40',
        kaldi: "2h\u00a015m left · you'll be notified when it starts",
        simdi: 'Continue with Codex now',
        vazgec: 'Cancel',
        cizgi: 'Codex from here on',
        acildi: "Claude's quota is back",
        don: 'Back to Claude',
        incelet: 'Review with Claude',
        devam: 'Continue',
        kodex: "I checked Claude's filter and wrote the two remaining tests. All passed.",
      ),
    ),
  ]) {
    testWidgets('$dil: kart, liste, bekleme, geçiş ve dönüş', (t) async {
      final (_, s, k) = await ac(t, dil: dil);
      // 1. kart
      for (final x in [m.doldu, m.alt, m.surdur, m.bekle]) {
        expect(find.text(x), findsOneWidget);
      }
      expect(find.textContaining("You've hit"), findsNothing);
      await kare(t, '${dil}_1_kart');
      // 2. liste
      await t.tap(find.byTooltip(m.ok));
      await t.pumpAndSettle();
      expect(find.text(m.baslik), findsOneWidget);
      var y = 0.0;
      for (final x in m.satirlar) {
        final yer = t.getTopLeft(find.text(x)).dy;
        expect(yer, greaterThan(y), reason: 'sıra: $x');
        y = yer;
      }
      await kare(t, '${dil}_2_liste');
      await t.tap(find.text(m.satirlar.last)); // kotası dolu: dokunulmaz
      await t.pumpAndSettle();
      expect(find.text(m.baslik), findsOneWidget);
      await t.tap(find.text('Antigravity'));
      await t.pumpAndSettle();
      expect(k.istenen.last, {
        'op': 'kota_surdur',
        'oturum': 'o1',
        'ajan': 'agy',
      });
      // 4. bekleme
      await t.tap(find.text(m.bekle));
      await t.pump();
      expect(k.istenen.last, {
        'op': 'kota_bekle',
        'oturum': 'o1',
        'acik': true,
      });
      ozet(s, {
        'kota_bekle': {'zaman': _sn(_acilis)},
      });
      await t.pump();
      for (final x in [m.bekliyor, m.kaldi, m.simdi]) {
        expect(find.text(x), findsOneWidget);
      }
      await kare(t, '${dil}_4_bekleme');
      await t.tap(find.text(m.vazgec));
      await t.pump();
      expect(k.istenen.last['acik'], false);
      ozet(s, {});
      await t.pump();
      // 3. Codex sürdürür; Claude'un kotası açılınca şerit çıkar
      k.bekle = Completer();
      await t.tap(find.text(m.surdur));
      await t.pump();
      final n = k.istenen.length;
      expect(k.istenen.last['ajan'], 'codex');
      expect(find.text(m.surdur), findsNothing); // yolda: ikinci dokunuş yok
      await t.tap(find.byTooltip(m.ok));
      await t.pump();
      expect(k.istenen, hasLength(n));
      k.bekle!.complete();
      codexBitirdi(s, metin: m.kodex);
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text(m.cizgi), findsOneWidget);
      expect(find.text(m.doldu), findsNothing);
      expect(find.text(m.acildi), findsNothing);
      // kotası hâlâ dolu olan Claude'a incelettirmek önerilmez
      expect(find.text(m.incelet), findsNothing);
      kotaSaati = () => _acilis.add(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 31));
      expect(find.text(m.acildi), findsOneWidget);
      expect(find.text(m.incelet), findsOneWidget);
      // çizgi iki yanda aynı uzunlukta, × şeridin sağ ucunda
      final cizgiler = find.descendant(
        of: find.byType(SohbetCizgisi),
        matching: find.byType(Divider),
      );
      expect(
        t.getSize(cizgiler.first).width,
        moreOrLessEquals(t.getSize(cizgiler.last).width, epsilon: .5),
      );
      expect(
        t.getRect(find.byIcon(Icons.close_rounded)).right,
        greaterThan(340),
      );
      await kare(t, '${dil}_3_gecis');
      await t.tap(find.text(m.don));
      await t.pump();
      expect(k.istenen.last, {
        'op': 'kota_surdur',
        'oturum': 'o1',
        'ajan': 'claude',
        'surdur': false,
      });
      await t.tap(find.byIcon(Icons.close_rounded));
      await t.pump();
      expect(k.istenen.last['op'], 'kota_donme');
      await bitir(t);
    });

    testWidgets('$dil: geniş ekranda yan yana; dar ve büyük yazıda taşmaz', (
      t,
    ) async {
      final (_, s, _) = await ac(t, dil: dil, boyut: const Size(760, 420));
      expect(
        t.getCenter(find.text(m.surdur)).dy,
        t.getCenter(find.text(m.bekle)).dy,
      );
      await kare(t, '${dil}_genis');
      for (final (boyut, yazi) in const [
        (Size(320, 560), 1.0),
        (Size(320, 560), 1.6),
        (Size(344, 700), 1.0), // Fold'un kapak ekranı
        (Size(344, 700), 1.3),
        (Size(344, 1000), 2.0),
        (Size(740, 360), 1.3),
        (Size(884, 1000), 1.0),
      ]) {
        final (_, s, _) = await ac(t, dil: dil, boyut: boyut, yazi: yazi);
        expect(find.text(m.surdur), findsOneWidget);
        kesikYok(t);
        await kare(t, '${dil}_${boyut.width.toInt()}_$yazi');
        ozet(s, {
          'kota_bekle': {'zaman': _sn(DateTime(2027, 1, 3, 12, 30))},
        });
        await t.pump();
        kesikYok(t);
        await kare(t, '${dil}_bekle_${boyut.width.toInt()}_$yazi');
        ozet(s, {});
        kotaSaati = () => _acilis.add(const Duration(seconds: 1));
        codexBitirdi(s);
        await t.pump();
        expect(find.text(m.don), findsOneWidget);
        kesikYok(t);
        if (boyut.width == 344 && yazi == 1 && dil == 'tr') {
          // Fold'un kapak ekranında şerit tek satır.
          expect(t.getSize(find.byType(DonusSeridi)).height, lessThan(60));
        }
        await kare(t, '${dil}_serit_${boyut.width.toInt()}_$yazi');
        kotaSaati = () => _an;
        expect(t.takeException(), isNull);
        await bitir(t);
      }
      s.dispose();
    });

    testWidgets('$dil: kota açılınca aynı ajanla devam', (t) async {
      final (_, _, k) = await ac(t, dil: dil);
      kotaSaati = () => _acilis.add(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 31));
      expect(find.text(m.acildi), findsOneWidget);
      expect(find.text(m.bekle), findsNothing);
      await kare(t, '${dil}_acildi');
      await t.tap(find.text(m.devam));
      await t.pump();
      expect(k.istenen.last, {'op': 'kota_surdur', 'oturum': 'o1'});
      await bitir(t);
    });
  }

  testWidgets('açılış bilinmiyorsa beklenmez; hazır ajan yoksa liste', (
    t,
  ) async {
    final (_, _, k) = await ac(
      t,
      sifirlanma: null,
      ajanlar: [_a('claude'), _a('codex', giris: false), _a('gemini')],
    );
    expect(find.text('Ne zaman açılacağı bilinmiyor'), findsOneWidget);
    expect(find.textContaining('kendiliğinden'), findsNothing);
    await t.tap(find.text('Başka ajanla sürdür'));
    await t.pumpAndSettle();
    expect(find.text('Kiminle sürdürelim?'), findsOneWidget);
    expect(k.istenen, isEmpty);
    await t.tap(find.text('Gemini'));
    await t.pumpAndSettle();
    expect(k.istenen.last['ajan'], 'gemini');
    await bitir(t);
  });

  testWidgets('köprü reddederse söylenir, kart yeniden denenir', (t) async {
    final (_, _, k) = await ac(t);
    k.hata = 'giriş yok';
    await t.tap(find.text("Codex'le sürdür"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('giriş yok'), findsOneWidget);
    expect(find.text("Codex'le sürdür"), findsOneWidget);
    await bitir(t);
  });

  testWidgets('kullanıcı yazınca kart çizgiye iner; devralan hata verirse '
      'başkasına geçilir', (t) async {
    final (_, s, _) = await ac(t);
    s.isle({'ev': 'kullanici', 'metin': 'devam'});
    await t.pump();
    expect(find.byType(KotaKarti), findsNothing);
    expect(find.text("Claude'un kotası doldu"), findsOneWidget);
    codexBitirdi(s);
    s.isle({'ev': 'bitti', 'hata': 'ağ yok'});
    await t.pump();
    kesikYok(t);
    await t.tap(find.text('Başka ajanla sürdür'));
    await t.pumpAndSettle();
    expect(find.text('Kiminle sürdürelim?'), findsOneWidget);
    await bitir(t);
  });

  testWidgets('eski köprüde bildiğimiz hata satırı', (t) async {
    await ac(t, eskiKopru: true);
    expect(find.byType(KotaKarti), findsNothing);
    expect(find.textContaining("You've hit"), findsOneWidget);
    await bitir(t);
  });

  testWidgets('yazma kutusu: dar telefonda çipler ve düğmeler sığar', (
    t,
  ) async {
    for (final (en, yazi, satir) in const [
      (320.0, 1.0, 2),
      (344.0, 1.0, 2),
      (344.0, 1.6, 2),
      (884.0, 1.0, 1),
    ]) {
      final (c, s, _) = await ac(t, boyut: Size(en, 800), yazi: yazi);
      c.kopruYetenekleri = {'kota_surdur', 'inceleme', 'diyagram', 'sikistir'};
      s.isle({
        'ev': 'baglam',
        'yuzde': 62,
        'kullanilan': 124000,
        'pencere': 200000,
      });
      s.kotaIsleniyor = false;
      s.isle({'ev': 'durum', 'durum': 'bos'});
      await t.pump();
      kesikYok(t);
      await kare(t, 'kutu_${en.toInt()}_$yazi');
      final model = t.getCenter(find.text('Varsayılan model')).dy;
      final gonder = t.getCenter(find.byIcon(Icons.arrow_upward_rounded)).dy;
      expect(gonder > model + 10, satir == 2, reason: '$en $yazi');
      expect(t.takeException(), isNull);
      await bitir(t);
    }
  });
}
