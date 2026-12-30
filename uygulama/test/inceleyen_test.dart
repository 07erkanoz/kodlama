import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/inceleyen_secici.dart';
import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/inceleyen.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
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

/// Köprüye gidecek istekleri tutan sohbet.
class _Sohbet extends Sohbet {
  _Sohbet(super.istemci, super.ozet);
  final istenen = <String>[];
  Completer<void>? bekle;

  @override
  Future<void> incelet(String ajan) async {
    istenen.add(ajan);
    await bekle?.future;
  }
}

/// Sunucuya bakışı bitmeyen uygulama durumu.
class _Bakan extends Calisma {
  _Bakan(super.ayarlar);

  @override
  Future<void> sunucuAjanlariGetir(String sunucu, {bool yenile = false}) =>
      Completer<void>().future;
}

/// Son yanıtın altındaki "incelet" düğmesi. KARE_DIZIN verilirse görüntüler
/// de yazılır.
void main() {
  tearDown(() => Dil.ayarla('tr'));

  group('kimin inceleyeceği', () {
    String sec(
      List<Map<String, dynamic>> l,
      String yazan, [
      List<String?> istenen = const [],
    ]) => inceleyenSec(l, yazan: yazan, gemini: true, istenen: istenen);

    test('girişi olan başka bir ajan; yoksa aynı ajan', () {
      final hepsi = [
        for (final a in ['claude', 'codex', 'agy', 'opencode']) _a(a),
      ];
      expect(sec(hepsi, 'claude'), 'codex');
      expect(sec(hepsi, 'codex'), 'claude');
      expect(
        sec([_a('claude'), _a('codex', giris: false), _a('agy')], 'claude'),
        'agy',
      );
      expect(
        sec([
          _a('claude', giris: false),
          _a('codex', kurulu: false),
          _a('agy'),
        ], 'agy'),
        'agy',
      );
      expect(sec([], 'claude'), 'codex', reason: 'eski köprü: bilinmiyor');
    });

    test('Gemini ücretli: seçilmedikçe önerilmez', () {
      final l = [_a('claude'), _a('gemini')];
      expect(sec(l, 'claude'), 'claude');
      expect(sec(l, 'claude', ['gemini']), 'gemini');
    });

    test('seçim hatırlanır, hazır değilse geçilir', () {
      final l = [_a('claude'), _a('codex'), _a('agy', giris: false)];
      expect(sec(l, 'claude', [null, 'agy', 'claude']), 'claude');
      expect(sec(l, 'claude', ['agy']), 'codex');
    });

    test('liste: hazırlar, kendisi, giriş bekleyenler, kurulu olmayanlar', () {
      expect(
        inceleyenler(
          [
            _a('claude'),
            _a('codex', kurulu: false),
            _a('agy', giris: false),
            {..._a('opencode'), 'giris_sorunu': 'süresi doldu'},
            _a('gemini'),
          ],
          yazan: 'claude',
          gemini: true,
        ),
        [
          ('gemini', InceleyenHali.hazir),
          ('claude', InceleyenHali.hazir),
          ('agy', InceleyenHali.girisYok),
          ('opencode', InceleyenHali.girisYenile),
          ('codex', InceleyenHali.kuruluDegil),
        ],
      );
    });
  });

  final dizin = Platform.environment['KARE_DIZIN'];

  Future<(Calisma, _Sohbet)> ac(
    WidgetTester t, {
    Size boyut = const Size(380, 740),
    String dil = 'tr',
    double yazi = 1,
    Map<String, Object> kayit = const {},
    List<Map<String, dynamic>>? ajanlar,
  }) async {
    if (dizin != null) {
      await t.runAsync(() async {
        const y = '/usr/share/fonts/TTF';
        for (final (aile, yollar) in [
          (
            'Roboto',
            [
              '$y/Roboto-Regular.ttf',
              '$y/Roboto-Medium.ttf',
              '$y/Roboto-Bold.ttf',
            ],
          ),
          ('MaterialIcons', [Platform.environment['IKON'] ?? '']),
        ]) {
          final l = FontLoader(aile);
          for (final f in yollar) {
            l.addFont(
              Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
            );
          }
          await l.load();
        }
      });
    }
    Dil.ayarla(dil);
    SharedPreferences.setMockInitialValues(kayit);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = boyut;
    addTearDown(t.view.reset);
    final c = Calisma(await Ayarlar.yukle())
      ..kopruYetenekleri = {'inceleme', 'gemini_ajan'}
      ..ajanlar =
          ajanlar ??
          [
            _a('claude'),
            _a('codex', giris: false),
            _a('agy'),
            _a('opencode'),
            _a('gemini', giris: false),
          ];
    final s = _Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/home/u/proje',
    });
    s.isle({'ev': 'kullanici', 'metin': 'Giriş ekranındaki hatayı düzelt'});
    s.isle({
      'ev': 'metin',
      'metin': 'Hatayı düzelttim: boş parola artık kabul edilmiyor. İki test ekledim, ikisi de geçti.',
    });
    s.isle({'ev': 'bitti'});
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
    return (c, s);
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

  Future<void> bitir(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  }

  testWidgets('düğme hazır ajanı önerir; listeden seçilen inceler ve '
      'hatırlanır', (t) async {
    final (c, s) = await ac(t);
    await kare(t, 'dugme');
    await t.tap(find.text("Antigravity'ye incelet"));
    expect(s.istenen, ['agy']);
    await t.tap(find.byTooltip('Başka ajan seç'));
    await t.pumpAndSettle();
    await kare(t, 'liste');
    expect(find.text('Giriş yapılmamış'), findsOneWidget);
    expect(find.text('API anahtarı gerekli'), findsOneWidget);
    await t.tap(find.text('OpenCode'));
    await t.pumpAndSettle();
    expect(s.istenen, ['agy', 'opencode']);
    expect(c.ayarlar.sonInceleyen, 'opencode');
    expect(find.text("OpenCode'a incelet"), findsOneWidget);
    await bitir(t);
  });

  testWidgets('başka ajan yoksa aynı ajan temiz oturumda', (t) async {
    final (_, s) = await ac(t, ajanlar: [_a('claude')]);
    await t.tap(find.text('Yeniden incelet'));
    expect(s.istenen, ['claude']);
    await bitir(t);
  });

  testWidgets('çift dokunuş tek inceleme; başkasının hatası liste açmaz', (
    t,
  ) async {
    final (_, s) = await ac(t);
    s.bekle = Completer();
    await t.tap(find.text("Antigravity'ye incelet"));
    await t.pump();
    await t.tap(find.text("Antigravity'ye incelet"));
    expect(s.istenen, ['agy']);
    s.bekle!.complete();
    // Otomatik inceleme (elle değil) hata verdi: düğmenin incelemesi değil.
    s.isle({'ev': 'inceleme', 'ajan': 'codex', 'durum': 'basladi'});
    s.isle({'ev': 'inceleme', 'ajan': 'codex', 'durum': 'hata', 'hata': 'x'});
    await t.pumpAndSettle();
    expect(find.text('Codex inceleyemedi'), findsNothing);
    await bitir(t);
  });

  testWidgets('sunucudaki ajanlara bakılırken yalnız kendisi seçilir', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final c = _Bakan(await Ayarlar.yukle());
    late BuildContext ctx;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (x) {
            ctx = x;
            return const Scaffold();
          },
        ),
      ),
    );
    final secim = inceleyenSor(
      ctx,
      calisma: c,
      yazan: 'claude',
      secili: 'codex',
      sunucu: 's1',
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Bakılıyor…'), findsNWidgets(3));
    await t.tap(find.text('Codex'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Bakılıyor…'), findsNWidgets(3), reason: 'kapanmadı');
    await t.tap(find.text('Claude'));
    await t.pump(const Duration(milliseconds: 400));
    expect(await secim, 'claude');
    await bitir(t);
  });

  testWidgets('ulaşmayan ilk mesaj açık sohbetin kutusuna döner', (t) async {
    final (_, s) = await ac(t);
    s.ulasmadi('incele', 'bağlantı yok');
    await t.pump();
    expect(find.widgetWithText(TextField, 'incele'), findsOneWidget);
    await bitir(t);
  });

  testWidgets('sohbetin inceleme ayarı son seçimden önce gelir', (t) async {
    final (_, s) = await ac(t, kayit: {'sonInceleyen': 'opencode'});
    expect(find.text("OpenCode'a incelet"), findsOneWidget);
    s.isle({
      'ev': 'oturum',
      'ozet': {
        'id': 'o1',
        'ajan': 'claude',
        'cwd': '/home/u/proje',
        'inceleme': {'ajan': 'agy'},
      },
    });
    await t.pump();
    expect(find.text("Antigravity'ye incelet"), findsOneWidget);
    await bitir(t);
  });

  testWidgets('inceleme yapılamazsa başka ajan seçtirir', (t) async {
    final (_, s) = await ac(t);
    await t.tap(find.text("Antigravity'ye incelet"));
    void olay(Map<String, dynamic> e) =>
        s.isle({'ev': 'inceleme', 'ajan': 'agy', ...e});
    olay({'durum': 'basladi', 'elle': true});
    await t.pump();
    olay({'durum': 'hata', 'hata': 'Abonelik bulunamadı'});
    await t.pumpAndSettle();
    expect(find.text('Antigravity inceleyemedi'), findsOneWidget);
    expect(find.text('Az önce inceleyemedi'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    await kare(t, 'hata');
    await t.tap(find.text('OpenCode'));
    await t.pumpAndSettle();
    expect(s.istenen, ['agy', 'opencode']);

    // Yazarken araya girmez; karttaki düğme durur.
    await t.enterText(find.byType(TextField), 'bir şey');
    olay({'durum': 'basladi', 'elle': true});
    await t.pump();
    olay({'durum': 'hata', 'hata': 'Abonelik bulunamadı'});
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Antigravity inceleyemedi'), findsNothing);
    await t.tap(find.text('Başka ajana incelet'));
    await t.pumpAndSettle();
    expect(find.text('Antigravity inceleyemedi'), findsOneWidget);

    // Yeni iş istendiyse eski kartın düğmesi kalkar.
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    s.isle({'ev': 'kullanici', 'metin': 'başka iş'});
    s.isle({'ev': 'bitti'});
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Başka ajana incelet'), findsNothing);

    // İnceleme sürerken yeni iş istendiyse hatası araya girmez.
    await t.enterText(find.byType(TextField), '');
    await t.tap(find.text("OpenCode'a incelet"));
    await t.pump();
    void acik(Map<String, dynamic> e) =>
        s.isle({'ev': 'inceleme', 'ajan': 'opencode', ...e});
    acik({'durum': 'basladi', 'elle': true});
    s.isle({'ev': 'kullanici', 'metin': 'yeni iş'});
    acik({'durum': 'hata', 'hata': 'x'});
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('OpenCode inceleyemedi'), findsNothing);
    await bitir(t);
  });

  for (final (dil, en, boy, yazi) in [
    ('en', 320.0, 640.0, 1.4),
    ('en', 380.0, 740.0, 1.0),
    ('tr', 884.0, 1104.0, 1.0),
    ('tr', 740.0, 360.0, 1.2),
  ]) {
    testWidgets('taşmaz: $dil ${en.toInt()}x${boy.toInt()} yazı $yazi', (
      t,
    ) async {
      await ac(t, boyut: Size(en, boy), dil: dil, yazi: yazi);
      await t.tap(
        find.byTooltip(dil == 'en' ? 'Choose another agent' : 'Başka ajan seç'),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await kare(t, 'liste_${dil}_${en.toInt()}');
      await bitir(t);
    });
  }
}
