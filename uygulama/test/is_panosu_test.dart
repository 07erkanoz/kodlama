// İş panosu: kartlar köprülerden, süren işler canlı olaylardan; onaylanan
// örnek resimle aynı düzen. KARE_DIZIN ve IKON verilirse resimleri de yazar.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/mica.dart';
import 'package:atolye/arayuz/pano_karti.dart';
import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/is_panosu.dart';
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/is_durumu.dart';
import 'package:atolye/model/makine.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _d(String tr, String en) => Dil.ingilizce ? en : tr;
double _once(num dk) => DateTime.now().millisecondsSinceEpoch / 1000 - dk * 60;

/// Kuyruğu olan köprü: işlemleri gerçek köprü gibi uygular.
class _K extends KopruIstemci {
  _K(this.gorevler) : super(port: 1, token: 't') {
    durum.value = BaglantiDurumu.bagli;
  }
  List<Map<String, dynamic>> gorevler;
  bool duraklat = false;
  int paralel = 1, _no = 100;
  final istekler = <(String, Map<String, dynamic>)>[];

  Map<String, dynamic> al(String id) =>
      gorevler.firstWhere((g) => g['id'] == id);

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> p = const {},
  ]) async {
    istekler.add((op, p));
    switch (op) {
      case 'kuyruk_ekle':
        gorevler.add({'id': 'y${_no++}', 'durum': 'yapilacak', ...p});
      case 'kuyruk_sil':
        gorevler.removeWhere((g) => g['id'] == p['id']);
      case 'kuyruk_geri':
        gorevler.insert(
          p['yer'] as int,
          (p['gorev'] as Map).cast<String, dynamic>(),
        );
      case 'kuyruk_baslat':
        al(p['id'] as String).addAll({'durum': 'bekliyor', 'hemen': true});
      case 'kuyruk_cikar':
        al(p['id'] as String).addAll({'durum': 'yapilacak', 'hemen': null});
      case 'kuyruk_duzenle':
        al(p['id'] as String).addAll({...p});
      case 'kuyruk_sirala':
        for (final id in p['idler'] as List) {
          al(id as String)['durum'] = 'bekliyor';
        }
      case 'kuyruk_ayar':
        duraklat = p['duraklat'] as bool? ?? duraklat;
        paralel = p['paralel'] as int? ?? paralel;
      case 'kuyruk_temizle':
        gorevler.removeWhere((g) => (p['idler'] as List).contains(g['id']));
    }
    return {
      'kuyruk': jsonDecode(
        jsonEncode({
          'gorevler': gorevler,
          'duraklat': duraklat,
          'paralel': paralel,
        }),
      ),
    };
  }
}

class _C extends Calisma {
  _C(super.a, KopruIstemci k) {
    istemci = k;
  }
  bool panoVar = true;
  final onaylar = <(String, String, String)>[];
  final acilan_ = <String>[];

  @override
  bool yetenek(String ad) => ad == 'pano' && panoVar;
  @override
  List<(String, String)> get makineListesi => [
    ('yerel', 'Bu cihaz'),
    for (final m in arkaMakineler.values) (m.id, m.ad),
  ];
  @override
  String makineAdi(String id) =>
      makineListesi.where((m) => m.$1 == id).firstOrNull?.$2 ?? id;
  @override
  Future<void> onayVer(String oturum, String rid, String karar) async =>
      onaylar.add((oturum, rid, karar));
  @override
  Future<void> makinedeAc(String makine, Map<String, dynamic> ozet) async =>
      acilan_.add('$makine/${ozet['id']}');
}

Map<String, dynamic> _kart(
  String id,
  String baslik,
  String cwd,
  String ajan, {
  String durum = 'yapilacak',
  String? not_,
  Map<String, dynamic> ek = const {},
}) => {
  'id': id,
  'baslik': baslik,
  'metin': not_ ?? baslik,
  'cwd': '/p/$cwd',
  'ajan': ajan,
  'durum': durum,
  'pano': true,
  'eklenme': _once(60),
  ...ek,
};

