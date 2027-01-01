// Bağlı uygulamalar: izin, model ve makine seçimi, "Projeme ekle".
// KARE_DIZIN ve IKON verilirse görüntüleri de yazılır.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/uygulama_izni.dart';
import 'package:atolye/ekran/uygulamalar_ekrani.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/uygulama_secimi.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _ajan(String ad) => {
  'ad': ad,
  'surum': '1.0',
  'giris': true,
  'kurulu': true,
};

Map<String, dynamic> _arac(
  String ad,
  String baslik, {
  bool acik = true,
  bool okur = false,
  bool siler = false,
}) => {'ad': ad, 'baslik': baslik, 'acik': acik, 'okur': okur, 'siler': siler};

class _Kopru extends KopruIstemci {
  _Kopru() : super(port: 1, token: 't');
  bool projeHatasi = false;
  bool uzakBos = false; // seçilen makinede ajan kurulu değil
  final istenen = <(String, Map<String, dynamic>)>[];

  List<String> get isimler => [for (final (op, _) in istenen) op];
  Map<String, dynamic> son(String op) =>
      istenen.lastWhere((e) => e.$1 == op).$2;

  List<Map<String, dynamic>> uygulamalar = [
    {
      'paket': 'com.folio',
      'etiket': 'Folio',
      'etkin_ajan': 'claude',
      'etkin_model': 'opus',
      'oturum': 3,
      'bagli': true,
      'araclar': false,
    },
    {
      'paket': 'com.notlarim',
      'etiket': 'Notlarım',
      'etkin_ajan': 'agy',
      'etkin_model': 'neon',
      'etkin_effort': 'xhigh',
      'makine': 'evpc',
      'makine_ad': 'Ev',
      'model_adi': 'Gemini 4 Neon',
      'oturum': 1,
      'bagli': false,
      'araclar': false,
      'ajan_araclari': [
        _arac('ara', 'Notlarda ara', okur: true),
        _arac('ekle', 'Not ekle'),
        _arac('sil', 'Not sil', acik: false, siler: true),
      ],
    },
  ];
  List<Map<String, dynamic>> makineler = [
    {'kimlik': 'evpc', 'ad': 'Ev'},
  ];

  static Map<String, dynamic> _modeller(String ajan) => {
    'modeller': switch (ajan) {
      'claude' => [
        {
          'id': 'opus',
          'ad': 'Opus 5.6',
          'varsayilan': true,
          'effortlar': ['low', 'high'],
        },
        {'id': 'sonnet', 'ad': 'Sonnet 5.6', 'effortlar': <String>[]},
      ],
      'agy' => [
        {
          'id': 'neon',
          'ad': 'Gemini 4 Neon',
          'varsayilan': true,
          'effortlar': ['low', 'high'],
        },
      ],
      _ => [
        {'id': '$ajan-1', 'ad': '$ajan 1', 'varsayilan': true},
      ],
    },
    'effort_adlari': {'low': 'Düşük', 'high': 'Yüksek'},
  };

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> params = const {},
  ]) async {
    istenen.add((op, params));
    if (op == 'uygulama_projeleri' && projeHatasi) throw 'yanıt vermedi';
    return switch (op) {
      'durum' => {
        'ajanlar': [
          for (final a in ['claude', 'codex', 'agy', 'opencode', 'gemini'])
            _ajan(a),
        ],
      },
      'modeller' => _modeller('${params['ajan']}'),
      'dis_makineler' => {'makineler': makineler},
      'dis_makine' =>
        params['ajan'] == null
            ? {
                'ajanlar': uzakBos ? [] : [_ajan('agy'), _ajan('codex')],
              }
            : _modeller('${params['ajan']}'),
      'dis_istemciler' => {'istemciler': uygulamalar},
      'uygulama_projeleri' => {
        'projeler': [
          {
            'yol': '/p/x',
            'ad': 'belgeler',
            'tur': null,
            'hedefler': <String>[],
          },
          {
            'yol': '/p/notlarim',
            'ad': 'Notlarım',
            'tur': 'Flutter',
            'hedefler': ['android', 'linux'],
          },
          {'yol': '/p/d', 'ad': 'Depo takip', 'tur': 'Python', 'hedefler': []},
          {'yol': '/p/s', 'ad': 'Sipariş sitesi', 'tur': 'Node.js'},
          {'yol': '/p/o', 'ad': 'Oyun', 'tur': 'Godot'},
        ],
      },
      'oturum_ac' => {
        'oturum': {
          'id': 's1',
          'ajan': params['ajan'],
          'baslik': '',
          'cwd': params['cwd'],
        },
      },
      _ => {},
    };
  }
}

