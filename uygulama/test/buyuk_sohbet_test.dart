import 'dart:async';
import 'dart:io';

import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:atolye/servis/sohbet_onbellegi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Kaydı olan sahte köprü: her olay 10 baytlık yer tutar; bir bölüm [boy]
/// olaydır. [bekle] verilirse yanıtlar onu bekler.
class _Kopru extends KopruIstemci {
  _Kopru(this.kayit, {this.boy = 10}) : super(port: 1, token: 't');

  final List<Map<String, dynamic>> kayit;
  final int boy;
  Completer<void>? bekle;
  bool eskiSurum = false;
  bool kopuk = false;
  bool tamEksik = false;
  Map<String, dynamic> ozet = _ozet;
  final istekler = <(String, Map<String, dynamic>)>[];
  final _olay = StreamController<Map<String, dynamic>>.broadcast(sync: true);

  @override
  Stream<Map<String, dynamic>> get olaylar => _olay.stream;

  /// Olayı kaydeder ve yayınlar.
  void yay(Map<String, dynamic> e, {String oturum = 'o1', bool gitsin = true}) {
    kayit.add(e);
    if (gitsin) {
      _olay.add({...e, 'oturum': oturum, 'kayit_sonu': kayit.length * 10});
    }
  }

  void parca(Map<String, dynamic> e) => _olay.add({...e, 'oturum': 'o1'});

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> p = const {},
  ]) async {
    istekler.add((op, p));
    if (kopuk) throw const SocketException('kopuk');
    final yanit = switch (op) {
      'gecmis' => _gecmis(p),
      'gecmis_tam' => <String, dynamic>{
        'olaylar': {
          for (final y in tamEksik ? const [] : p['yerler'] as List)
            '$y': {...kayit[(y as int) ~/ 10], 'girdi': '{"x":"TAM GİRDİ"}'},
        },
      },
      'sohbet_dosyalari' => <String, dynamic>{
        'olaylar': [
          for (final e in kayit)
            if (e['ev'] == 'dosya' || e['ev'] == 'dosyalar') e,
        ],
      },
      _ => const <String, dynamic>{},
    };
    await bekle?.future;
    return yanit;
  }

  Map<String, dynamic> _gecmis(Map p) {
    final oturum = {...ozet, 'id': p['oturum']};
    if (eskiSurum) {
      return {
        'oturum': oturum,
        'olaylar': [...kayit],
        'bekleyen': [],
      };
    }
    final sonra = p['sonra'] as int?;
    final son = ((p['once'] as int?) ?? kayit.length * 10) ~/ 10;
    final devam = sonra != null;
    final bas = devam ? sonra ~/ 10 : (son - boy).clamp(0, son);
    return {
      'oturum': oturum,
      'bekleyen': [],
      'olaylar': kayit.sublist(bas, son),
      'bas': bas * 10,
      'son': kayit.length * 10,
      'eski': bas > 0,
      'devam': devam,
    };
  }

  int kac(String op) => istekler.where((x) => x.$1 == op).length;
}

const _ozet = {'id': 'o1', 'ajan': 'claude', 'baslik': 'd', 'cwd': '/p'};

List<Map<String, dynamic>> _turlar(int n) => [
  for (var i = 0; i < n; i++) ...[
    {'ev': 'kullanici', 'metin': 'Soru $i', 'ekler': []},
    {'ev': 'metin', 'anahtar': 'm$i', 'metin': 'Yanıt $i\n\nsatır\n\nsatır'},
  ],
];

List<String> _iletiler(Sohbet s) => [
  for (final o in s.ogeler)
    if (o is KullaniciOge) o.metin,
];