/// Onaylanan örnek resmin işleri.
List<Map<String, dynamic>> _ornek() => [
  _kart(
    'k1',
    _d('Kapanışta takılmayı düzelt', 'Fix the hang on exit'),
    _d('oyun', 'game'),
    'claude',
    durum: 'bekliyor',
    ek: {'oncelik': true},
  ),
  _kart(
    'k2',
    _d('Sepet sayfasına kupon alanı ekle', 'Add a coupon field to the cart'),
    'market',
    'codex',
    durum: 'bekliyor',
    not_: _d('Geçersiz kuponda uyarı çıksın', 'Warn when a coupon is invalid'),
  ),
  _kart(
    'k3',
    _d('Eski resimleri küçült', 'Shrink the old images'),
    'site',
    'agy',
    ek: {'ekleyen': 'claude'},
  ),
  _kart(
    'k4',
    _d('Açılış hızını yeniden ölç', 'Measure startup time again'),
    _d('oyun', 'game'),
    'opencode',
  ),
  _kart(
    'k5',
    _d('Ödeme ekranını sadeleştir', 'Simplify the checkout'),
    'market',
    'claude',
    durum: 'calisiyor',
    ek: {'oturum': 'o5', 'baslama': _once(8.2)},
  ),
  _kart(
    'k6',
    _d('Giriş hatasını düzelt', 'Fix the sign-in error'),
    'market',
    'claude',
    durum: 'bitti',
    ek: {
      'oturum': 'o6',
      'bitis': _once(61),
      'sonuc': _d(
        'Oturum süresi **yenilenmiyordu**; düzeltildi.',
        'The session never **renewed**; fixed.',
      ),
    },
  ),
  _kart(
    'k7',
    _d('Haftalık raporu hazırla', 'Prepare the weekly report'),
    _d('notlar', 'notes'),
    'gemini',
    durum: 'bitti',
    ek: {
      'bitis': _once(190),
      'sonuc': _d('Rapor klasöre kaydedildi.', 'The report is in the folder.'),
    },
  ),
  for (var i = 0; i < 14; i++)
    _kart(
      'e$i',
      _d('Eski iş $i', 'Older task $i'),
      'site',
      'codex',
      durum: 'bitti',
      ek: {'bitis': _once(60 * 24 * (2 + i)), 'sonuc': 'tamam'},
    ),
];

Map<String, dynamic> _oturum(
  String id,
  String baslik,
  String cwd,
  String ajan, {
  bool calisiyor = true,
  num dk = 5,
}) => {
  'id': id,
  'baslik': baslik,
  'cwd': '/p/$cwd',
  'ajan': ajan,
  'durum': calisiyor ? 'calisiyor' : 'bos',
  'guncelleme': _once(dk),
};

Future<(_C, _K, IsDurumu)> _kur({List<Map<String, dynamic>>? kartlar}) async {
  SharedPreferences.setMockInitialValues({});
  final k = _K(kartlar ?? _ornek());
  final c = _C(await Ayarlar.yukle(), k)
    ..ajanlar = [
      for (final a in ['claude', 'codex', 'agy', 'opencode'])
        {'ad': a, 'kurulu': true, 'giris': true},
      {'ad': 'gemini', 'kurulu': true, 'api': true, 'giris': false},
    ]
    ..oturumlar = [
      _oturum('o5', 'x', 'market', 'claude', dk: 0),
      _oturum(
        's1',
        _d('Blog temasını yenile', 'Refresh the blog theme'),
        'site',
        'codex',
        dk: 1,
      ),
      _oturum('o6', 'x', 'market', 'claude', calisiyor: false, dk: 60),
    ];
  return (c, k, IsDurumu(c));
}

/// Canlı olaylar: biri testte, biri izin bekliyor.
void _canli(_C c, IsDurumu d) {
  final m = c.etkinMakine;
  d
    ..olay(m, {
      'ev': 'arac',
      'oturum': 'o5',
      'aid': '1',
      'ad': 'TodoWrite',
      'ozet': '',
      'girdi': {
        'todos': [
          for (var i = 0; i < 5; i++)
            {'status': i < 3 ? 'completed' : 'pending'},
        ],
      },
    })
    ..olay(m, {
      'ev': 'arac',
      'oturum': 'o5',
      'aid': '2',
      'ad': 'Bash',
      'ozet': _d('Testleri çalıştırıyor', 'Running the tests'),
      'girdi': '',
    })
    ..olay(m, {
      'ev': 'onay',
      'oturum': 's1',
      'rid': 'r1',
      'arac': 'Bash',
      'ozet': 'git push origin main',
    });
}

final _dizin = Platform.environment['KARE_DIZIN'];