class _Calisma extends Calisma {
  _Calisma(super.ayarlar, this.kopru) {
    istemci = kopru;
    ajanlar = [
      for (final a in ['claude', 'codex', 'agy', 'opencode', 'gemini'])
        _ajan(a),
    ];
  }
  final _Kopru kopru;
  bool eski = false, birakildi = false;
  final arka = StreamController<Map<String, dynamic>>.broadcast(sync: true);

  @override
  Stream<Map<String, dynamic>> get arkaOlaylar => arka.stream;

  @override
  void dispose() {
    birakildi = true;
    super.dispose();
  }

  @override
  bool yetenek(String ad) => !eski;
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

Future<void> _kaydir(WidgetTester t, Finder f) async {
  await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await t.pump();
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
        await font(
          'monospace',
          '/usr/share/fonts/TTF/JetBrainsMono-Regular.ttf',
        );
        await font('MaterialIcons', Platform.environment['IKON'] ?? '');
      });
    }
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = boy;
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

  testWidgets('bağlı uygulamalar ve bir uygulamanın sayfası', (t) async {
    final c = await _kur();
    await goster(
      t,
      UygulamalarEkrani(calisma: c),
      const Size(386, 620),
      koyu: true,
    );
    expect(find.text('Claude · Opus 5.6 · 3 sohbet'), findsOneWidget);
    expect(
      find.text('Antigravity · Gemini 4 Neon · Ev · 1 sohbet'),
      findsOneWidget,
    );
    expect(find.text('Uygulamanı bağla'), findsOneWidget);
    await cek(t, 'u1');

    await t.tap(find.text('Notlarım'));
    await _bekle(t);
    expect(find.text('Uygulamanın modeli'), findsOneWidget);
    expect(find.textContaining('çok yüksek'), findsOneWidget);
    expect(find.text('Sormadan · yalnız okur'), findsOneWidget);
    expect(find.text('Kapalı'), findsOneWidget);
    await t.tap(find.byType(Switch).at(2));
    await _bekle(t);
    expect(c.kopru.son('dis_istemci_arac'), {
      'paket': 'com.notlarim',
      'arac': 'sil',
      'acik': true,
    });

    // Model: bu makineye alınıp Claude seçilir.
    await t.tap(find.text('Gemini 4 Neon'));
    await _bekle(t);
    await cek(t, 'u4');
    await t.tap(find.text('Bu makinede'));
    await _bekle(t);
    await t.tap(find.text('Claude'));
    await _bekle(t);
    await t.tap(find.text('Tamam'));
    await _bekle(t);
    final m = c.kopru.son('dis_istemci_model');
    expect(
      (m['paket'], m['makine'], m['ajan']),
      ('com.notlarim', '', 'claude'),
    );
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('seçim uygulamaya geri bırakılır', (t) async {
    final c = await _kur();
    c.kopru.uygulamalar = [
      {...c.kopru.uygulamalar.last, 'ajan': 'agy', 'model': 'neon'},
    ];
    await goster(t, UygulamalarEkrani(calisma: c), const Size(386, 620));
    await t.tap(find.text('Notlarım'));
    await _bekle(t);
    await t.tap(find.text('Gemini 4 Neon'));
    await _bekle(t);
    await t.ensureVisible(find.text('Uygulama seçsin'));
    await t.tap(find.text('Uygulama seçsin'));
    await _bekle(t);
    final m = c.kopru.son('dis_istemci_model');
    expect((m['paket'], m['uygulama_secsin']), ('com.notlarim', true));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('başka makine seçilince onun ajanları gelir', (t) async {
    final c = await _kur();
    await goster(
      t,
      UygulamaBaglaEkrani(calisma: c, kaynak: ModelKaynagi(c)),
      const Size(386, 1180),
    );
    expect(find.text('Flutter · Android, masaüstü'), findsOneWidget);
    await t.tap(find.text('Antigravity'));
    await _bekle(t);
    await cek(t, 'u2');
    await t.tap(find.text('OpenCode'));
    await _bekle(t);
    await t.tap(find.text('Ev'));
    await _bekle(t);
    // Orada OpenCode yok: ilk ajana geçer.
    expect(find.text('OpenCode'), findsNothing);
    expect(find.text('Gemini 4 Neon'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('ajansız makinede bağlanmaz, buraya dönülebilir', (t) async {
    final c = await _kur();
    c.kopru.uzakBos = true;
    await goster(
      t,
      UygulamaBaglaEkrani(calisma: c, kaynak: ModelKaynagi(c)),
      const Size(386, 1180),
    );
    await t.tap(find.text('Ev'));
    await _bekle(t);
    expect(find.textContaining('Bu makinede hazır ajan yok'), findsOneWidget);
    // Buradaki ajan orada varmış gibi bağlanmaz.
    for (final e in find.byType(FilledButton).evaluate()) {
      expect((e.widget as FilledButton).onPressed, isNull);
    }
    await t.tap(find.text('Bu makinede'));
    await _bekle(t);
    expect(find.text('Claude'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('"Projeme ekle" seçimi saklar, sohbeti açar', (t) async {
    final c = await _kur();
    await goster(t, UygulamalarEkrani(calisma: c), const Size(386, 1180));
    await t.tap(find.text('Uygulamanı bağla'));
    await _bekle(t);
    await t.tap(find.text('Özetle'));
    await t.tap(find.text('Antigravity'));
    await _bekle(t);
    await _kaydir(t, find.text('Projeme ekle'));
    await t.tap(find.text('Projeme ekle'));
    await _bekle(t);
    final once = c.kopru.istenen.where((e) => e.$1 == 'dis_on_secim').toList();
    expect(once.length, 2);
    expect(once.first.$2['ajan'], 'agy');
    expect(once.last.$2['sohbet'], 's1');
    expect(c.kopru.son('oturum_ac')['cwd'], '/p/notlarim');
    expect(
      c.kopru.son('gonder')['metin'],
      'Uygulamayı Atölye\'ye bağla: Seçili metni özetlesin',
    );
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('proje listesi alınamazsa yeniden denenir; ajan yoksa nedeni '
      'yazar, hazır olunca seçilir', (t) async {
    final c = await _kur();
    final ajanlar = c.ajanlar;
    c.ajanlar = [];
    c.kopru.projeHatasi = true;
    await goster(
      t,
      UygulamaBaglaEkrani(calisma: c, kaynak: ModelKaynagi(c)),
      const Size(386, 1400),
    );
    expect(find.text('Notlarım'), findsNothing);
    expect(find.textContaining('bir ajan gerekiyor'), findsOneWidget);
    c.kopru.projeHatasi = false;
    await t.tap(find.text('Yeniden dene'));
    await _bekle(t);
    expect(find.text('Yeniden dene'), findsNothing);
    c.ajanlar = ajanlar;
    c.notifyListeners();
    await _bekle(t);
    expect(find.textContaining('bir ajan gerekiyor'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('eski köprüde bağlama ve model seçimi görünmez', (t) async {
    final c = await _kur();
    c.eski = true;
    await goster(t, UygulamalarEkrani(calisma: c), const Size(386, 620));
    expect(find.text('Uygulamanı bağla'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('seçili ajana yeniden dokunmak modeli silmez', (t) async {
    final c = await _kur();
    var s = const UygulamaSecimi(ajan: 'agy', model: 'neon', effort: 'high');
    await goster(
      t,
      StatefulBuilder(
        builder: (context, yenile) => Scaffold(
          body: ModelSecici(
            kaynak: ModelKaynagi(c),
            secim: s,
            degisti: (y) => yenile(() => s = y),
          ),
        ),
      ),
      const Size(386, 620),
    );
    await t.tap(find.widgetWithText(ChoiceChip, 'Antigravity'));
    await _bekle(t);
    expect((s.model, s.effort), ('neon', 'high'));
    // Model seçilmediyse o anki varsayılanın adı saklanmaz.
    const v = UygulamaSecimi(ajan: 'agy', modelAdi: 'Gemini 4 Neon');
    expect(v.istek['model_adi'], '');
  });

  testWidgets('kaydedilemeyen seçim örnek kod sayfasında söylenir', (t) async {
    var olur = false;
    await goster(
      t,
      OrnekKodEkrani(
        secim: const UygulamaSecimi(ajan: 'agy'),
        kaydet: () async => olur ? null : throw 'bağlantı yok',
      ),
      const Size(386, 900),
    );
    expect(find.textContaining('kaydedilemedi'), findsOneWidget);
    olur = true;
    await t.ensureVisible(find.text('Yeniden dene'));
    await t.pump();
    await t.tap(find.text('Yeniden dene'));
    await _bekle(t);
    expect(find.textContaining('kaydedilemedi'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('izin kartı', (t) async {
    final c = await _kur();
    final yanitlar = <(bool, Map<String, dynamic>?)>[];
    await goster(
      t,
      Scaffold(
        body: SohbettekiUygulamaIzni(
          calisma: c,
          sohbet: 's1',
          child: const SizedBox.expand(),
        ),
      ),
      const Size(386, 620),
      koyu: true,
    );
    expect(find.byType(UygulamaIzniKarti), findsNothing);
    c.uygulamaIzni.value = (
      istek: {
        'rid': 'r',
        'ad': 'Notlarım',
        'kimlik': 'com.ornek.notlarim',
        'aciklama': 'Notunu özetler, başlık önerir',
        'program': 'notlarim',
        'sohbet': 's1',
        'secim': {'ajan': 'agy', 'model': 'neon', 'effort': 'high'},
      },
      yanit: (i, s) => yanitlar.add((i, s)),
    );
    await _bekle(t);
    expect(find.text('Göremez'), findsOneWidget);
    expect(find.text('Çalıştıramaz'), findsOneWidget);
    await cek(t, 'u3');
    // Klavye açık, az yer kalmış: taşmaz, kart kendi içinde kayar.
    t.view.physicalSize = Size(386, 190) * t.view.devicePixelRatio;
    await _bekle(t);
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.text('İzin ver'));
    await t.pump();
    await t.tap(find.text('İzin ver'));
    expect(yanitlar.single.$1, true);
    // Kartta ne görünüyorsa o kaydedilir.
    expect(yanitlar.single.$2, containsPair('ajan', 'agy'));
    expect(yanitlar.single.$2, containsPair('model', 'neon'));
    c.uygulamaIzni.value = null;
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('arkadaki makinenin izin penceresi: süresi dolunca üstündeki '
      'seçimle kapanır, bağlantısı bırakılır', (t) async {
    final c = await _kur(), yan = await _kur();
    final gezgin = GlobalKey<NavigatorState>();
    final acilan = <String>[];
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: gezgin,
        home: const Scaffold(body: Text('ana')),
      ),
    );
    final d = UygulamaIzniDinleyici(
      c,
      gezgin,
      ayriHedef: (m) {
        acilan.add(m);
        return yan;
      },
    );
    c.arka.add({
      'ev': 'uygulama_izni',
      'makine': 'ofis',
      'rid': 'r1',
      'ad': 'Notlarım',
      'kimlik': 'com.ornek.notlarim',
      'secim': {'ajan': 'claude', 'model': 'opus'},
    });
    await _bekle(t);
    expect(find.byType(UygulamaIzniKarti), findsOneWidget);
    await t.tap(find.textContaining('Opus'));
    await _bekle(t);
    expect(find.byType(ModelSecici), findsOneWidget);
    c.arka.add({'ev': 'uygulama_izni_kapandi', 'makine': 'ofis', 'rid': 'r1'});
    await _bekle(t);
    expect(find.byType(ModelSecici), findsNothing);
    expect(find.byType(UygulamaIzniKarti), findsNothing);
    expect(find.text('ana'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(acilan, ['ofis']);
    expect((yan.birakildi, c.birakildi), (true, false));
    d.dispose();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('dar, katlanır ve tablet; iki dil', (t) async {
    for (final (dil, en) in [
      ('tr', 330.0),
      ('en', 344.0),
      ('en', 884.0),
      ('tr', 1280.0),
    ]) {
      Dil.ayarla(dil);
      final c = await _kur();
      final k = ModelKaynagi(c);
      for (final (ad, w) in [
        ('liste', UygulamalarEkrani(calisma: c)),
        ('bagla', UygulamaBaglaEkrani(calisma: c, kaynak: k)),
        (
          'sayfa',
          UygulamaSayfasi(
            calisma: c,
            kaynak: k,
            paket: 'com.notlarim',
            ilk: c.kopru.uygulamalar[1],
          ),
        ),
        (
          'kod',
          OrnekKodEkrani(secim: const UygulamaSecimi(), kaydet: () async {}),
        ),
      ]) {
        await goster(t, w, Size(en, en < 600 ? 1240 : 900), koyu: en > 1000);
        await cek(t, 'g_${ad}_${dil}_${en.round()}');
        await t.pumpWidget(const SizedBox());
      }
    }
  });
}
