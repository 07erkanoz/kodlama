import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/kota_dugmesi.dart';
import 'package:atolye/arayuz/kullanim.dart';
import 'package:atolye/arayuz/mica.dart';
import 'package:atolye/arayuz/pencere.dart';
import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/ana_ekran.dart';
import 'package:atolye/ekran/araclar_ekrani.dart';
import 'package:atolye/ekran/dosyalar.dart';
import 'package:atolye/ekran/ayar_gorunum.dart';
import 'package:atolye/ekran/ayarlar_ekrani.dart';
import 'package:atolye/ekran/oturum_listesi.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/makine.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Yeni tema, sol menü, kullanım ve ayarlar: her boyda sığar, menünün işleri
/// doğru makineye gider. `KARE_DIZIN` verilirse ekranların resmi de yazılır
/// (emülatörsüz görmek için).
class _K extends KopruIstemci {
  _K() : super(port: 1, token: 't');
  final istekler = <(String, Map<String, dynamic>)>[];
  List<Map<String, dynamic>> Function()? kayitlar;

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> p = const {},
  ]) async {
    istekler.add((op, p));
    final simdi = DateTime.now().millisecondsSinceEpoch / 1000;
    final ayar = switch (op) {
      'durum' => {
        'surum': Calisma.gerekenKopruSurumu,
        'plan_akisi': true,
        'ajanlar': [
          for (final ad in ['claude', 'codex', 'agy', 'opencode'])
            {
              'ad': ad,
              'kurulu': true,
              'giris': true,
              'surum': '2.4.1',
              'guncel': ad != 'codex',
              if (ad == 'codex') 'yeni_surum': '9.9.9',
            },
          {'ad': 'gemini', 'kurulu': true, 'api': true, 'giris': false},
        ],
      },
      'gorev_varsayilanlari' => {
        'varsayilanlar': {
          '*': {'ajan': 'claude'},
        },
      },
      'gh_durum' => {'kurulu': true, 'giris': true, 'kullanici': 'deneme'},
      'ssh_durum' => {
        'anahtar': 'ssh-ed25519 AAAA deneme',
        'sunucular': [
          {'ad': 'sunucu', 'host': '10.0.0.2', 'kullanici': 'deneme'},
        ],
      },
      'arac_liste' => {
        'araclar': [
          {
            'ad': 'polyhaven',
            'komut': ['x', '--belge-mcp', 'polyhaven'],
            'ajanlar': {
              'claude': {'durum': 'hazir'},
              'codex': {'durum': 'hazir'},
            },
          },
        ],
        'ajanlar': ['claude', 'codex', 'agy'],
        'isler': <Map>[],
      },
      'araclar' => {
        'paket_yoneticisi': 'pacman',
        'araclar': [
          for (var i = 0; i < 18; i++) {'ad': 'arac$i', 'surum': '1.$i'},
        ],
      },
      'zaman_liste' => {
        'isler': [
          for (final ad in ['Sabah özeti', 'Yedek'])
            {
              'id': ad,
              'ad': ad,
              'ajan': 'claude',
              'cwd': '/p/market',
              'saat': '09:00',
              'acik': true,
            },
        ],
      },
      'cihaz_listesi' => {
        'cihazlar': [
          {'kimlik': 'a', 'ad': 'ofis', 'tur': 'linux', 'bu': true},
          {
            'kimlik': 'b',
            'ad': Dil.ingilizce ? 'Phone' : 'Telefon',
            'tur': 'android',
            'bagli': true,
          },
          {
            'kimlik': 'c',
            'ad': Dil.ingilizce ? 'home' : 'ev',
            'tur': 'linux',
            'bagli': false,
            'son': simdi - 30 * 3600,
          },
        ],
      },
      'tailscale_durum' => {
        'destek': defaultTargetPlatform != TargetPlatform.android,
        'kurulu': true,
        'bagli': true,
        'ad': 'ofis',
        'makine': 'ofis',
      },
      'ts_dinle_durum' => {'acik': true, 'dinliyor': true, 'port': 8765},
      'bildirim_ayari' => {
        'ayar': {'acik': true, 'konu': 'deneme'},
      },
      'komsu_bilgi' => {'acik': true, 'komsular': []},
      _ => null,
    };
    if (ayar != null) return ayar;
    return op == 'oturum_duzenle'
        ? {
            'oturum': {
              ...?kayitlar
                  ?.call()
                  .where((o) => o['id'] == p['oturum'])
                  .firstOrNull,
              'baslik': ?p['baslik'],
              if (p['sabit'] is bool) 'sabit': p['sabit'] == true ? 5.0 : 0,
            },
          }
        : {};
  }
}

