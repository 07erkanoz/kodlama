import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sesli_konusma.dart';
import 'package:atolye/model/sohbet.dart';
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
  final gelen = StreamController<Map<String, dynamic>>.broadcast();

  Future<String> ac() async {
    _s = await HttpServer.bind('127.0.0.1', 0);
    _s.listen((i) async {
      final ws = _ws = await WebSocketTransformer.upgrade(i);
      ws.listen((d) {
        final m = (jsonDecode(d as String) as Map).cast<String, dynamic>();
        if (m.containsKey('setup')) ws.add(jsonEncode({'setupComplete': {}}));
        gelen.add(m);
      });
    });
    return 'ws://127.0.0.1:${_s.port}/';
  }

  /// [ad] aracını çağırır, uygulamanın araç yanıtını döndürür.
  Future<Map<String, dynamic>> cagir(String ad, Map args) {
    final y = gelen.stream.firstWhere((m) => m.containsKey('toolResponse'));
    _ws!.add(
      jsonEncode({
        'toolCall': {
          'functionCalls': [
            {'id': 'c1', 'name': ad, 'args': args},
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
}
