// Kendi modelin: bulunan sunucuyu ekleme, hesapla ve adresle bağlanma, model
// panelinde gruplar. KARE_DIZIN ve IKON verilirse görüntüleri de yazılır.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/ajan_ayarlari.dart';
import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/kendi_modelin.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/inceleyen.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _m(
  String id,
  String ad, {
  List<String> effort = const [],
  int? sinir,
  bool? arac = true,
  bool sohbet = true,
  bool acik = true,
  bool belirsiz = false,
}) => {
  'id': id,
  'ad': ad,
  'effortlar': effort,
  'sinir': sinir,
  'arac': arac,
  'sohbet': sohbet,
  'acik': acik,
  'belirsiz': belirsiz,
};

class _Kopru extends KopruIstemci {
  _Kopru() : super(port: 1, token: 't');
  final istenen = <(String, Map<String, dynamic>)>[];
  Map<String, dynamic> son(String op) =>
      istenen.lastWhere((e) => e.$1 == op).$2;
  List<Map<String, dynamic>> bagli = [];
  bool cok = false, listeYok = false;

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> params = const {},
  ]) async {
    istenen.add((op, params));
    switch (op) {
      case 'kendi_liste':
        return {'baglantilar': bagli};
      case 'kendi_bul':
        return {
          'bulunan': [
            if (!bagli.any((b) => b['ad'] == 'Ollama'))
              {
                'ad': 'Ollama',
                'adres': 'http://127.0.0.1:11434',
                'tur': 'ollama',
                'modeller': 2,
              },
          ],
        };
      case 'kendi_incele':
        if (listeYok) {
          return {
            'adres': params['adres'],
            'tur': 'qwen',
            'modeller': <Object>[],
            'liste_yok': true,
          };
        }
        return {
          'adres': params['adres'],
          'tur': 'openai',
          'modeller': cok
              ? [
                  for (var i = 0; i < 300; i++)
                    _m('m/$i', 'Model $i', acik: false, sinir: 1000000),
                ]
              : [
                  _m('e', 'Nomic Embed', sohbet: false, acik: false),
                  _m('g', 'Gemma 3 12B', arac: false, acik: false),
                  _m('q', 'Qwen3 8B', effort: ['none', 'on'], sinir: 40960),
                  _m(
                    'o',
                    'GPT OSS 20B',
                    effort: ['low', 'medium', 'high'],
                    sinir: 131072,
                  ),
                  if (params['adres'] == 'http://belirsiz')
                    _m('b', 'Bilinmeyen', belirsiz: true),
                ],
        };
      case 'kendi_kaydet':
        bagli = [
          {...params, 'id': 'x', 'anahtar_var': params['anahtar'] != null},
        ];
        return bagli.first;
      case 'kendi_kaldir':
        bagli = [];
    }
    return {};
  }
}

class _Calisma extends Calisma {
  _Calisma(super.ayarlar, this.kopru) {
    istemci = kopru;
    modeller['kendi'] = [
      {
        'id': 'd/f',
        'ad': 'DeepSeek V4.1 Flash',
        'aciklama': 'Hızlı ve ucuz',
        'grup': 'DeepSeek',
        'effortlar': ['low', 'high', 'max'],
        'varsayilan': true,
      },
      {
        'id': 'd/p',
        'ad': 'DeepSeek V4 Pro',
        'aciklama': 'Zor işler',
        'grup': 'DeepSeek',
        'effortlar': ['low', 'high', 'max'],
      },
      {
        'id': 'o/q',
        'ad': 'Qwen3 8B',
        'aciklama': 'Ücretsiz, bilgisayarında',
        'grup': 'Ollama',
        'yerel': true,
        'effortlar': ['none', 'on'],
      },
      {
        'id': 'l/m',
        'ad': 'Mistral Small',
        'aciklama': 'Kendi sunucun',
        'grup': 'LM Studio',
        'effortlar': <String>[],
      },
    ];
  }
  final _Kopru kopru;

  @override
  bool yetenek(String ad) => true;