class _C extends Calisma {
  _C(super.a, KopruIstemci k) {
    istemci = k;
  }
  Sohbet? s;
  bool asistanVar = false;
  @override
  Sohbet? get secili => s;
  @override
  bool yetenek(String ad) =>
      ad == 'asistan' && asistanVar ||
      const {
        'ara',
        'kota_oku',
        'kullanim',
        'sohbet_duzeni',
        'plan_akisi',
        'gorev_ajani',
        'gorev_varsayilani',
        'kendi_model',
        'cihaz_anahtari',
        'komsu',
        'zamanlanmis',
        'proje_izni',
        'genel_hafiza',
        'tailscale_yerel',
        'ts_dogrudan',
        'ajan_guncelle',
        'araclar',
        'bildirim',
        'kopru_profili',
      }.contains(ad);
  @override
  Future<bool> kopruyuGuncelle() async => false;
  @override
  List<(String, String)> get makineListesi => [
    ('yerel', 'Bu cihaz'),
    for (final m in arkaMakineler.values) (m.id, m.ad),
  ];
}

/// Taslakta çizilmeyen sayfalar: aynı düzende, her boyda sığmalı.
const _sayfalar = [
  'izinler',
  'hafiza',
  'zaman',
  'ses',
  'sunucular',
  'araclar',
  'bildirim',
  'kilit',
  'surum',
];

final _dizin = Platform.environment['KARE_DIZIN'];

