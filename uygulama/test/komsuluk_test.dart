import 'dart:convert';
import 'dart:io';

import 'package:atolye/model/komsuluk.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter_test/flutter_test.dart';

import 'kopru_selami.dart';

/// Makineler arası ajan mesajlarında uygulamanın payı: tanıştırma ve taşıma.
void main() {
  setUpAll(() => HttpOverrides.global = null);

  test('köprüler birbirinin anahtarını alır, kapalı olan karışmaz', () async {
    final a = await _Kopru.ac('a'), b = await _Kopru.ac('b');
    final c = await _Kopru.ac('c', acik: false);
    final l = [
      a.makine,
      b.makine,
      c.makine,
      (id: 'a2', ad: 'x', istemci: await a.baglan()),
    ];
    final k = Komsuluk(() => l);
    await k.esitle();
    // b, a için anahtar verdi; a onu b'nin yoluyla sakladı (ve tersi).
    expect(b.gelen('komsu_anahtar'), [
      {'kimlik': 'kimlik-a', 'ad': 'A makinesi'},
    ]);
    expect(a.gelen('komsu_ekle').single, {
      'kimlik': 'kimlik-b',
      'ad': 'B makinesi',
      'token': 'kimlik-a@b',
      'ts': '100.64.0.1',
      'port': 8765,
      'adresler': ['b'],
    });
    expect(b.gelen('komsu_ekle').single['token'], 'kimlik-b@a');
    expect(a.gelen('komsu_tasiyici').single['hedefler'], {
      'kimlik-b': 'B makinesi',
    });
    expect(c.gelen('komsu_tasiyici').single['hedefler'], isEmpty);
    expect(c.gelen('komsu_anahtar') + c.gelen('komsu_ekle'), isEmpty);
    // Yeniden bağlanınca taşıyıcı yenilenir, tanışma yinelenmez.
    await k.esitle();
    expect(a.gelen('komsu_ekle'), hasLength(1));
    expect(a.gelen('komsu_tasiyici'), hasLength(2));

    // Taşıma: cevap, ret ve ulaşılamama birbirinden ayrılır.
    Future<Map> tasi(String hedef, String ne) async {
      await k.tasi(a.istemci, {
        'rid': 'r',
        'hedef': hedef,
        'istek': {'is': ne},
      });
      return a.gelen('komsu_sonuc').last;
    }

    expect((await tasi('kimlik-b', 'ara'))['sonuc'], {'tamam': 'ara'});
    expect(b.gelen('komsu_istek').last, {
      'kimden': 'kimlik-a',
      'ad': 'A makinesi',
      'istek': {'is': 'ara'},
    });
    expect((await tasi('kimlik-b', 'olmaz'))['hata'], 'olmaz dedi');
    expect((await tasi('kimlik-z', 'ara'))['yok'], true);
    b.sus = true;
    final f = tasi('kimlik-b', 'ara');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await b.istemci.kapat();
    expect((await f)['yok'], true, reason: 'cevap gelmedi: köprü yine dener');
    k.kapat();
    for (final x in [a, b, c]) {
      await x.kapat();
    }
  });
}

class _Kopru {
  _Kopru(this._s, this.ad, this.acik);
  final HttpServer _s;
  final String ad;
  final bool acik;
  bool sus = false;
  final _gelen = <Map<String, dynamic>>[];
  late final KopruIstemci istemci;
  final _hepsi = <KopruIstemci>[];

  KomsuMakine get makine =>
      (id: ad, ad: '${ad.toUpperCase()} makinesi', istemci: istemci);

  List<Map<String, dynamic>> gelen(String op) => [
    for (final m in _gelen)
      if (m['op'] == op)
        {
          for (final e in m.entries)
            if (e.key != 'op' && e.key != 'no') e.key: e.value,
        },
  ];

  static Future<_Kopru> ac(String ad, {bool acik = true}) async {
    final s = await HttpServer.bind('127.0.0.1', 0);
    final k = _Kopru(s, ad, acik);
    s.listen((r) async {
      final w = await WebSocketTransformer.upgrade(r);
      w.listen((h) {
        if (selamYaniti(h) case final y?) return w.add(y);
        final m = (jsonDecode(h as String) as Map).cast<String, dynamic>();
        k._gelen.add(m);
        if (k.sus && m['op'] == 'komsu_istek') return;
        final is_ = (m['istek'] as Map?)?['is'];
        w.add(
          jsonEncode({
            'no': m['no'],
            if (is_ == 'olmaz')
              'hata': 'olmaz dedi'
            else
              'sonuc': switch (m['op']) {
                'komsu_bilgi' => {
                  'kimlik': 'kimlik-$ad',
                  'ad': ad,
                  'acik': acik,
                  'ts': '100.64.0.1',
                  'port': 8765,
                  'adresler': [ad],
                },
                'komsu_anahtar' => {'token': '${m['kimlik']}@$ad'},
                'komsu_istek' => {'tamam': is_},
                _ => const {},
              },
          }),
        );
      });
    });
    k.istemci = await k.baglan();
    return k;
  }

  Future<KopruIstemci> baglan() async {
    final i = KopruIstemci(port: _s.port, token: 't');
    _hepsi.add(i);
    await i.baglan();
    for (var n = 0; n < 50 && i.durum.value != BaglantiDurumu.bagli; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return i;
  }

  Future<void> kapat() async {
    for (final i in _hepsi) {
      await i.kapat();
    }
    await _s.close(force: true);
  }
}