Future<void> _font(String ad, String yol) async {
  final f = File(yol);
  if (!f.existsSync()) return;
  await (FontLoader(
    ad,
  )..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
}

void _boyut(WidgetTester t, Size b, [double yazi = 1]) {
  t.view
    ..physicalSize = b
    ..devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = yazi;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _ac(
  WidgetTester t,
  _C c,
  IsDurumu d, {
  bool koyu = false,
  bool canli = true,
}) async {
  await t.pumpWidget(
    RepaintBoundary(
      key: const Key('kare'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: koyu ? Tema.koyu() : Tema.acik(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => IsPanosu(calisma: c, durum: d),
                  ),
                ),
                child: const Text('aç'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('aç'));
  await t.pump(const Duration(milliseconds: 600));
  if (canli) _canli(c, d);
  await t.pump(const Duration(milliseconds: 600));
  await t.pump(const Duration(milliseconds: 600));
}

Future<void> _kapat(WidgetTester t, IsDurumu d) async {
  await t.pumpWidget(const SizedBox());
  d.dispose();
  await t.pump(const Duration(seconds: 11));
}

Finder _kartta(String baslik, Finder f) => find.descendant(
  of: find.ancestor(of: find.text(baslik), matching: find.byType(PanoKarti)),
  matching: f,
);

void main() {
  tearDown(() => Dil.ayarla('tr'));

  for (final (ad, koyu, b, dil, yazi) in [
    ('fold', false, const Size(884, 980), 'tr', 1.0),
    ('fold_koyu', true, const Size(884, 980), 'tr', 1.0),
    ('telefon', true, const Size(390, 860), 'tr', 1.0),
    ('kapak_en', false, const Size(360, 800), 'en', 1.0),
    ('tablet_en', true, const Size(1280, 800), 'en', 1.0),
    ('buyuk_yazi', false, const Size(884, 980), 'tr', 1.5),
    ('buyuk_yazi_en', true, const Size(344, 760), 'en', 1.6),
    ('yatay', true, const Size(860, 400), 'en', 1.0),
  ]) {
    testWidgets('örnekteki düzen: $ad', (t) async {
      Dil.ayarla(dil);
      _boyut(t, b, yazi);
      if (_dizin != null) {
        for (final k in ['Regular', 'Medium', 'Bold']) {
          await _font('Roboto', '/usr/share/fonts/TTF/Roboto-$k.ttf');
        }
        await _font('MaterialIcons', Platform.environment['IKON']!);
        Tema.saydam = .6;
        await t.runAsync(Mica.ornek.yenile);
      }
      final (c, _, d) = await _kur();
      await _ac(t, c, d, koyu: koyu);
      expect(t.takeException(), isNull);
      expect(find.text(_d('İş panosu', 'Task board')), findsOneWidget);
      expect(find.text(_d('Sırayla yap', 'Run in order')), findsOneWidget);
      expect(
        find.text(_d('Yapılacak bir iş yaz…', 'Write something to do…')),
        findsOneWidget,
      );
      if (_dizin != null) {
        await t.runAsync(() async {
          final r = t.renderObject(
            find.byKey(const Key('kare')),
          ) as RenderRepaintBoundary;
          final v = await (await r.toImage(pixelRatio: 1.5))
              .toByteData(format: ui.ImageByteFormat.png);
          File('$_dizin/p_$ad.png').writeAsBytesSync(v!.buffer.asUint8List());
        });
      }
      await _kapat(t, d);
    });
  }

  testWidgets('kartlar doğru sütunda, canlı hâliyle', (t) async {
    _boyut(t, const Size(1000, 1000));
    final (c, k, d) = await _kur();
    await _ac(t, c, d);
    double x(String s) => t.getTopLeft(find.text(s)).dx;
    double y(String s) => t.getTopLeft(find.text(s)).dy;
    expect(x('Kapanışta takılmayı düzelt') < 333, isTrue);
    expect(y('Sırada 1.') < y('Sırada 2.'), isTrue);
    expect(find.text('Claude buldu'), findsOneWidget);
    // Karttan açılan sohbet ikinci kez görünmez; adı kartınkidir.
    expect(x('Ödeme ekranını sadeleştir'), inInclusiveRange(333, 666));
    expect(find.text('x'), findsNothing);
    expect(find.text('Testleri çalıştırıyor'), findsOneWidget);
    expect(find.text('3/5 adım'), findsOneWidget);
    // İzin bekleyen en üstte; panoya yazılmamış sohbet de görünür.
    expect(y('Blog temasını yenile') < y('Ödeme ekranını sadeleştir'), isTrue);
    expect(
      find.text('Komut çalıştırmak istiyor: git push origin main'),
      findsOneWidget,
    );
    await t.tap(find.text('İzin ver'));
    await t.pump();
    expect(c.onaylar, [('s1', 'r1', 'izin')]);
    expect(x('Giriş hatasını düzelt') > 666, isTrue);
    expect(
      find.text('Oturum süresi yenilenmiyordu; düzeltildi.'),
      findsOneWidget,
    );
    expect(find.text('1 sa önce'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('Daha eski 10 iş'),
      200,
      scrollable: find
          .ancestor(
            of: find.text('Giriş hatasını düzelt'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.tap(find.text('Daha eski 10 iş'));
    await t.pump();
    expect(find.text('Daha eski 10 iş'), findsNothing);
    // Biten kartın sohbeti sürdürülünce kart yeniden çalışıyor görünür.
    c.oturumlar = [
      for (final o in c.oturumlar)
        o['id'] == 'o6' ? {...o, 'durum': 'calisiyor'} : o,
    ];
    d.olay(c.etkinMakine, {
      'ev': 'durum',
      'oturum': 'o6',
      'durum': 'calisiyor',
    });
    await t.pump(const Duration(milliseconds: 200));
    expect(x('Giriş hatasını düzelt'), inInclusiveRange(333, 666));
    // Başka bir cihazdan eklenen kart kendiliğinden gelir.
    expect(k.istekler.where((i) => i.$1 == 'kuyruk_listesi').length, 1);
    await _kapat(t, d);
  });

  testWidgets('başlat, sırala, sil ve geri al', (t) async {
    _boyut(t, const Size(1000, 1000));
    final (c, k, d) = await _kur();
    await _ac(t, c, d);
    (String, Map<String, dynamic>) son() => k.istekler.last;

    await t.tap(_kartta('Açılış hızını yeniden ölç', find.byTooltip('Başlat')));
    await t.pump(const Duration(milliseconds: 200));
    expect(son().$1, 'kuyruk_baslat');
    expect(son().$2['id'], 'k4');
    // Başlatılan kartta ikinci kez başlat düğmesi olmaz.
    expect(
      _kartta('Açılış hızını yeniden ölç', find.byTooltip('Başlat')),
      findsNothing,
    );
    expect(find.text('Başlıyor'), findsOneWidget);

    await t.tap(find.text('Sırayla yap'));
    await t.pumpAndSettle();
    expect(son().$1, 'kuyruk_sirala');
    expect(son().$2['idler'], ['k3']);
    expect(find.text('Sıraya girdi'), findsOneWidget);
    expect(find.text('Duraklat'), findsOneWidget);
    await t.tap(find.text('Geri al'));
    await t.pump(const Duration(milliseconds: 500));
    expect((son().$1, son().$2['id']), ('kuyruk_cikar', 'k3'));
    expect(find.text('Sırayla yap'), findsOneWidget);

    await t.longPress(find.text('Eski resimleri küçült'));
    await t.pumpAndSettle();
    await t.tap(find.text('Sil'));
    await t.pumpAndSettle();
    expect(find.text('Eski resimleri küçült'), findsNothing);
    await t.tap(find.text('Geri al'));
    await t.pumpAndSettle();
    expect(find.text('Eski resimleri küçült'), findsOneWidget);
    expect(k.gorevler.indexWhere((g) => g['id'] == 'k3'), 2);

    // Süren işe dokununca sohbeti açılır, sohbeti olmayan bitmiş iş kartı açar.
    await t.tap(find.text('Haftalık raporu hazırla'));
    await t.pumpAndSettle();
    expect(find.text('Yeniden yap'), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.tap(find.text('Ödeme ekranını sadeleştir'));
    await t.pumpAndSettle();
    expect(c.acilan_, ['${c.etkinMakine}/o5']);
    await _kapat(t, d);
  });

  testWidgets('kart düzenlenir; yalnız değişen gider', (t) async {
    _boyut(t, const Size(390, 860));
    final (c, k, d) = await _kur();
    await _ac(t, c, d, canli: false);
    await t.tap(find.text('Eski resimleri küçült'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.tap(find.text('Öncelikli').last);
    await t.enterText(find.byType(TextField).at(2), 'assets içindekiler');
    await t.pump();
    await t.tap(find.text('Kaydet'));
    await t.pumpAndSettle();
    expect(k.istekler.last.$1, 'kuyruk_duzenle');
    expect(k.istekler.last.$2, {
      'id': 'k3',
      'metin': 'assets içindekiler',
      'oncelik': true,
    });
    await _kapat(t, d);
  });

  testWidgets('yeni iş: projenin ajanı hazır gelir, kutu boşalır', (t) async {
    _boyut(t, const Size(390, 860));
    final (c, k, d) = await _kur();
    await _ac(t, c, d);
    // Süzgeç projeyi seçer: yeni iş oraya yazılır.
    await t.ensureVisible(find.text('site').first);
    await t.pump();
    await t.tap(find.text('site').first);
    await t.pump();
    expect(find.text('Ödeme ekranını sadeleştir'), findsNothing);
    await t.enterText(find.byType(TextField), '  Menüyü toparla ');
    await t.pump();
    await t.tap(find.byTooltip('İş panosuna ekle'));
    await t.pump(const Duration(milliseconds: 200));
    final (op, p) = k.istekler.last;
    expect(op, 'kuyruk_ekle');
    expect(
      (p['pano'], p['metin'], p['cwd'], p['ajan']),
      (true, 'Menüyü toparla', '/p/site', 'codex'),
    );
    expect(find.text('Menüyü toparla'), findsOneWidget, reason: 'kartta');
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    // Telefonda öteki sekmeler.
    await t.tap(find.text('Bitti 14'));
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('Eski iş 0'), findsOneWidget);
    expect(
      find.text('İzin ver'),
      findsOneWidget,
      reason: 'izin her sekmede üstte',
    );
    await _kapat(t, d);
  });

  testWidgets('arama ve seçenekler', (t) async {
    _boyut(t, const Size(1000, 1000));
    final (c, k, d) = await _kur();
    await _ac(t, c, d);
    await t.tap(find.byTooltip('Ara'));
    await t.pump();
    await t.enterText(find.byType(TextField).first, 'kupon');
    await t.pump();
    expect(find.byType(PanoKarti), findsOneWidget);
    await t.tap(find.byTooltip('Aramayı kapat'));
    await t.pump();
    await t.tap(find.byTooltip('Seçenekler'));
    await t.pumpAndSettle();
    await t.tap(find.text('2 iş'), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(k.paralel, 2);
    await t.tap(find.byTooltip('Seçenekler'));
    await t.pumpAndSettle();
    await t.tap(find.text('Bitenleri temizle'));
    await t.pumpAndSettle();
    expect(k.gorevler.map((g) => g['id']), ['k1', 'k2', 'k3', 'k4', 'k5']);
    await _kapat(t, d);
  });

  testWidgets('iki makinenin kartları bir arada; istek kartın makinesine '
      'gider', (t) async {
    _boyut(t, const Size(1000, 1000));
    final (c, k, d) = await _kur();
    final uzak = _K([_kart('u1', 'Yedeği dene', 'yedek', 'codex')]);
    c.arkaMakineler['m2'] =
        Makine(id: 'm2', ad: 'ofis', tunel: () async => throw 'yok')
          ..istemci = uzak
          ..yetenekler = {'pano'}
          ..ajanlar = [
            {'ad': 'codex', 'kurulu': true, 'giris': true},
          ]
          ..oturumlar = [_oturum('z', 'z', 'yedek', 'codex', calisiyor: false)];
    await _ac(t, c, d);
    expect(_kartta('Yedeği dene', find.text('ofis')), findsOneWidget);
    await t.tap(_kartta('Yedeği dene', find.byTooltip('Başlat')));
    await t.pump(const Duration(milliseconds: 200));
    expect(uzak.istekler.last.$1, 'kuyruk_baslat');
    expect(k.istekler.any((i) => i.$1 == 'kuyruk_baslat'), isFalse);
    await t.ensureVisible(find.text('yedek').first);
    await t.pump();
    await t.tap(find.text('yedek').first);
    await t.pump();
    await t.enterText(find.byType(TextField), 'Uzak iş');
    await t.pump();
    await t.tap(find.byTooltip('İş panosuna ekle'));
    await t.pump(const Duration(milliseconds: 200));
    expect(uzak.istekler.last.$1, 'kuyruk_ekle');
    expect(uzak.istekler.last.$2['cwd'], '/p/yedek');
    // Yazarken makine koparsa iş başka makineye gitmez, yazılan da silinmez.
    await t.enterText(find.byType(TextField), 'Kopan iş');
    await t.pump();
    c.arkaMakineler['m2']!.istemci = null;
    await t.pump(const Duration(seconds: 31));
    final once = k.istekler.length;
    await t.tap(find.byTooltip('İş panosuna ekle'));
    await t.pump(const Duration(milliseconds: 200));
    expect(k.istekler.length, once);
    expect(find.text('Kopan iş'), findsOneWidget);
    await _kapat(t, d);
  });

  testWidgets('eski köprüde süren işler yine görünür', (t) async {
    _boyut(t, const Size(390, 860));
    final (c, k, d) = await _kur();
    c.panoVar = false;
    await _ac(t, c, d);
    expect(k.istekler, isEmpty);
    expect(
      find.text('Köprüyü güncelleyince kart eklenebilir.'),
      findsOneWidget,
    );
    await t.tap(find.text('Çalışıyor 2'));
    await t.pump();
    expect(find.text('Blog temasını yenile'), findsOneWidget);
    await _kapat(t, d);
  });

  testWidgets('ekran açılınca ve bağlantı kopunca yazılan iş durur', (t) async {
    _boyut(t, const Size(390, 860));
    final (c, k, d) = await _kur();
    await _ac(t, c, d, canli: false);
    await t.enterText(find.byType(TextField), 'Yarım yazı');
    t.view.physicalSize = const Size(884, 980);
    await t.pump();
    expect(find.text('Yarım yazı'), findsOneWidget);
    c.panoVar = false;
    await t.pump(const Duration(seconds: 31));
    expect(find.text('Yarım yazı'), findsOneWidget);
    c.panoVar = true;
    await t.pump(const Duration(seconds: 31));
    await t.tap(find.byTooltip('İş panosuna ekle'));
    await t.pump(const Duration(milliseconds: 200));
    final ek = k.istekler.lastWhere((i) => i.$1 == 'kuyruk_ekle');
    expect(ek.$2['metin'], 'Yarım yazı');
    await _kapat(t, d);
  });

  testWidgets('boş pano', (t) async {
    _boyut(t, const Size(390, 860));
    final (c, _, eski) = await _kur(kartlar: []);
    eski.dispose();
    c.oturumlar = [];
    final d = IsDurumu(c);
    c.projeler = [
      {'ad': 'market', 'yol': '/p/market'},
    ];
    await _ac(t, c, d, canli: false);
    expect(
      find.text('Aklına gelen işi aşağıya yaz; istediğinde başlatırsın.'),
      findsOneWidget,
    );
    expect(find.text('market'), findsOneWidget, reason: 'proje hazır');
    expect(find.text('Sırayla yap'), findsNothing);
    await _kapat(t, d);
  });

  testWidgets('sohbetteki yanıt ve mesaj karta dönüşür', (t) async {
    _boyut(t, const Size(900, 900));
    final (c, k, d) = await _kur(kartlar: []);
    final s = Sohbet(k, _oturum('o9', 'Sohbet', 'market', 'codex'));
    s
      ..isle({'ev': 'kullanici', 'metin': 'Menüyü düzelt'})
      ..isle({
        'ev': 'metin',
        'anahtar': 'm',
        'metin': '## Sıradaki iş\n\nKupon alanı **eksik**.',
      })
      ..isle({'ev': 'bitti'});
    await t.pumpWidget(
      MaterialApp(
        theme: Tema.acik(),
        home: Scaffold(
          body: SohbetGorunumu(calisma: c, sohbet: s),
        ),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byTooltip('İş panosuna ekle'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final p = k.istekler.lastWhere((i) => i.$1 == 'kuyruk_ekle').$2;
    expect(
      (p['baslik'], p['ajan'], p['cwd'], p['kaynak']),
      ('Sıradaki iş', 'codex', '/p/market', 'o9'),
    );
    expect(p['metin'], contains('Kupon alanı'));
    expect(find.text('İş panosuna eklendi'), findsOneWidget);
    await t.tap(find.text('Geri al'));
    await t.pump(const Duration(milliseconds: 400));
    expect(k.gorevler, isEmpty);
    await _kapat(t, d);
  });
}