  @override
  Future<void> yenile() async {}

  @override
  Future<void> modelleriYukle(String ajan, {bool tazele = false}) async {}
}

Future<_Calisma> _kur() async {
  SharedPreferences.setMockInitialValues({});
  return _Calisma(await Ayarlar.yukle(), _Kopru());
}

Future<void> _bekle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];
  final anahtar = GlobalKey();

  setUp(() => Dil.ayarla('tr'));
  tearDown(() => Dil.ayarla('tr'));

  Future<void> goster(
    WidgetTester t,
    Widget w,
    Size boy, {
    bool koyu = false,
    double yazi = 1,
  }) async {
    if (dizin != null) {
      await t.runAsync(() async {
        Future<void> font(String aile, String yol) async {
          final f = File(yol);
          if (!f.existsSync()) return;
          await (FontLoader(aile)..addFont(
                Future.value(ByteData.sublistView(f.readAsBytesSync())),
              ))
              .load();
        }

        for (final k in ['Regular', 'Medium', 'Bold']) {
          await font('Roboto', '/usr/share/fonts/TTF/Roboto-$k.ttf');
        }
        await font('MaterialIcons', Platform.environment['IKON'] ?? '');
      });
    }
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = boy;
    t.platformDispatcher.textScaleFactorTestValue = yazi;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.view.reset);
    final tema = koyu ? Tema.koyu() : Tema.acik();
    await t.pumpWidget(
      RepaintBoundary(
        key: anahtar,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: tema.copyWith(
            textTheme: tema.textTheme.apply(fontFamily: 'Roboto'),
            platform: TargetPlatform.android,
          ),
          home: w,
        ),
      ),
    );
    await _bekle(t);
  }

  Future<void> cek(WidgetTester t, String ad) async {
    expect(t.takeException(), isNull);
    if (dizin == null) return;
    void duzelt(RenderObject o) {
      if (o is RenderParagraph && o.text is TextSpan) {
        final y = o.text as TextSpan;
        if (y.style?.fontFamily == null) {
          o.text = TextSpan(
            text: y.text,
            children: y.children,
            style: (y.style ?? const TextStyle()).copyWith(
              fontFamily: 'Roboto',
            ),
          );
        }
      }
      o.visitChildren(duzelt);
    }

    duzelt(anahtar.currentContext!.findRenderObject()!);
    await t.pump();
    await t.runAsync(() async {
      final r =
          anahtar.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final png = await (await r.toImage(pixelRatio: 2))
          .toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  testWidgets('bulunan sunucu tek dokunuşla eklenir, sonra kaldırılır', (
    t,
  ) async {
    final c = await _kur();
    await goster(
      t,
      KendiModelinEkrani(calisma: c),
      const Size(386, 560),
      koyu: true,
    );
    expect(find.text('Bilgisayarında bulundu'), findsOneWidget);
    await cek(t, 'k1');
    await t.tap(find.text('Ekle').first);
    await _bekle(t);
    final k = c.kopru.son('kendi_kaydet');
    expect((k['ad'], (k['modeller'] as List).length), ('Ollama', 4));
    expect(find.text('Bilgisayarında bulundu'), findsNothing);
    expect(find.text('Bağlı'), findsOneWidget);
    await cek(t, 'k1b');
    await t.tap(find.text('Ollama'));
    await _bekle(t);
    await t.tap(find.byTooltip('Kaldır'));
    await _bekle(t);
    await t.tap(find.text('Kaldır').last);
    await _bekle(t);
    expect(c.kopru.son('kendi_kaldir'), {'id': 'x'});
    expect(find.text('Bağlı'), findsNothing);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('bağlı hesap düzenlenirken anahtar yeri görünür, adres gizli; '
      'aynı adlı başka sunucuda tersi', (t) async {
    for (final (adres, bilinen) in [
      ('https://api.deepseek.com/v1', true),
      ('http://192.168.1.20:1234/v1', false),
    ]) {
      final c = await _kur();
      c.kopru.bagli = [
        {
          'id': 'd',
          'ad': 'DeepSeek',
          'tur': 'deepseek',
          'adres': adres,
          'anahtar_var': true,
          'modeller': [_m('o', 'O')],
        },
      ];
      await goster(t, KendiModelinEkrani(calisma: c), const Size(386, 900));
      await t.tap(find.text('DeepSeek').first);
      await _bekle(t);
      expect(
        find.text('Anahtarını buradan al'),
        bilinen ? findsOneWidget : findsNothing,
      );
      expect(find.text(adres), bilinen ? findsNothing : findsOneWidget);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('başka sunucu: adres denenir, modeller seçilir', (t) async {
    final c = await _kur();
    await goster(t, ModelSunucusuEkrani(calisma: c), const Size(386, 680));
    await t.enterText(find.byType(TextField).first, 'http://192.168.1.20:1234');
    await t.pump();
    await t.tap(find.text('Bağlan'));
    await _bekle(t);
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();
    expect(find.textContaining('Bağlandı · 4 model bulundu'), findsOneWidget);
    expect(
      find.text('Düşünmesi açılıp kapanır · 41 bin jeton'),
      findsOneWidget,
    );
    expect(find.text('Düşünme gücü: 3 düzey · 131 bin jeton'), findsOneWidget);
    await cek(t, 'k2');
    await t.tap(find.byType(Switch).first);
    await t.pump();
    await t.scrollUntilVisible(
      find.text('Ekle'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pump();
    await t.tap(find.text('Ekle'));
    await _bekle(t);
    final k = c.kopru.son('kendi_kaydet');
    expect(k['adres'], 'http://192.168.1.20:1234');
    expect(
      [
        for (final m in k['modeller'] as List)
          if (m['acik'] == true) m['id'],
      ],
      ['o'],
    );
  });

  testWidgets('bildirilmeyen düzeyi kullanıcı seçer; adres değişince '
      'eski liste kaydedilemez', (t) async {
    final c = await _kur();
    await goster(t, ModelSunucusuEkrani(calisma: c), const Size(820, 1100));
    await t.enterText(find.byType(TextField).first, 'http://belirsiz');
    await t.pump();
    await t.tap(find.text('Bağlan'));
    await _bekle(t);
    await t.tap(find.text('Bilinmeyen'));
    await _bekle(t);
    await t.tap(find.text('Açılıp kapanır'));
    await _bekle(t);
    await t.tapAt(const Offset(10, 10));
    await _bekle(t);
    expect(find.text('Düşünmesi açılıp kapanır'), findsOneWidget);
    await cek(t, 'k2_tablet');
    await t.enterText(find.byType(TextField).first, 'http://baska');
    await t.pump();
    expect(find.text('Ekle'), findsNothing);
    expect(find.text('Bağlan'), findsOneWidget);
  });

  testWidgets('yüzlerce model aranır; listesiz sunucuda ad yazılır', (t) async {
    final c = await _kur();
    c.kopru.cok = true;
    Widget ekran(String ad) => ModelSunucusuEkrani(
      key: ValueKey(ad),
      calisma: c,
      ad: ad,
      adres: 'https://x',
      anahtarAdresi: 'https://x/keys',
    );
    await goster(t, ekran('OpenRouter'), const Size(360, 700), yazi: 1.5);
    await t.enterText(find.byType(TextField), 'sk-deneme');
    await t.pump();
    await t.tap(find.text('Bağlan'));
    await _bekle(t);
    await t.enterText(find.byType(TextField).last, 'Model 299');
    await t.pump();
    expect(find.text('1 milyon jeton'), findsOneWidget);
    await cek(t, 'k_ara');

    c.kopru.listeYok = true;
    await goster(t, ekran('Qwen'), const Size(386, 760));
    await t.tap(find.text('Bağlan'));
    await _bekle(t);
    await t.tap(find.text('Model adı yaz'));
    await _bekle(t);
    await t.enterText(find.byType(TextField).last, 'qwen4 max');
    await t.tap(find.text('Ekle').last);
    await _bekle(t);
    expect(find.textContaining('Model adında boşluk olmaz'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Model adı yaz'));
    await _bekle(t);
    await t.enterText(find.byType(TextField).last, 'qwen4-max');
    await t.tap(find.text('Ekle').last);
    await _bekle(t);
    await t.tap(find.text('Ekle'));
    await _bekle(t);
    expect(
      (c.kopru.son('kendi_kaydet')['modeller'] as List).single['id'],
      'qwen4-max',
    );
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('model paneli: gruplar ve modele göre düzeyler', (t) async {
    final c = await _kur();
    String? model, effort;
    await goster(
      t,
      Scaffold(
        body: StatefulBuilder(
          builder: (_, ayarla) => modelCipi(
            calisma: c,
            ajan: 'kendi',
            model: model,
            effort: effort,
            altBaslik: 'Bu sohbetin modeli',
            sec: (m, e) => ayarla(() {
              model = m;
              effort = e;
            }),
          ),
        ),
      ),
      const Size(386, 760),
      koyu: true,
    );
    await t.tap(find.text('DeepSeek V4.1 Flash'));
    await _bekle(t);
    expect(find.text('Varsayılan'), findsOneWidget, reason: 'yalnız düzeyde');
    for (final x in ['DEEPSEEK', 'OLLAMA', 'LM STUDIO']) {
      expect(find.text(x), findsOneWidget);
    }
    await t.tap(find.text('Yüksek'));
    await _bekle(t);
    expect((model, effort), (null, 'high'));
    await cek(t, 'k3');
    await t.tap(find.text('Qwen3 8B'));
    await _bekle(t);
    expect((model, effort), ('o/q', null));
    await t.tap(find.text('Açık'));
    await _bekle(t);
    expect(effort, 'on');
    await cek(t, 'k4');
    await t.tap(find.text('Mistral Small'));
    await _bekle(t);
    expect(find.text('DÜŞÜNME GÜCÜ'), findsNothing);
  });

  testWidgets('bağlı model yoksa Codex\'in metni ve düzeyleri görünmez', (
    t,
  ) async {
    final c = await _kur();
    for (final yuklendi in [false, true]) {
      if (yuklendi) {
        c.modeller['kendi'] = [];
      } else {
        c.modeller.remove('kendi');
      }
      final l = ajanAyarBolumleri(
        calisma: c,
        ajan: 'kendi',
        model: null,
        effort: null,
        mod: 'sor',
        modelSec: (_) {},
        effortSec: (_) {},
        modSec: (_) {},
      );
      expect(l.map((b) => b.baslik), ['Model', 'Onay biçimi']);
      expect(
        l.first.secenekler.single.$2,
        yuklendi ? 'Bağlı model yok' : 'Modeller yükleniyor…',
      );
      expect(l.first.secenekler.single.$4, false);
    }
    await t.pumpWidget(const SizedBox());
  });

  test('inceleyen: bağlıysa listede, kendiliğinden seçilmez', () {
    Map<String, dynamic> a(String ad, {bool api = false}) => {
      'ad': ad,
      'kurulu': true,
      'giris': true,
      'api': api,
    };
    final l = [a('claude'), a('kendi', api: true)];
    expect(
      inceleyenler(l, yazan: 'claude').map((x) => x.$1),
      contains('kendi'),
    );
    expect(
      inceleyenler([a('claude')], yazan: 'claude').map((x) => x.$1),
      isNot(contains('kendi')),
    );
    expect(inceleyenSec(l, yazan: 'claude'), 'claude');
    expect(inceleyenSec(l, yazan: 'claude', istenen: ['kendi']), 'kendi');
  });

  testWidgets('İngilizce', (t) async {
    Dil.ayarla('en');
    final c = await _kur();
    await goster(t, KendiModelinEkrani(calisma: c), const Size(340, 700));
    expect(find.text('Found on your computer'), findsOneWidget);
    await cek(t, 'k_en');
  });
}