Future<void> _font(String ad, String yol) async {
  final f = File(yol);
  if (!f.existsSync()) return;
  await (FontLoader(
    ad,
  )..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
}

/// Ajanın araya yazdığı düşünceler: ayara göre açık durur ya da katlanır.
void _dusunceEkle(_C c) {
  final en = Dil.ingilizce;
  final s = c.s!;
  void arac(String id, String ad, String ozet) {
    s.isle({'ev': 'arac', 'aid': id, 'ad': ad, 'ozet': ozet, 'girdi': ''});
    s.isle({'ev': 'arac_sonuc', 'aid': id, 'cikti': '…'});
  }

  s.isle({
    'ev': 'kullanici',
    'metin': en
        ? 'The window sometimes stays open after I close it.'
        : 'Pencereyi kapatınca bazen arkada açık kalıyor.',
  });
  s.isle({
    'ev': 'dusunce',
    'anahtar': 'd1',
    'metin': en
        ? 'The save runs in the background while the window closes, so the app waits for it. I will check the closing order first.'
        : 'Pencere kapanırken kayıt arkada sürüyor, uygulama da onu bekliyor. Önce kapanış sırasına bakıyorum.',
  });
  arac('b', 'Bash', 'make test');
  s.isle({
    'ev': 'dusunce',
    'anahtar': 'd2',
    'metin': en
        ? '**Cause found**\n\nThe save in `lib/kayit.dart` never times out. I am adding a guard that ends it after three seconds.'
        : '**Neden bulundu**\n\n`lib/kayit.dart` içindeki kayıt hiç zaman aşımına uğramıyor. Üç saniyede bitiren bir bekçi ekliyorum.',
  });
  arac('e', 'Edit', 'lib/kayit.dart');
  s.isle({
    'ev': 'metin',
    'anahtar': 'm2',
    'metin': en
        ? 'Fixed: the app now closes within three seconds.'
        : 'Düzelttim: uygulama artık en geç üç saniyede kapanıyor.',
  });
  s.isle({'ev': 'bitti'});
}

/// Yeni sohbet ekranındaki Asistan geçmişi.
void _asistanEkle(_C c) {
  final en = Dil.ingilizce;
  final simdi = DateTime.now().millisecondsSinceEpoch / 1000;
  c.asistanVar = true;
  c.ajanlar = [
    for (final a in ['claude', 'codex', 'agy', 'opencode', 'gemini'])
      {'ad': a, 'kurulu': a != 'gemini', 'giris': true},
  ];
  c.oturumlar = [
    ...c.oturumlar,
    for (final (i, b) in [
      en ? 'Can you review the project?' : 'Projeyi bir inceler misin?',
      en
          ? 'The app crashes on the phone when it opens, can you look?'
          : 'Telefonda uygulama açılırken çöküyor, bakar mısın?',
      tx('Asistan'),
      tx('Asistan'),
    ].indexed)
      {
        'id': 'as$i',
        'baslik': b,
        'ajan': 'codex',
        'cwd': '/p/asistan',
        'durum': 'bos',
        'asistan': true,
        'guncelleme': simdi - (i + 1) * 90000,
      },
  ];
}

Future<_C> _kur({bool sohbet = true}) async {
  SharedPreferences.setMockInitialValues({'kurulumBitti': true});
  final en = Dil.ingilizce;
  final k = _K();
  final c = _C(await Ayarlar.yukle(), k);
  final simdi = DateTime.now().millisecondsSinceEpoch / 1000;
  Map<String, dynamic> o(
    String id,
    String b,
    String a,
    String cwd, {
    bool calisiyor = false,
    num dk = 5,
    num sabit = 0,
  }) => {
    'id': id,
    'baslik': b,
    'ajan': a,
    'cwd': '/p/$cwd',
    'durum': calisiyor ? 'calisiyor' : 'bos',
    'guncelleme': simdi - dk * 60,
    if (sabit > 0) 'sabit': sabit,
  };
  c.oturumlar = [
    o(
      '6',
      en ? 'Release checklist' : 'Yayın kontrol listesi',
      'codex',
      'market',
      dk: 180,
      sabit: 2,
    ),
    o(
      '7',
      en ? 'Logo ideas' : 'Logo fikirleri',
      'gemini',
      'site',
      dk: 1700,
      sabit: 1,
    ),
    o('2', en ? 'Cart tests' : 'Sepet testleri', 'codex', 'market', dk: 20),
    o(
      '1',
      en ? 'Simplify the checkout' : 'Ödeme ekranını sadeleştir',
      'claude',
      'market',
      calisiyor: true,
      dk: 30,
    ),
    o(
      '3',
      en ? 'Measure startup time' : 'Açılış hızını ölç',
      'agy',
      en ? 'game' : 'oyun',
      dk: 40,
    ),
  ];
  final ofisK = _K()..durum.value = BaglantiDurumu.bagli;
  c.arkaMakineler['o'] =
      Makine(id: 'o', ad: 'ofis', tunel: () async => throw 'yok')
        ..istemci = ofisK
        ..yetenekler = {'sohbet_duzeni'}
        ..oturumlar = [
          o(
            '4',
            en ? 'Blog theme' : 'Blog teması',
            'opencode',
            'site',
            calisiyor: true,
            dk: 3,
          ),
          o(
            '5',
            en ? 'Fonts' : 'Yazı tipleri',
            'claude',
            en ? 'notes' : 'notlar',
            dk: 2900,
          ),
          o(
            '8',
            en ? 'Weekly report' : 'Haftalık rapor',
            'claude',
            en ? 'notes' : 'notlar',
            dk: 4400,
          ),
        ]
        ..kotalar = {
          'claude': [
            {
              'ad': 'ofis sınırı',
              'kullanim': 99,
              'sifirlanma': simdi + 9000,
              'okundu': simdi,
              'hesap': 'başka',
            },
          ],
        };
  k.kayitlar = () => c.oturumlar;
  ofisK.kayitlar = () => c.arkaMakineler['o']!.oturumlar;
  Map<String, dynamic> p(String ad, int n, num sa) => {
    'ad': ad,
    'kullanim': n,
    'sifirlanma': simdi + sa * 3600 + 400,
    'okundu': simdi - 60,
    'hesap': 'h',
  };
  c.kotalar = {
    'claude': [
      p(en ? '5 hours' : '5 saatlik', 34, 2),
      p(en ? 'Weekly' : 'Haftalık', 58, 77),
      p(en ? 'Weekly (Opus)' : 'Haftalık (Opus)', 41, 77),
    ],
    'codex': [
      p(en ? '5 hours' : '5 saatlik', 12, 4),
      p(en ? 'Weekly' : 'Haftalık', 81, 40),
    ],
    'agy': [p('Gemini Neon', 7, 20), p('Claude Opus', 23, 20)],
  };
  k.durum.value = BaglantiDurumu.bagli;
  if (sohbet) {
    final s = c.s = Sohbet(k, c.oturumlar.firstWhere((o) => o['id'] == '1'));
    s.isle({
      'ev': 'kullanici',
      'metin': en
          ? 'The checkout is too crowded. Can you turn it into one simple page?'
          : 'Ödeme ekranı çok kalabalık. Tek sayfada sade bir hale getirir misin?',
    });
    s.isle({
      'ev': 'arac',
      'aid': 'a',
      'ad': 'Read',
      'ozet': 'lib/odeme/odeme_ekrani.dart',
      'girdi': '',
    });
    s.isle({'ev': 'arac_sonuc', 'aid': 'a', 'cikti': '…'});
    s.isle({
      'ev': 'metin',
      'anahtar': 'm',
      'metin': en
          ? 'I merged the three steps into one page. Card, address and summary are now **on the same screen**.\n\n- The total is always visible\n- The saved card is preselected\n\n```dart\nreturn CheckoutPage(\n  summary: cart.summary,\n);\n```\n\nTests pass.'
          : 'Üç adımı tek sayfada topladım. Kart bilgisi, adres ve özet artık **aynı ekranda**.\n\n- Toplam tutar her zaman görünür\n- Kayıtlı kart kendiliğinden seçili gelir\n\n```dart\nreturn OdemeSayfasi(\n  ozet: sepet.ozet,\n);\n```\n\nTestler geçti.',
    });
    s.isle({'ev': 'bitti'});
  }
  return c;
}

Widget _uygulama(_C c, Widget sayfa, {required bool koyu}) {
  final gezgin = GlobalKey<NavigatorState>();
  Tema.saydam = c.zeminSaydamligi;
  Tema.ustPay = ozelPencereCubugu ? PencereCubugu.yukseklik : 0;
  var tema = koyu ? Tema.koyu() : Tema.acik();
  // Testte yazı tipi adı verilmeyen düğmeler kutu çizilmesin.
  if (_dizin != null) {
    const s = TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w600);
    tema = tema.copyWith(
      filledButtonTheme: FilledButtonThemeData(
        style: tema.filledButtonTheme.style?.copyWith(
          textStyle: const WidgetStatePropertyAll(s),
        ),
      ),
    );
  }
  return RepaintBoundary(
    key: const Key('kare'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: gezgin,
      theme: tema,
      builder: (context, child) => ozelPencereCubugu
          ? OzelPencere(calisma: c, gezgin: gezgin, child: child!)
          : child!,
      home: sayfa,
    ),
  );
}

