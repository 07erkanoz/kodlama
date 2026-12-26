import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sesli_konusma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/model/soz_kesme.dart';
import 'package:atolye/model/yanki_secimi.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Köprünün yerine geçer: istekleri yazar, [yanitlar]daki gibi cevap verir.
class _SahteKopru extends KopruIstemci {
  _SahteKopru(this.yanitlar) : super(port: 1, token: 't');

  final Map<String, FutureOr<Map<String, dynamic>> Function(Map p)> yanitlar;
  final _olay = StreamController<Map<String, dynamic>>.broadcast(sync: true);

  @override
  Stream<Map<String, dynamic>> get olaylar => _olay.stream;

  void yay(Map<String, dynamic> e) => _olay.add({'oturum': 'y1', ...e});

  final istekler = <(String, Map<String, dynamic>)>[];

  Iterable<Map<String, dynamic>> hepsi(String op) =>
      istekler.where((x) => x.$1 == op).map((x) => x.$2);

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> params = const {},
  ]) async {
    istekler.add((op, params));
    return await yanitlar[op]?.call(params) ?? const {};
  }
}

/// Sahte Gemini Live: araç çağırır, gelen iletileri verir.
class _SahteLive {
  late final HttpServer _s;
  WebSocket? _ws;

  /// Bu kadar bağlantının ayarını tanımaz (1007).
  int reddet = 0;
  int baglanti = 0;
  bool get acik => _ws != null && _ws!.closeCode == null;
  void kopar() => _ws!.close(1011, 'internal');
  void yolla(Map m) => _ws!.add(jsonEncode(m));
  final gelen = StreamController<Map<String, dynamic>>.broadcast();

  Future<String> ac() async {
    _s = await HttpServer.bind('127.0.0.1', 0);
    _s.listen((i) async {
      baglanti++;
      final ws = _ws = await WebSocketTransformer.upgrade(i);
      ws.listen((d) {
        final m = (jsonDecode(d as String) as Map).cast<String, dynamic>();
        if (m.containsKey('setup')) {
          if (reddet > 0) {
            reddet--;
            ws.close(1007, 'Unknown name');
            return;
          }
          ws.add(jsonEncode({'setupComplete': {}}));
        }
        gelen.add(m);
      });
    });
    return 'ws://127.0.0.1:${_s.port}/';
  }

  /// [ad] aracını çağırır, uygulamanın araç yanıtını döndürür.
  Future<Map<String, dynamic>> cagir(String ad, Map args, {String id = 'c1'}) {
    final y = gelen.stream.firstWhere((m) => m.containsKey('toolResponse'));
    _ws!.add(
      jsonEncode({
        'toolCall': {
          'functionCalls': [
            {'id': id, 'name': ad, 'args': args},
          ],
        },
      }),
    );
    return y.then(
      (m) =>
          (((m['toolResponse'] as Map)['functionResponses'] as List)[0]
                  as Map)['response']
              .cast<String, dynamic>(),
    );
  }

  Future<String> yazi() => gelen.stream
      .firstWhere((m) => !m.containsKey('toolResponse') && '$m'.contains('['))
      .then((m) => '$m');

  Future<void> kapat() => _s.close(force: true);
}