void main() {
  test('önce son bölüm gelir, eskiler başa eksiksiz eklenir', () async {
    final k = _Kopru(_turlar(17));
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    expect(_iletiler(s), [for (var i = 12; i < 17; i++) 'Soru $i']);
    expect(s.eskiVar, isTrue);
    while (s.eskiVar) {
      await s.eskileriYukle();
    }
    expect(_iletiler(s), [for (var i = 0; i < 17; i++) 'Soru $i']);
    expect(s.ogeler.length, 34);
    expect(k.kac('gecmis'), 4);
  });

  test('sonucu yeni, kartı eski bölümde kalan araç tamamlanır', () async {
    final k = _Kopru([
      {'ev': 'arac', 'aid': 'A', 'ad': 'Agent', 'ozet': 'görev', 'girdi': '{}'},
      {'ev': 'onay', 'rid': 'R', 'arac': 'Bash'},
      ..._turlar(3),
      {'ev': 'arac', 'aid': 'B', 'alt': 'A', 'ad': 'Read', 'girdi': '{}'},
      {'ev': 'arac_sonuc', 'aid': 'B', 'cikti': 'b'},
      {'ev': 'arac_sonuc', 'aid': 'A', 'cikti': 'rapor'},
      {'ev': 'onay_kapandi', 'rid': 'R'},
    ], boy: 5);
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    expect(s.ogeler.whereType<AracOge>(), isEmpty);
    while (s.eskiVar) {
      await s.eskileriYukle();
    }
    final a = s.ogeler.whereType<AracOge>().single;
    expect((a.aid, a.bitti, a.cikti), ('A', true, 'rapor'));
    expect((a.altlar.single.aid, a.altlar.single.cikti), ('B', 'b'));
    expect(s.ogeler.whereType<OnayOge>().single.kapandi, isTrue);
  });

  test('yüklenirken gelen olaylar kaybolmaz, iki kez görünmez', () async {
    final k = _Kopru(_turlar(2))..bekle = Completer();
    final s = Sohbet(k, _ozet);
    final y = s.gecmisiYukle();
    // Yanıt hazırlandı ama yolda; o sırada yenileri geliyor.
    await Future<void>.delayed(Duration.zero);
    k
      ..parca({'ev': 'parca', 'anahtar': 'm9', 'metin': 'Ye'})
      ..yay({'ev': 'metin', 'anahtar': 'm9', 'metin': 'Yeni'})
      // Kaydı yanıta girmiş bir olayın canlısı da sonradan gelebilir.
      .._olay.add({...k.kayit[2], 'oturum': 'o1', 'kayit_sonu': 30});
    k.bekle!.complete();
    await y;
    expect(_iletiler(s), ['Soru 0', 'Soru 1']);
    expect((s.ogeler.last as MetinOge).metin, 'Yeni');
    expect(s.ogeler.length, 5);
  });

  test('metnin sonu geçmişle geldiyse parçaları yeniden eklenmez', () async {
    final k = _Kopru(_turlar(1))..bekle = Completer();
    final s = Sohbet(k, _ozet);
    final y = s.gecmisiYukle();
    k
      ..parca({'ev': 'parca', 'anahtar': 'm0', 'metin': 'Yan'})
      .._olay.add({...k.kayit[1], 'oturum': 'o1', 'kayit_sonu': 20});
    k.bekle!.complete();
    await y;
    expect((s.ogeler.last as MetinOge).metin, startsWith('Yanıt 0'));
    expect(s.ogeler.length, 2);
  });

  test('bağlantı kopunca yalnız kaçanlar istenir', () async {
    final k = _Kopru(_turlar(3));
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    k.yay({'ev': 'kullanici', 'metin': 'kaçan', 'ekler': []}, gitsin: false);
    s.eskidi = true;
    // Tazelenmeden canlı bir olay gelirse önce kaçanlar alınır.
    k.yay({'ev': 'kullanici', 'metin': 'canlı', 'ekler': []});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(k.istekler.last.$2['sonra'], 60);
    expect(_iletiler(s).skip(3), ['kaçan', 'canlı']);
    expect(s.eskidi, isFalse);
  });

  test('eski köprünün tek parça geçmişi eskisi gibi yüklenir', () async {
    final k = _Kopru(_turlar(30))..eskiSurum = true;
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    expect(_iletiler(s).length, 30);
    expect(s.eskiVar, isFalse);
    k.parca({'ev': 'kullanici', 'metin': 'canlı', 'ekler': []});
    expect(_iletiler(s).last, 'canlı');
    await s.gecmisiYukle(); // yeniden bağlanınca baştan
    expect(_iletiler(s).length, 30);
  });

  test(
    'saklanan sohbet bağlantı beklemeden açılır, yenileri eklenir',
    () async {
      final d = await Directory.systemTemp.createTemp('atolye-onbellek');
      addTearDown(() => d.delete(recursive: true));
      final onbellek = SohbetOnbellegi(klasor: d);
      final k = _Kopru(_turlar(20));
      final ilk = Sohbet(k, _ozet, onbellek: onbellek);
      await ilk.gecmisiYukle();
      ilk.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      k
        ..yay({'ev': 'kullanici', 'metin': 'sonraki', 'ekler': []})
        ..bekle = Completer();
      final s = Sohbet(k, _ozet, onbellek: onbellek);
      final y = s.gecmisiYukle();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(_iletiler(s).last, 'Soru 19');
      expect((s.yukleniyor, s.tazeleniyor), (false, true));
      k.bekle!.complete();
      await y;
      expect(_iletiler(s).last, 'sonraki');
      expect(k.istekler.last.$2['sonra'], 400);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect((await onbellek.oku('o1'))!['son'], 410);
      expect((await onbellek.oku('o1'))!['bas'], 300);

      // Köprüye ulaşılamıyorsa da sohbet okunur.
      k.kopuk = true;
      final c = Sohbet(k, _ozet, onbellek: onbellek);
      await c.gecmisiYukle();
      expect(_iletiler(c).last, 'sonraki');
      expect(await onbellek.oku('../o1'), isNull);
    },
  );

  group('saklanan bölüm uzayınca', () {
    late Directory d;
    late SohbetOnbellegi onbellek;
    setUp(() async {
      d = await Directory.systemTemp.createTemp('atolye-onbellek');
      onbellek = SohbetOnbellegi(klasor: d);
    });
    tearDown(() => d.delete(recursive: true));

    // Bir tur: ileti ve üç adım; her olay 10 baytlık yer tutar.
    Map<String, dynamic> bolum(int bas, int tur, {String ek = ''}) => {
      'olaylar': [
        for (var i = 0; i < tur; i++) ...[
          {'ev': 'kullanici', 'metin': 'Soru ${bas ~/ 40 + i}'},
          for (var j = 0; j < 3; j++) {'ev': 'metin', 'metin': 'yanıt$ek'},
        ],
      ],
      'bas': bas,
      'son': bas + tur * 40,
      'eski': bas > 0,
      'turlar': [
        for (var i = 0; i < tur; i++) [i * 4, bas + i * 40],
      ],
    };

    void denetle(Map<String, dynamic> m, int son) {
      final olaylar = m['olaylar'] as List;
      expect(m['son'], son);
      expect(olaylar.length, (son - (m['bas'] as int)) ~/ 10);
      expect((olaylar.first as Map)['metin'], 'Soru ${m['bas'] ~/ 40}');
      expect(m['eski'], m['bas'] > 0);
      for (final t in m['turlar'] as List) {
        expect((olaylar[t[0] as int] as Map)['metin'], 'Soru ${t[1] ~/ 40}');
      }
    }

    test('en yeni turlar kalır, imleçler doğru', () async {
      await onbellek.yaz('o', bolum(0, 100));
      var son = 4000;
      for (var i = 0; i < 40; i++) {
        await onbellek.ekle('o', son, bolum(son, 7));
        son += 280;
        final m = (await onbellek.oku('o'))!;
        denetle(m, son);
        expect((m['olaylar'] as List).length, inInclusiveRange(300, 600));
      }
      expect((await onbellek.oku('o'))!['bas'], greaterThan(0));
    });

    test('sınır UTF-8 baytıyla; büyük bölüm arka planda çözülür', () async {
      // 90 bin harf, 180 bin bayt: on turu karakterle sığar, baytla sığmaz
      final ek = 'ş' * 30000;
      await onbellek.yaz('o', bolum(0, 4, ek: ek));
      await onbellek.ekle('o', 160, bolum(160, 5, ek: ek));
      final f = File('${d.path}/o.json');
      expect(await f.length(), lessThanOrEqualTo(1500000));
      denetle((await onbellek.oku('o'))!, 360);
    });

    test('aynı anda gelen eklemeler birbirini silmez', () async {
      await onbellek.yaz('o', bolum(0, 5));
      await Future.wait([
        for (var i = 0; i < 10; i++)
          onbellek.ekle('o', 200 + i * 40, bolum(200 + i * 40, 1)),
      ]);
      denetle((await onbellek.oku('o'))!, 600);
    });

    test('bölünecek yeri söylemeyen eski köprüde saklanmaz', () async {
      await onbellek.yaz('o', bolum(0, 100)..remove('turlar'));
      await onbellek.ekle('o', 4000, bolum(4000, 60)..remove('turlar'));
      expect(await onbellek.oku('o'), isNull);
    });
  });

  test('dosya paneli açıkken kopan bağlantı: liste yeniden gelir', () async {
    final k = _Kopru([
      {'ev': 'dosya', 'yol': '/p/ilk.dart', 'eylem': 'degisti'},
      ..._turlar(20),
    ]);
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    k.kopuk = true;
    await s.dosyalariGetir(); // istek kayboldu
    expect(s.dosyalar, isEmpty);
    k
      ..kopuk = false
      ..yay({'ev': 'kullanici', 'metin': 'yeni', 'ekler': []}, gitsin: false);
    await Future.wait([s.gecmisiYukle(), s.gecmisiYukle()]);
    await pumpEventQueue();
    expect(s.dosyalar.map((o) => o.yol), ['/p/ilk.dart']);
    expect(k.istekler.where((x) => x.$1 == 'gecmis'), hasLength(2));
    await s.gecmisiYukle(); // liste elde: boşuna istenmez
    await pumpEventQueue();
    expect(k.istekler.where((x) => x.$1 == 'sohbet_dosyalari'), hasLength(2));
  });

  test('açılmış sohbete dönünce yeniden yüklenmez', () async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final k = _Kopru(_turlar(3));
    c.istemci = k;
    await c.sec(_ozet);
    final ilk = c.secili!;
    await c.sec({..._ozet, 'id': 'o2'});
    expect(k.kac('gecmis'), 2);
    k.yay({'ev': 'kullanici', 'metin': 'arkada', 'ekler': []});
    await c.sec({..._ozet, 'baslik': 'yeni ad'});
    expect(identical(c.secili, ilk), isTrue);
    expect(k.kac('gecmis'), 2);
    expect(_iletiler(ilk).last, 'arkada');
    expect(ilk.baslik, 'yeni ad');
    // Arada bağlantı kopmuşsa dönünce yalnız kaçanlar alınır.
    await c.sec({..._ozet, 'id': 'o2'});
    ilk.eskidi = true;
    k.yay({'ev': 'kullanici', 'metin': 'kaçan', 'ekler': []});
    expect(_iletiler(ilk).last, 'arkada');
    await c.sec(_ozet);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(k.istekler.last.$2['sonra'], isNotNull);
    expect(_iletiler(ilk).last, 'kaçan');
    // Çok sohbet açılınca en eskisi bellekten düşer.
    for (var i = 0; i < 9; i++) {
      await c.sec({..._ozet, 'id': 'x$i'});
    }
    expect(ilk.kapandi, isTrue);
  });

  test('sağ panelin dosyaları yüklenmemiş bölümlerden de gelir', () async {
    final k = _Kopru([
      {
        'ev': 'dosyalar',
        'kok': '/p/',
        'liste': [
          ['lib/a.dart', 'yeni'],
          ['/dis/b.png', 'yeni', '/dis/b.png'],
          ['lib/c.dart', 'yeni'],
        ],
      },
      ..._turlar(6),
      {'ev': 'dosya', 'yol': '/p/lib/c.dart', 'eylem': 'silindi'},
    ]);
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    expect(s.dosyalar, isEmpty);
    await s.dosyalariGetir();
    expect(s.dosyalar.map((d) => d.yol), ['/dis/b.png', '/p/lib/a.dart']);
    expect(s.dosyalar.last.goreli, 'lib/a.dart');
    expect(s.ciktilar.length, 1);
  });

  test('tazeleme başarısızsa döngüye girmez, araya boşluk da girmez', () async {
    final k = _Kopru(_turlar(3));
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    k
      ..yay({'ev': 'kullanici', 'metin': 'kaçan', 'ekler': []}, gitsin: false)
      ..kopuk = true
      ..bekle = Completer();
    s.eskidi = true;
    k.yay({'ev': 'kullanici', 'metin': 'canlı 1', 'ekler': []});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    k.yay({'ev': 'kullanici', 'metin': 'canlı 2', 'ekler': []});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(k.kac('gecmis'), 2, reason: 'her olayda yeniden denenmez');
    expect((_iletiler(s).length, s.eskidi), (3, true));
    expect(s.yuklemeHatasi, isNotNull);
    k
      ..kopuk = false
      ..bekle = null;
    await s.gecmisiYukle();
    expect(k.istekler.last.$2['sonra'], 60);
    expect(_iletiler(s).skip(3), ['kaçan', 'canlı 1', 'canlı 2']);
    s.dispose();
  });

  test('saklanandan açılıp tazelenemeyen sohbet kaçanları atlamaz', () async {
    final d = await Directory.systemTemp.createTemp('atolye-onbellek');
    addTearDown(() => d.delete(recursive: true));
    final onbellek = SohbetOnbellegi(klasor: d);
    final k = _Kopru(_turlar(3));
    await onbellek.yaz('o1', await k.iste('gecmis', {'oturum': 'o1'}));
    k
      ..yay({'ev': 'kullanici', 'metin': 'kaçan', 'ekler': []})
      ..kopuk = true;
    final s = Sohbet(k, _ozet, onbellek: onbellek);
    await s.gecmisiYukle();
    expect(_iletiler(s).length, 3);
    k
      ..kopuk = false
      ..yay({'ev': 'kullanici', 'metin': 'canlı', 'ekler': []});
    await s.gecmisiYukle();
    expect(_iletiler(s).skip(3), ['kaçan', 'canlı']);
    s.dispose();
  });

  test('tamamlanmış metnin yolda kalan parçası eklenmez', () async {
    final k = _Kopru(_turlar(1));
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    k
      ..parca({'ev': 'parca', 'anahtar': 'm0', 'metin': 'Yan'})
      ..parca({'ev': 'dusunce', 'anahtar': 'd', 'metin': 'tamam'})
      ..parca({'ev': 'dusunce_parca', 'anahtar': 'd', 'metin': 'ta'});
    expect((s.ogeler[1] as MetinOge).metin, startsWith('Yanıt 0'));
    expect((s.ogeler[2] as DusunceOge).metin, 'tamam');
    expect(s.ogeler.length, 3);
  });

  test('yüklenirken kapatılan sohbet olay işlemez', () async {
    final k = _Kopru(_turlar(2))..bekle = Completer();
    final s = Sohbet(k, _ozet);
    final y = s.gecmisiYukle();
    k.yay({'ev': 'kullanici', 'metin': 'canlı', 'ekler': []});
    s.dispose();
    k.bekle!.complete();
    await y;
    expect(s.ogeler, isEmpty);
    expect(k.kac('gecmis'), 1);
  });

  test('bölüm sınırında bitmiş işler eski bölümde yarım kalmaz', () async {
    final k = _Kopru([
      {'ev': 'terminal_istek', 'tid': 'T', 'komut': 'x', 'durum': 'bekliyor'},
      {'ev': 'arac', 'aid': 'A', 'ad': 'Bash', 'ozet': 'x', 'girdi': '{}'},
      {
        'ev': 'inceleme',
        'durum': 'basladi',
        'ajan': 'codex',
        'elle': true,
        'degerlendirme': 'yanıt',
      },
      {
        'ev': 'terminal_istek',
        'tid': 'T',
        'komut': 'x',
        'durum': 'bitti',
        'kod': 0,
      },
      {'ev': 'inceleme', 'durum': 'rapor', 'ajan': 'codex', 'karar': 'onay'},
      {'ev': 'bitti'},
    ], boy: 3);
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    await s.eskileriYukle();
    expect(s.eskiVar, isFalse);
    expect(s.ogeler.whereType<TerminalIstekOge>().single.durum, 'bitti');
    final i = s.ogeler.whereType<IncelemeOge>().single;
    expect((i.durum, i.elle, i.degerlendirme), ('rapor', true, 'yanıt'));
    expect(s.ogeler.whereType<AracOge>().single.bitti, isTrue);
  });

  test('aynı onay iki yoldan gelirse tek kart kalır ve kapanır', () async {
    final k = _Kopru(_turlar(1));
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    const onay = {'ev': 'onay', 'rid': 'R', 'arac': 'Bash', 'ozet': 'x'};
    k
      ..yay({...onay})
      ..yay({...onay})
      ..yay({'ev': 'onay_kapandi', 'rid': 'R'});
    expect(s.ogeler.whereType<OnayOge>().single.kapandi, isTrue);
  });

  test('kopukken biten alt ajan tazelenince sürüyor görünmez', () async {
    final ozet = {..._ozet, 'ajan': 'claude'};
    final k =
        _Kopru([
            for (final a in ['A', 'B'])
              {'ev': 'arac', 'aid': a, 'ad': 'Agent', 'ozet': a, 'girdi': '{}'},
          ])
          ..ozet = {
            ...ozet,
            'alt_ajanlar': [
              {'aid': 'A'},
              {'aid': 'B'},
            ],
          };
    final s = Sohbet(k, ozet);
    await s.gecmisiYukle();
    k
      ..parca({'ev': 'alt_ajan', 'aid': 'A', 'durum': 'ilerliyor'})
      ..parca({'ev': 'arac_sonuc', 'aid': 'A', 'cikti': 'arkada'});
    expect(s.ogeler.whereType<AracOge>().map((a) => a.altSuruyor), [
      true,
      true,
    ]);
    k.ozet = {
      ...ozet,
      'alt_ajanlar': [
        {'aid': 'B'},
      ],
    };
    await s.gecmisiYukle();
    expect(s.ogeler.whereType<AracOge>().map((a) => a.altSuruyor), [
      false,
      true,
    ]);
  });

  test('yüklenince süren alt ajan sonucuyla biter', () async {
    final k =
        _Kopru([
            {
              'ev': 'arac',
              'aid': 'A',
              'ad': 'Agent',
              'ozet': 'x',
              'girdi': '{}',
            },
          ])
          ..ozet = {
            ..._ozet,
            'alt_ajanlar': [
              {'aid': 'A'},
            ],
          };
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    final a = s.ogeler.whereType<AracOge>().single;
    expect(a.altSuruyor, isTrue);
    k
      ..parca({'ev': 'oturum', 'ozet': _ozet})
      ..yay({'ev': 'arac_sonuc', 'aid': 'A', 'cikti': 'tamam'});
    expect((a.altSuruyor, a.bitti), (false, true));
  });

  test('eski bölümde başlayan arka plan ajanı sürüyor görünür', () async {
    final k =
        _Kopru([
            {
              'ev': 'arac',
              'aid': 'A',
              'ad': 'Agent',
              'ozet': 'x',
              'girdi': '{}',
            },
            {'ev': 'arac_sonuc', 'aid': 'A', 'cikti': 'arka planda'},
            ..._turlar(6),
          ])
          ..ozet = {
            ..._ozet,
            'alt_ajanlar': [
              {'aid': 'A'},
            ],
          };
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    while (s.eskiVar) {
      await s.eskileriYukle();
    }
    expect(
      s.ogeler.whereType<AracOge>().singleWhere((a) => a.aid == 'A').altSuruyor,
      isTrue,
    );
  });

  test('plan incelemesi raporundan da plan diye tanınır', () async {
    final k = _Kopru([
      {'ev': 'inceleme', 'durum': 'basladi', 'ajan': 'codex'},
      {'ev': 'inceleme', 'durum': 'rapor', 'ajan': 'codex', 'plan': true},
    ], boy: 1);
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    expect(s.ogeler.whereType<IncelemeOge>().single.plan, isTrue);
    await s.eskileriYukle();
    expect(s.ogeler.whereType<IncelemeOge>().single.plan, isTrue);
  });

  test('kısaltılmışın tamamı bulunamazsa alınmış sayılmaz', () async {
    final k = _Kopru([
      {'ev': 'kullanici', 'metin': 'uzun başı', 'ekler': [], 'kisa': 0},
    ])..tamEksik = true;
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    final o = s.ogeler.single as KullaniciOge;
    await expectLater(o.tamamla!(), throwsStateError);
    expect(o.tamamla, isNotNull);
    k.tamEksik = false;
    await o.tamamla!();
    expect(o.tamamla, isNull);
  });

  test('geçmişten önce açılan dosya paneli de eskileri alır', () async {
    final k = _Kopru([
      {'ev': 'dosya', 'yol': '/p/a.dart', 'eylem': 'yeni'},
      ..._turlar(6),
    ])..bekle = Completer();
    final s = Sohbet(k, _ozet);
    final y = s.gecmisiYukle();
    final d = s.dosyalariGetir();
    k.bekle!.complete();
    await Future.wait([y, d]);
    expect(s.dosyalar.single.yol, '/p/a.dart');
    expect(k.kac('sohbet_dosyalari'), 1);
  });

  testWidgets('yukarı kaydırınca eskiler gelir, okunan yer kaymaz', (t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final k = _Kopru(_turlar(120), boy: 40);
    c.istemci = k;
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    t.view.physicalSize = const Size(800, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SohbetGorunumu(calisma: c, sohbet: s),
        ),
      ),
    );
    await t.pump();
    expect(find.text('Soru 119'), findsOneWidget);
    expect(_iletiler(s).length, 20, reason: 'başa yaklaşmadan istenmez');

    k.bekle = Completer();
    await t.drag(find.byType(ListView), const Offset(0, 1800));
    await t.pump();
    await t.pump();
    expect(k.kac('gecmis'), 2);
    expect(find.text('Yeni ileti'), findsNothing);
    final gorunen = [
      for (var i = 100; i < 120; i++)
        if (find.text('Soru $i').evaluate().isNotEmpty) 'Soru $i',
    ];
    final hedef = find.text(gorunen[gorunen.length ~/ 2]);
    final once = t.getTopLeft(hedef).dy;
    k.bekle!.complete();
    k.bekle = null;
    for (var i = 0; i < 4; i++) {
      await t.pump();
      expect(t.getTopLeft(hedef).dy, moreOrLessEquals(once, epsilon: 1));
    }
    expect(_iletiler(s).length, greaterThanOrEqualTo(40));
    expect(find.text('Yeni ileti'), findsNothing);

    // Sonra gelen yeni ileti yine okunan yeri kaydırmaz.
    k.yay({'ev': 'kullanici', 'metin': 'taze', 'ekler': []});
    await t.pump();
    await t.pump();
    expect(t.getTopLeft(hedef).dy, moreOrLessEquals(once, epsilon: 1));
    expect(find.text('Yeni ileti'), findsOneWidget);

    // Bağlantı yokken istenen bölüm yeniden denenebilir.
    k.kopuk = true;
    for (var i = 0; i < 40 && s.eskiHatasi == null; i++) {
      await t.drag(find.byType(ListView), const Offset(0, 800));
      await t.pump();
      await t.pump();
    }
    for (var i = 0; i < 10; i++) {
      await t.drag(find.byType(ListView), const Offset(0, 800));
      await t.pump();
    }
    k.kopuk = false;
    await t.tap(find.text('Önceki iletiler gelmedi, yeniden dene'));
    for (var i = 0; i < 60 && s.eskiVar; i++) {
      await t.pump();
      await t.drag(find.byType(ListView), const Offset(0, 800));
    }
    await t.pump();
    expect(_iletiler(s).length, 121);
    expect(_iletiler(s).toSet().length, 121);
    await t.pumpWidget(const SizedBox());
    s.dispose();
  });

  testWidgets('kısaltılan araç içeriği kart açılınca gelir', (t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final k = _Kopru([
      {'ev': 'kullanici', 'metin': 'uzun başı', 'ekler': [], 'kisa': 0},
      {
        'ev': 'arac',
        'aid': 'A',
        'ad': 'Bilinmeyen',
        'ozet': 'özet',
        'girdi': '{"x":"yar',
        'kisa': 10,
      },
      {'ev': 'arac_sonuc', 'aid': 'A', 'cikti': 'kısa çıktı'},
      {'ev': 'bitti'},
    ]);
    c.istemci = k;
    final s = Sohbet(k, _ozet);
    await s.gecmisiYukle();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SohbetGorunumu(calisma: c, sohbet: s),
        ),
      ),
    );
    await t.pump();
    expect(find.text('Tamamını göster'), findsOneWidget);
    expect(k.kac('gecmis_tam'), 0);
    final satir = find.textContaining('özet', findRichText: true);
    await t.tap(satir.first);
    await t.pump();
    await t.tap(find.textContaining('özet', findRichText: true).last);
    await t.pump();
    await t.pump();
    expect(k.kac('gecmis_tam'), 1);
    expect(s.ogeler.whereType<AracOge>().single.girdi, contains('TAM GİRDİ'));
    expect(find.textContaining('TAM GİRDİ', findRichText: true), findsWidgets);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await t.pumpWidget(const SizedBox());
    s.dispose();
  });
}