Future<void> _bekle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _yaz(WidgetTester t, String ad) async {
  if (_dizin == null) return;
  await t.runAsync(() async {
    final r =
        t.renderObject(find.byKey(const Key('kare'))) as RenderRepaintBoundary;
    final b = await (await r.toImage(pixelRatio: 1.25))
        .toByteData(format: ui.ImageByteFormat.png);
    File('$_dizin/$ad.png').writeAsBytesSync(b!.buffer.asUint8List());
  });
}

Future<void> _bitir(WidgetTester t, _C c) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 30));
  c.arkaMakineler.clear();
  Tema.saydam = 0;
  Tema.ustPay = 0;
}

void main() {
  setUpAll(() async {
    if (_dizin == null) return;
    for (final k in ['Regular', 'Medium', 'Bold']) {
      await _font('Roboto', '/usr/share/fonts/TTF/Roboto-$k.ttf');
    }
    await _font('monospace', '/usr/share/fonts/TTF/JetBrainsMono-Regular.ttf');
    await _font('MaterialIcons', Platform.environment['IKON'] ?? '');
  });
  tearDown(() => Dil.ayarla('tr'));

  void boyut(WidgetTester t, Size b, [double yazi = 1]) {
    t.view
      ..physicalSize = b
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    t.platformDispatcher.textScaleFactorTestValue = yazi;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  }

  final sec = (Platform.environment['SEC'] ?? '').split(',');
  for (final (ad, koyu, b, dil, yazi) in [
    ('m_koyu', true, Size(280, 900), 'tr', 1.0),
    ('m_acik_en', false, Size(280, 900), 'en', 1.0),
    ('m_tarih', false, Size(280, 900), 'tr', 1.0),
    ('m_adla', true, Size(280, 900), 'tr', 1.0),
    ('m_menu', true, Size(280, 900), 'tr', 1.0),
    ('m_buyuk_en', false, Size(268, 900), 'en', 1.4),
    ('a_kapak', true, Size(380, 860), 'tr', 1.0),
    ('a_cekmece', false, Size(380, 860), 'en', 1.0),
    ('a_fold', true, Size(884, 1000), 'tr', 1.0),
    ('a_fold_en', false, Size(884, 1000), 'en', 1.0),
    ('a_tablet', true, Size(1280, 800), 'en', 1.0),
    ('a_tabletd', false, Size(800, 1280), 'tr', 1.0),
    ('a_duz', true, Size(1280, 800), 'tr', 1.0),
    ('a_duz_acik', false, Size(1280, 800), 'tr', 1.0),
    ('k_panel', true, Size(390, 900), 'tr', 1.0),
    ('k_panel_en', false, Size(884, 900), 'en', 1.0),
    ('w_koyu', true, Size(1320, 820), 'tr', 1.0),
    ('w_acik', false, Size(1320, 820), 'en', 1.0),
    ('y_koyu', true, Size(1320, 900), 'tr', 1.0),
    ('y_acik_en', false, Size(1320, 900), 'en', 1.0),
    ('y_telefon', true, Size(390, 860), 'tr', 1.0),
    ('y_fold_acik', false, Size(884, 1000), 'tr', 1.0),
    ('y_buyuk_en', true, Size(344, 1000), 'en', 1.4),
    ('t_acik', false, Size(884, 1000), 'tr', 1.0),
    ('t_katli', false, Size(884, 1000), 'tr', 1.0),
    ('t_telefon', true, Size(390, 860), 'tr', 1.0),
    ('t_tablet_en', true, Size(1280, 800), 'en', 1.0),
    ('t_buyuk_en', false, Size(344, 1000), 'en', 1.4),
    ('s_liste', true, Size(390, 1130), 'tr', 1.0),
    ('s_liste_en', false, Size(390, 1130), 'en', 1.0),
    ('s_liste_buyuk', false, Size(360, 1130), 'en', 1.4),
    ('s_gorunum', true, Size(390, 860), 'tr', 1.0),
    ('s_ajanlar_en', false, Size(390, 860), 'en', 1.0),
    ('s_gorunum_fold', true, Size(884, 1000), 'tr', 1.0),
    ('s_ajanlar_tablet', false, Size(1280, 800), 'en', 1.0),
    ('s_cihazlar', false, Size(390, 860), 'tr', 1.0),
    ('s_ajanlar', true, Size(390, 860), 'tr', 1.0),
    ('s_ajanlar_fold_en', false, Size(884, 1000), 'en', 1.0),
    ('s_gorunum_tablet', false, Size(1280, 800), 'tr', 1.0),
    ('s_cihazlar_tablet_en', true, Size(1280, 800), 'en', 1.0),
    ('s_ajanlar_buyuk_en', false, Size(344, 900), 'en', 1.4),
    ('s_cihazlar_buyuk', true, Size(344, 1000), 'tr', 1.4),
    ('s_gorunum_buyuk_en', true, Size(344, 1000), 'en', 1.4),
    for (final k in _sayfalar) ('s_$k', true, Size(390, 1100), 'tr', 1.0),
    for (final k in _sayfalar)
      ('s_${k}_buyuk_en', false, Size(344, 1300), 'en', 1.4),
    for (final k in _sayfalar)
      ('s_${k}_fold_en', false, Size(884, 1000), 'en', 1.0),
    ('w_ayar', true, Size(1320, 820), 'tr', 1.0),
    ('d_koyu', true, Size(390, 900), 'tr', 1.0),
    ('d_acik_en', false, Size(884, 1000), 'en', 1.0),
    ('g_koyu', true, Size(390, 1100), 'tr', 1.0),
    ('g_acik_en', false, Size(884, 1000), 'en', 1.0),
    ('g_buyuk_en', true, Size(344, 1100), 'en', 1.4),
  ]) {
    if (sec.first.isNotEmpty && !sec.any(ad.startsWith)) continue;
    testWidgets(
      'ekran $ad',
      (t) async {
        Dil.ayarla(dil);
        boyut(t, b, yazi);
        final c = await _kur(sohbet: !ad.startsWith('y_'));
        if (ad.startsWith('y_')) _asistanEkle(c);
        if (ad.startsWith('t_')) _dusunceEkle(c);
        if (ad == 't_katli') c.ayarlar.dusunceAcik = false;
        if (ad.contains('duz')) c.ayarlar.mica = false;
        if (ad == 'm_tarih') c.ayarlar.projeyeGoreGrupla = false;
        if (ozelPencereCubugu && _dizin != null) {
          Tema.saydam = .6;
          await t.runAsync(Mica.ornek.yenile);
        }
        final kategori = ad.startsWith('s_')
            ? [
                'gorunum',
                'ajanlar',
                'cihazlar',
                ..._sayfalar,
              ].where((k) => ad.split('_')[1] == k).firstOrNull
            : null;
        final sayfa = switch (ad[0]) {
          'm' => Scaffold(
            backgroundColor: Colors.transparent,
            body: OturumListesi(calisma: c),
          ),
          'k' => Scaffold(
            body: Center(child: KotaDugmesi(calisma: c)),
          ),
          's' => AyarlarEkrani(calisma: c, kategori: kategori),
          'g' => AraclarEkrani(calisma: c),
          'd' => DosyalarSayfasi(
            calisma: c,
            makine: 'yerel',
            iste: (op, _) async => switch (op) {
              'dosyalar_yerler' => {
                'ev': '/home/u',
                'indirilenler': '/home/u',
                'diskler': <Map>[],
                'yerler': [
                  {'tur': 'ev', 'ad': 'Ev', 'yol': '/home/u'},
                ],
              },
              _ => {
                'yol': '/home/u',
                'kimlik': 'x',
                'toplam': 3,
                'ogeler': [
                  for (final (ad, k) in [
                    ('Projeler', true),
                    ('rapor.pdf', false),
                    ('resim.png', false),
                  ])
                    {
                      'ad': ad,
                      'klasor': k,
                      'boyut': 120000,
                      'zaman': 1800000000,
                    },
                ],
              },
            },
          ),
          _ when ad == 'w_ayar' => AyarlarEkrani(calisma: c),
          _ => AnaEkran(calisma: c),
        };
        await t.pumpWidget(_uygulama(c, sayfa, koyu: koyu));
        await _bekle(t);
        if (ad == 'm_adla' || ad == 'm_menu') {
          await t.tap(find.byTooltip('Sohbet menüsü').at(2));
          await _bekle(t);
          if (ad == 'm_adla') {
            await t.tap(find.text('Yeniden adlandır'));
            await _bekle(t);
          }
        }
        if (ad.startsWith('k_')) {
          await t.tap(find.byType(KotaDugmesi));
          await _bekle(t);
          expect(find.byType(KullanimKartlari), findsOneWidget);
          expect(find.textContaining('ofis sınırı'), findsNothing);
          expect(find.textContaining('99'), findsNothing);
        }
        if (ad[0] == 'g') {
          final tur = find.text(tx('Oyun ve 3B')).first;
          await t.ensureVisible(tur);
          await t.tap(tur);
          await _bekle(t);
          for (final x in ['ambientCG', 'KayKit + Kenney', 'Babylon.js']) {
            await t.scrollUntilVisible(
              find.text(x),
              200,
              scrollable: find.byType(Scrollable).first,
            );
          }
        }
        if (ad == 'a_cekmece') {
          await t.tap(find.byIcon(Icons.menu_rounded));
          await _bekle(t);
        }
        await _yaz(t, ad);
        expect(t.takeException(), isNull);
        await _bitir(t, c);
      },
      variant: TargetPlatformVariant.only(
        ad[0] == 'w' ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }

  testWidgets('çalışan projeler üstte; sabitlenen ayrı; ad ve silme kendi '
      'makinesine gider', (t) async {
    boyut(t, const Size(300, 1400));
    final c = await _kur(sohbet: false);
    await t.pumpWidget(
      _uygulama(c, Scaffold(body: OturumListesi(calisma: c)), koyu: true),
    );
    await _bekle(t);
    // Üstteki makine seçicide de "Bu cihaz" yazar.
    double y(String s) => t.getTopLeft(find.text(s).last).dy;
    // Sabitlenenler en üstte; sonra her makine kendi başlığında, makinenin
    // içinde çalışan proje üstte. Makinelerin projeleri karışmaz.
    expect(y('Yayın kontrol listesi') < y('Logo fikirleri'), isTrue);
    expect(y('Logo fikirleri') < y('Bu cihaz'), isTrue);
    expect(y('Bu cihaz') < y('market'), isTrue);
    expect(y('market') < y('oyun'), isTrue);
    expect(y('oyun') < y('ofis'), isTrue);
    expect(y('ofis') < y('site'), isTrue);
    expect(y('site') < y('notlar'), isTrue);
    // Çalışan sohbet, daha yeni ama duran sohbetin üstünde.
    expect(y('Ödeme ekranını sadeleştir') < y('Sepet testleri'), isTrue);
    // Duran proje kapalı gelir.
    expect(find.text('Açılış hızını ölç'), findsNothing);

    Finder menu(String sohbet) => find.descendant(
      of: find
          .ancestor(of: find.text(sohbet), matching: find.byType(Row))
          .first,
      matching: find.byTooltip('Sohbet menüsü'),
    );
    // Ofisteki sohbetin adı ofisin köprüsünde değişir.
    await t.tap(menu('Blog teması'));
    await _bekle(t);
    await t.tap(find.text('Yeniden adlandır'));
    await _bekle(t);
    await t.enterText(find.byType(TextField), 'Yeni ad');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await _bekle(t);
    final ofis = c.arkaMakineler['o']!.istemci! as _K;
    expect(ofis.istekler.single.$1, 'oturum_duzenle');
    expect(ofis.istekler.single.$2, {'oturum': '4', 'baslik': 'Yeni ad'});
    expect(find.text('Yeni ad'), findsOneWidget);

    // Bu cihazdaki sabitlenir.
    final yerel = c.istemci as _K;
    await t.tap(menu('Sepet testleri'));
    await _bekle(t);
    await t.tap(find.text('Üste sabitle'));
    await _bekle(t);
    expect(yerel.istekler.last.$2, {'oturum': '2', 'sabit': true});

    // Sabitlenenin kaydı kalkar.
    await t.tap(menu('Logo fikirleri'));
    await _bekle(t);
    await t.tap(find.text('Sabitlemeyi kaldır'));
    await _bekle(t);
    expect(yerel.istekler.last.$2, {'oturum': '7', 'sabit': false});

    // Ofisteki sohbet ofisten silinir.
    await t.longPress(find.text('Yeni ad'));
    await _bekle(t);
    await t.tap(find.text('Sil'));
    await _bekle(t);
    await t.tap(find.text('Sil'));
    await _bekle(t);
    expect(ofis.istekler.last.$1, 'oturum_sil');
    expect(find.text('Yeni ad'), findsNothing);
    expect(t.takeException(), isNull);
    await _bitir(t, c);
  });

  testWidgets('projenin sohbetleri silinince başka projede çalışan alt oturum '
      'kalır', (t) async {
    boyut(t, const Size(300, 1400));
    final c = await _kur(sohbet: false);
    Map<String, dynamic> alt(String id, String cwd) => {
      'id': id,
      'baslik': 'alt $id',
      'ajan': 'claude',
      'cwd': '/p/$cwd',
      'durum': 'bos',
      'guncelleme': 1,
      'ana_oturum': '3',
    };
    c.oturumlar = [...c.oturumlar, alt('31', 'oyun'), alt('32', 'market')];
    await t.pumpWidget(
      _uygulama(c, Scaffold(body: OturumListesi(calisma: c)), koyu: true),
    );
    await _bekle(t);
    await t.longPress(find.text('oyun'));
    await _bekle(t);
    await t.tap(find.text('Sohbetleri sil'));
    await _bekle(t);
    expect(find.textContaining('2 sohbet'), findsOneWidget);
    await t.tap(find.text('Sil'));
    await _bekle(t);
    final silinen = {
      for (final (op, p) in (c.istemci as _K).istekler)
        if (op == 'oturum_sil') p['oturum'],
    };
    expect(silinen, {'3', '31'});
    // market'in alt oturumu, ana sohbeti oyun'da olsa da market'indir.
    await t.longPress(find.text('market'));
    await _bekle(t);
    await t.tap(find.text('Sohbetleri sil'));
    await _bekle(t);
    await t.tap(find.text('Sil'));
    await _bekle(t);
    expect({
      for (final (op, p) in (c.istemci as _K).istekler)
        if (op == 'oturum_sil') p['oturum'],
    }, containsAll(['31', '32', '1', '2']));
    expect(t.takeException(), isNull);
    await _bitir(t, c);
  });

  testWidgets('kullanım özeti dar menüde %200 yazıda sığar', (t) async {
    boyut(t, const Size(232, 600));
    final c = await _kur(sohbet: false);
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: KullanimOzeti(calisma: c, ac: () {}),
          ),
        ),
      ),
    );
    expect(t.takeException(), isNull);
    await _bitir(t, c);
  });

  for (final koyu in [true, false]) {
    testWidgets('yeni sohbet: Asistan kutusu okunur (koyu: $koyu)', (t) async {
      Tema.saydam = 1;
      boyut(t, const Size(390, 900));
      final c = await _kur(sohbet: false);
      _asistanEkle(c);
      await t.pumpWidget(_uygulama(c, AnaEkran(calisma: c), koyu: koyu));
      await _bekle(t);
      final yazi = find.text('Asistan geçmişi');
      final kutu = t.widget<Material>(
        find
            .ancestor(
              of: yazi,
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.type == MaterialType.canvas,
              ),
            )
            .first,
      );
      final r = Theme.of(t.element(yazi)).colorScheme;
      for (final arka in Mica.ornek.renkler(koyu)) {
        final a = Color.alphaBlend(kutu.color!, arka).computeLuminance();
        final y = r.onSurfaceVariant.computeLuminance();
        final (acik, koyusu) = a > y ? (a, y) : (y, a);
        expect((acik + .05) / (koyusu + .05), greaterThan(4.5));
      }
      await _bitir(t, c);
    });
  }

  testWidgets('mica rengi: hazır renk, kendi rengin, yeniden duvar kâğıdı', (
    t,
  ) async {
    boyut(t, const Size(360, 900));
    final c = await _kur(sohbet: false);
    await t.pumpWidget(
      _uygulama(
        c,
        Scaffold(
          body: SingleChildScrollView(child: GorunumAyarlari(calisma: c)),
        ),
        koyu: true,
      ),
    );
    await _bekle(t);
    Finder d(String ad) => find.byTooltip(ad);
    expect(find.text('Duvar kâğıdından'), findsOneWidget);
    await t.tap(d('Turkuaz'));
    await t.pump();
    expect(c.ayarlar.micaRengi, 0x14B8A6);
    expect(find.text('Turkuaz'), findsOneWidget);
    await t.tap(d('Siyah'));
    await t.pump();
    expect(c.ayarlar.micaRengi, 0);
    expect(find.text('Siyah'), findsOneWidget);
    await t.tap(d('Kendi rengin'));
    await t.pump();
    final once = c.ayarlar.micaRengi;
    await t.tapAt(t.getCenter(find.byType(Slider).first));
    await t.pump();
    expect(c.ayarlar.micaRengi, isNot(once));
    // Koyuluk sona çekilince renk gerçekten koyulaşır, tonu değişmez.
    final serit = t.getRect(find.byType(Slider).at(1));
    await t.tapAt(Offset(serit.left + 14, serit.center.dy));
    await t.pump();
    double isik() =>
        Color(0xFF000000 | c.ayarlar.micaRengi!).computeLuminance();
    final acik = isik();
    await t.tapAt(Offset(serit.right - 14, serit.center.dy));
    await t.pump();
    expect(isik(), lessThan(acik / 5));
    expect(find.text('Kendi rengin'), findsOneWidget);
    await t.tap(d('Duvar kâğıdından'));
    await t.pump();
    expect(c.ayarlar.micaRengi, isNull);
    expect(t.takeException(), isNull);
    await _bitir(t, c);
  });

  test('mica: seçilen her renkte yazı okunur, gri gri kalır', () {
    for (final renk in [0x22C55E, 0xEAB308, 0x3B82F6, 0xEF4444, 0xFFFFFF, 0]) {
      for (final x in Mica.renkten(renk, true)) {
        expect(1.05 / (x.computeLuminance() + .05), greaterThan(4.5));
      }
      for (final x in Mica.renkten(renk, false)) {
        expect((x.computeLuminance() + .05) / .05, greaterThan(10));
      }
    }
    // Koyu renk karanlık temada zemini koyultur.
    double isik(int r) => Mica.renkten(r, true)[1].computeLuminance();
    expect(isik(0), lessThan(.003));
    expect(isik(0x14284F), lessThan(isik(0x3B82F6) * .6));
    final g = Mica.renkten(0x8A8A8A, true).first;
    expect(g.r, closeTo(g.b, .001));
  });

  test('mica: her duvar kâğıdında zemin temaya uygun parlaklıkta', () {
    double orta(Uint8List b) {
      var t = 0.0;
      for (var i = 0; i < b.length; i += 4) {
        t += b[i] * .299 + b[i + 1] * .587 + b[i + 2] * .114;
      }
      return t / (b.length / 4) / 255;
    }

    for (final renk in [
      [0, 0, 0],
      [255, 255, 255],
      [200, 40, 30],
      [20, 90, 220],
      [0, 255, 0],
      [255, 255, 0],
      [0, 0, 255],
    ]) {
      final b = Uint8List.fromList([
        for (var i = 0; i < 96 * 60; i++) ...[...renk, 255],
      ]);
      final koyu = Mica.boya(b, 96, 60, koyu: true);
      final acik = Mica.boya(b, 96, 60, koyu: false);
      expect(orta(koyu), closeTo(.22, .15), reason: '$renk');
      expect(orta(acik), closeTo(.86, .17), reason: '$renk');
      // Gözün gördüğü parlaklık: üstündeki yazı okunur (en az 4,5 kat).
      double isik(Uint8List b) =>
          Color.fromARGB(255, b[0], b[1], b[2]).computeLuminance();
      expect(1.05 / (isik(koyu) + .05), greaterThan(4.5), reason: '$renk');
      expect((isik(acik) + .05) / .05, greaterThan(10), reason: '$renk');
    }
    for (final c in Mica.paletten([0xFF00FF00, 0xFFFFFFFF], true)) {
      expect(c.computeLuminance(), lessThan(.12));
    }
    for (final c in Mica.paletten([0xFF000000], false)) {
      expect(c.computeLuminance(), greaterThan(.6));
    }
  });
}