void main() {
  // Takılan bir adım bütün dosyayı bekletmesin.
  const sinir = Timeout(Duration(seconds: 8));
  setUp(() => SesliKonusma.mikrofonsuz = true);
  tearDown(() => SesliKonusma.mikrofonsuz = false);

  const yeni = {
    'ses',
    'gemini_ses',
    'gemini_ajan',
    'isci_gemini',
    'kimlik_kanali',
    'ses_araci',
    'asistan',
  };

  Future<(Calisma, _SahteKopru, Sohbet, _SahteLive)> kur({
    Set<String> yetenekler = yeni,
    bool anahtar = true,
    Map<String, FutureOr<Map<String, dynamic>> Function(Map p)> ek = const {},
  }) async {
    SharedPreferences.setMockInitialValues({});
    final live = _SahteLive();
    final adres = await live.ac();
    addTearDown(live.kapat);
    final ozet = {
      'id': 'y1',
      'ajan': 'codex',
      'yanki': true,
      'baslik': 'Yankı',
      'cwd': '/tmp',
      'isci': 'claude',
      'yazili': 'codex',
    };
    final kopru = _SahteKopru({
      'kimlik_durum': (_) => {
        'anahtarlar': [if (anahtar) 'GEMINI_API_KEY'],
      },
      'yanki_ayar': (p) => {
        'oturum': {
          ...ozet,
          for (final e in p.entries)
            if (e.key != 'oturum') '${e.key}': e.value,
        },
      },
      'gemini_jeton': (_) => {'jeton': 'j', 'adres': adres, 'model': 'm'},
      ...ek,
    });
    final c = Calisma(await Ayarlar.yukle())
      ..istemci = kopru
      ..kopruYetenekleri = yetenekler;
    c.ayarlar.sesKaynagi = 'gemini';
    const YankiSecimi(isci: 'gemini', yazili: 'gemini').kaydet(c.ayarlar);
    return (c, kopru, Sohbet(kopru, ozet), live);
  }

  Future<void> konus(Sohbet s, _SahteLive live) async {
    final m = live.yazi();
    s.ses.yaziylaSoyle('[deneme]');
    await m;
  }

  test('eski düzendeki sohbet ses açılınca Gemini\'ye geçer', () async {
    final (c, kopru, s, _) = await kur();
    await c.sesiBaslat(s);
    expect(s.ses.acik, isTrue, reason: s.ses.hata);
    expect(s.isci, 'gemini');
    expect(kopru.hepsi('yanki_ayar').single['yazili'], 'gemini');
    expect(kopru.hepsi('ses_hazirla'), hasLength(1));
    await s.ses.bitir();
  }, timeout: sinir);

  test('anahtar yoksa konuşma açılmaz, nedeni söylenir', () async {
    final (c, kopru, s, _) = await kur(anahtar: false);
    await c.sesiBaslat(s);
    expect(s.ses.acik, isFalse);
    expect(s.ses.hata, contains('anahtarı yok'));
    expect(kopru.hepsi('gemini_jeton'), isEmpty);
  }, timeout: sinir);

  test(
    'kısa ekran işi ajana gitmeden yapılır, görüntü Gemini\'ye gider',
    () async {
      final (c, kopru, s, live) = await kur(
        ek: {
          'ses_araci': (_) => {
            'metin': 'açıldı',
            'veri': 'QUJD',
            'tur': 'image/png',
          },
        },
      );
      await c.sesiBaslat(s);
      await konus(s, live);
      final resim = live.gelen.stream.firstWhere((m) => '$m'.contains('QUJD'));
      final y = await live.cagir('uygulama_ac', {'ad': 'WhatsApp'});
      await resim;
      expect(y['sonuc'], 'açıldı');
      expect(kopru.hepsi('ses_araci').single['args'], {'ad': 'WhatsApp'});
      expect(kopru.hepsi('gonder'), isEmpty);
      await s.ses.bitir();
    },
  );

  test('onay gerekince Gemini hemen haber alır, sonuç sonra gelir', () async {
    final sonuc = Completer<Map<String, dynamic>>();
    final (c, kopru, s, live) = await kur(
      ek: {'ses_araci': (_) => sonuc.future},
    );
    await c.sesiBaslat(s);
    await konus(s, live);
    final y = live.cagir('uygulama_ac', {'ad': 'WhatsApp'});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    kopru.yay({'ev': 'onay', 'rid': 'r1', 'arac': 'Ekran', 'ozet': 'izin?'});
    expect((await y)['sonuc'], contains('Henüz yapılmadı'));
    final sonra = live.yazi();
    sonuc.complete({'metin': 'WhatsApp önde'});
    expect(await sonra, contains('WhatsApp önde'));
    await s.ses.bitir();
  }, timeout: sinir);

  test(
    'hatayla biten işe "bitti" denmez, iş verilemezse ekranda yazar',
    () async {
      final (c, kopru, s, live) = await kur();
      await c.sesiBaslat(s);
      await konus(s, live);
      kopru.yanitlar['gonder'] = (_) => throw KopruHatasi('ajan yok');
      final y = await live.cagir('ise_ver', {'istek': 'x'});
      expect(y['hata'], contains('ajan yok'));
      expect(s.ses.satirlar.last.metin, contains('ajan yok'));
      kopru.yanitlar.remove('gonder');
      await live.cagir('ise_ver', {'istek': 'testleri çalıştır'});
      expect(kopru.hepsi('gonder').last['sesle'], isTrue);
      kopru.yay({'ev': 'metin', 'metin': 'Başlıyorum'});
      final m = live.yazi();
      kopru.yay({'ev': 'bitti', 'hata': 'kota doldu'});
      expect(
        await m,
        allOf(contains('kota doldu'), isNot(contains('İş bitti'))),
      );
      await s.ses.bitir();
    },
  );

  const genelYetenek = {...yeni, 'ses_genel'};

  test('aynı iş ikinci kez verilmez, sesin harcaması bildirilir', () async {
    final (c, kopru, s, live) = await kur();
    await c.sesiBaslat(s);
    await konus(s, live);
    await live.cagir('ise_ver', {'istek': 'Testleri çalıştır.'});
    final y = await live.cagir('ise_ver', {
      'istek': 'testleri  çalıştır',
    }, id: 'c2');
    expect(y['sonuc'], contains('zaten yapılıyor'));
    await live.cagir('ise_ver', {'istek': 'Sürüm notunu yaz'}, id: 'c3');
    final z = await live.cagir('ise_ver', {
      'istek': 'sürüm notunu yaz!',
    }, id: 'c4');
    expect(z['sonuc'], contains('zaten yapılıyor'));
    expect(kopru.hepsi('gonder'), hasLength(1));

    // Sayılar tur içinde birikerek gelir: sonuncusu bir kez bildirilir
    live
      ..yolla({
        'usageMetadata': {'promptTokenCount': 900, 'responseTokenCount': 10},
      })
      ..yolla({
        'serverContent': {'turnComplete': true},
        'usageMetadata': {
          'promptTokenCount': 1000,
          'cachedContentTokenCount': 400,
          'responseTokenCount': 50,
          'thoughtsTokenCount': 5,
        },
      });
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final h = kopru.hepsi('ses_kullanim').single;
    expect(h['jeton'], 1055);
    expect(h['jetonlar'], {
      'giris': 600,
      'onbellek_okuma': 400,
      'cikis': 50,
      'akil': 5,
    });
    await s.ses.bitir();
    expect(kopru.hepsi('ses_kullanim'), hasLength(1));
  }, timeout: sinir);

  test('site elindeki cihazda açılır, müzik tuşu burada basılır', () async {
    final acilan = <String>[], tuslar = <String>[];
    final (eskiAc, eskiTus) = (SesliKonusma.adresAc, SesliKonusma.medyaTusu);
    SesliKonusma.adresAc = (a) async => (acilan..add(a)).length < 2;
    SesliKonusma.medyaTusu = (k) async => tuslar.add(k);
    addTearDown(() {
      SesliKonusma.adresAc = eskiAc;
      SesliKonusma.medyaTusu = eskiTus;
    });
    final (c, kopru, s, live) = await kur(
      yetenekler: genelYetenek,
      ek: {
        'ses_araci': (p) => p['ad'] == 'medya'
            ? {'metin': 'Tamam', 'medya': 'durdur'}
            : {'metin': 'açıldı', 'ac': 'https://a.com'},
      },
    );
    await c.sesiBaslat(s);
    await konus(s, live);
    expect(
      (await live.cagir('site_ac', {'adres': 'a.com'}))['sonuc'],
      'açıldı',
    );
    expect(kopru.hepsi('ses_araci').single['uzak'], isFalse);
    await live.cagir('medya', {'komut': 'durdur'});
    expect(acilan, ['https://a.com']);
    expect(tuslar, ['durdur']);
    // Android açtırmadıysa açıldı denmez
    final y = await live.cagir('site_ac', {'adres': 'a.com'});
    expect(y['hata'], contains('Açılamadı'));
    await s.ses.bitir();
  }, timeout: sinir);

  test('yeni bağlantı konuşmanın son satırlarını bilir', () async {
    final (c, kopru, s, live) = await kur(yetenekler: genelYetenek);
    await c.sesiBaslat(s);
    expect(kopru.hepsi('gemini_jeton'), hasLength(1), reason: 'önden alınır');
    s.ses.satirlar
      ..add(SesSatiri(true, 'Adım Deniz'))
      ..add(SesSatiri(false, 'Merhaba'))
      ..add(SesSatiri(false, '(bilgi satırı)'));
    await konus(s, live);
    final genel = kopru.hepsi('gemini_jeton').last['genel'] as Map;
    expect(genel['gecmis'], [
      {'k': true, 'm': 'Adım Deniz'},
      {'k': false, 'm': 'Merhaba'},
    ]);
    await s.ses.bitir();
  }, timeout: sinir);

  test('önden alınan jeton konuşma başlayınca kullanılır', () async {
    final (c, kopru, s, live) = await kur(yetenekler: genelYetenek);
    await c.sesiBaslat(s);
    await konus(s, live);
    expect(kopru.hepsi('gemini_jeton'), hasLength(1));
    await s.ses.bitir();
  }, timeout: sinir);

  test('tanınmayan ayarda sade ayarla kendiliğinden bağlanır', () async {
    final (c, kopru, s, live) = await kur(yetenekler: genelYetenek);
    live.reddet = 1;
    await c.sesiBaslat(s);
    await konus(s, live);
    expect(
      kopru.hepsi('gemini_jeton').map((m) => (m['genel'] as Map)['sade']),
      [0, 1],
    );
    expect(s.ses.hata, isNull);
    await s.ses.bitir();
  }, timeout: sinir);

  test('iş ortasında kopan bağlantı yenilenir, sonuç yine söylenir', () async {
    final sonuc = Completer<Map<String, dynamic>>();
    final (c, kopru, s, live) = await kur(
      yetenekler: genelYetenek,
      ek: {'ses_araci': (_) => sonuc.future},
    );
    await c.sesiBaslat(s);
    await konus(s, live);
    live.cagir('haberler', {}).ignore();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final not = live.yazi();
    live.kopar();
    expect(await not, contains('yenilendi'));
    final son = live.yazi();
    sonuc.complete({'metin': 'başlıklar'});
    expect(await son, allOf(contains('haberler'), contains('başlıklar')));
    await s.ses.bitir();
  }, timeout: sinir);

  test('araya söz girince aynı iş ikinci kez yapılmaz', () async {
    final sonuc = Completer<Map<String, dynamic>>();
    final (c, kopru, s, live) = await kur(
      yetenekler: genelYetenek,
      ek: {'ses_araci': (_) => sonuc.future},
    );
    await c.sesiBaslat(s);
    await konus(s, live);
    final y1 = live.cagir('lifeos_phone_sms', {'number': '1'}, id: 'a');
    y1.ignore();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    live.yolla({
      'toolCallCancellation': {
        'ids': ['a'],
      },
    });
    final y2 = live.cagir('lifeos_phone_sms', {'number': '1'}, id: 'b');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    sonuc.complete({'metin': 'gitti'});
    expect((await y2)['sonuc'], 'gitti');
    expect(kopru.hepsi('ses_araci'), hasLength(1));
    await s.ses.bitir();
  }, timeout: sinir);

  /// Köprünün jeton yanıtı: istenen oturum sürdürülüyor.
  Map<String, FutureOr<Map<String, dynamic>> Function(Map)> surduren(
    String Function() adres,
  ) => {
    'gemini_jeton': (p) => {
      'jeton': 'j',
      'adres': adres(),
      'model': 'm',
      'sade': 0,
      'surdu': (p['genel'] as Map)['surdur'] != null,
    },
  };

  Iterable<Object?> tutamaklar(_SahteKopru k) =>
      k.hepsi('gemini_jeton').map((m) => (m['genel'] as Map)['surdur']);

  Future<void> tutamakVer(_SahteLive live, String t) async {
    live.yolla({
      'sessionResumptionUpdate': {'newHandle': t, 'resumable': true},
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  test('kapanan konuşma birazdan açılınca kaldığı yerden sürer', () async {
    final (c, kopru, s, live) = await kur(yetenekler: genelYetenek);
    await c.sesiBaslat(s);
    await konus(s, live);
    await tutamakVer(live, 't1');
    await s.ses.bitir();
    await c.sesiBaslat(s);
    await konus(s, live);
    expect(tutamaklar(kopru), [null, 't1']);
    // sürdürülemeyen an: eski tutamak kullanılmaz
    live.yolla({
      'sessionResumptionUpdate': {'newHandle': '', 'resumable': false},
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await s.ses.bitir();
  }, timeout: sinir);

  test('eskimiş oturum yerine yenisi açılır, söylenen kaybolmaz', () async {
    late String adres;
    final (c, kopru, s, live) = await kur(yetenekler: genelYetenek);
    adres = '${(await kopru.iste('gemini_jeton'))['adres']}';
    kopru.istekler.clear();
    kopru.yanitlar.addAll(surduren(() => adres));
    await c.sesiBaslat(s);
    await konus(s, live);
    await tutamakVer(live, 'eski');
    await s.ses.bitir();
    live.reddet = 1;
    await c.sesiBaslat(s);
    await konus(s, live);
    expect(tutamaklar(kopru), [null, 'eski', null]);
    expect(
      kopru.hepsi('gemini_jeton').map((m) => (m['genel'] as Map)['sade']),
      [0, 0, 0],
      reason: 'ayarlar suçlanmaz',
    );
    expect(s.ses.hata, isNull);
    await s.ses.bitir();
  }, timeout: sinir);

  test('araç sonucundan sonra susan Gemini dürtülür, en çok iki kez', () async {
    final eski = SesliKonusma.durtmeSuresi;
    SesliKonusma.durtmeSuresi = const Duration(milliseconds: 120);
    addTearDown(() => SesliKonusma.durtmeSuresi = eski);
    final (c, _, s, live) = await kur(
      yetenekler: genelYetenek,
      ek: {
        'ses_araci': (_) => {'metin': 'başlıklar'},
      },
    );
    await c.sesiBaslat(s);
    await konus(s, live);
    final durtme = <String>[];
    live.gelen.stream
        .where((m) => '$m'.contains('konuşmadın'))
        .listen((m) => durtme.add('$m'));
    live.yolla({
      'serverContent': {
        'modelTurn': {
          'parts': [
            {
              'inlineData': {'data': ''},
            },
          ],
        },
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(durtme, isEmpty, reason: 'konuştu');
    await live.cagir('haberler', {});
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(durtme, hasLength(2));
    await s.ses.bitir();
  }, timeout: sinir);

  test('süresi dolan bağlantı yanıt beklenirken kapatılmaz', () async {
    final (c, _, s, live) = await kur(yetenekler: genelYetenek);
    await c.sesiBaslat(s);
    await konus(s, live);
    const yanit = {
      'serverContent': {
        'modelTurn': {
          'parts': [
            {
              'inlineData': {'data': ''},
            },
          ],
        },
        'turnComplete': true,
      },
    };
    live
      ..yolla(yanit)
      ..yolla({
        'serverContent': {
          'inputTranscription': {'text': 'yarın hava nasıl'},
        },
      })
      ..yolla({
        'goAway': {'timeLeft': '50s'},
      });
    await Future<void>.delayed(const Duration(milliseconds: 6500));
    expect(live.acik, isTrue, reason: 'model hâlâ düşünüyor');
    live.yolla(yanit);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(live.acik, isFalse, reason: 'yanıt bitti, sessizlik var');
    await s.ses.bitir();
  }, timeout: const Timeout(Duration(seconds: 15)));

  test('uzun düşünen modelin bağlantısı sessizlik diye kapatılmaz', () async {
    final eski = SesliKonusma.oturumSessizligi;
    SesliKonusma.oturumSessizligi = const Duration(seconds: 1);
    addTearDown(() => SesliKonusma.oturumSessizligi = eski);
    final (c, _, s, live) = await kur(yetenekler: genelYetenek);
    await c.sesiBaslat(s);
    await konus(s, live);
    live.yolla({
      'serverContent': {
        'inputTranscription': {'text': 'yarın hava nasıl'},
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    expect(live.acik, isTrue);
    live.yolla({
      'serverContent': {'turnComplete': true},
    });
    await Future<void>.delayed(const Duration(milliseconds: 3000));
    expect(live.acik, isFalse);
    await s.ses.bitir();
  }, timeout: const Timeout(Duration(seconds: 15)));

  group('söz kesme', () {
    final t0 = DateTime(2026);
    const parca = Duration(milliseconds: 40);

    /// [ne]: (konuşma algılandı mı, yükseklik), 40 ms'de bir.
    List<SozKarari> dinle(SozKesme k, List<(bool, double)> ne) => [
      for (final (i, x) in ne.indexed)
        k.al(
          duyuyor: x.$1,
          seviye: x.$2,
          sure: parca,
          simdi: t0.add(parca * i),
        ),
    ];
    List<(bool, double)> n(int kac, bool d, double s) =>
        List.filled(kac, (d, s));

    test('sızıntıdan belirgin yüksek ses hemen kullanıcınındır', () {
      final k = dinle(SozKesme(), [...n(25, false, .03), ...n(5, true, .3)]);
      expect(k.take(25).toSet(), {SozKarari.yok});
      expect(k.skip(25).toSet(), {SozKarari.gonder});
    });

    test('kısılınca susan ses yankıdır, üç kezden sonra dinlenmez', () {
      final k = SozKesme();
      for (var i = 0; i < 3; i++) {
        expect(k.guvenilmez, isFalse);
        final r = dinle(k, [
          ...n(25, false, .2),
          ...n(15, true, .25),
          (false, 0),
        ]);
        expect(r[25], SozKarari.bekle);
        expect(r.last, SozKarari.yanki);
      }
      expect(k.guvenilmez, isTrue);
    });

    test('kısılınca susmayan alçak ses kullanıcınındır', () {
      final r = dinle(SozKesme(), [...n(25, false, .2), ...n(30, true, .25)]);
      expect(r[30], SozKarari.bekle);
      expect(r.last, SozKarari.gonder);
      expect(r, isNot(contains(SozKarari.yanki)));
    });
  });
}
