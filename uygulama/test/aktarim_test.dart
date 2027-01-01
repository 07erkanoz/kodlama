import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:atolye/model/aktarim.dart';
import 'package:atolye/servis/cihaz_dosyasi.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter_test/flutter_test.dart';

/// Aktarımlar gerçek bir (geçici) köprüyle: kopan hat, duraklatma, uygulamanın
/// kapanması. Köprü: kopru/test/uygulamayla.py.
void main() {
  final ortam = Platform.environment;
  final port = int.tryParse(ortam['ATOLYE_DENEME_PORT'] ?? '');
  final atla = port == null ? 'deneme köprüsü yok' : null;

  late Directory g, uzak;
  late _Vekil hat;
  late KopruIstemci k;
  Aktarimlar? a;

  Aktarimlar kur([Directory? klasor]) => a = Aktarimlar(
    yol: (_) async => (
      host: '127.0.0.1',
      port: hat.port,
      token: ortam['ATOLYE_DENEME_TOKEN']!,
    ),
    iste: (_, op, arg) => k.iste(op, arg),
    klasor: klasor ?? Directory('${g.path}/aktarim'),
  )..enUzunBekleme = const Duration(milliseconds: 50);

  setUp(() async {
    if (port == null) return;
    g = await Directory.systemTemp.createTemp('aktarim');
    uzak = await Directory('${g.path}/uzak').create();
    await Directory('${g.path}/inen').create();
    CihazDosyalari.denemeIndirilenler = '${g.path}/inen';
    hat = await _Vekil.ac(port);
    k = KopruIstemci(port: port, token: ortam['ATOLYE_DENEME_TOKEN']!);
    await k.baglan();
    kur();
  });
  tearDown(() async {
    if (port == null) return;
    a?.dispose();
    await k.kapat();
    await hat.kapat();
    // Yazılmakta olan kuyruk bitsin.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await g.delete(recursive: true);
  });

  Future<void> bekle(bool Function() olsun, [String? neden]) async {
    final son = DateTime.now().add(const Duration(seconds: 25));
    while (!olsun()) {
      if (DateTime.now().isAfter(son)) {
        fail('${neden ?? 'beklenen olmadı'}: ${jsonEncode(a!.liste)}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  List<int> veri(int n) {
    final r = Random(n);
    return List.generate(n, (_) => r.nextInt(256));
  }

  Future<File> dosya(String ad, List<int> v) async {
    final f = File('${g.path}/$ad');
    await f.create(recursive: true);
    return f.writeAsBytes(v);
  }

  Future<void> gonder(File f) async =>
      a!.gonder('m', 'ofis', uzak.path, (await CihazDosyalari.yoldan(f.path))!);

  test('gönderirken hat iki kez koparsa kaldığı bayttan sürer', () async {
    final v = veri(12 << 20);
    hat.kesilecek = [3 << 20, 4 << 20];
    await gonder(await dosya('Yayla ğüş.mp4', v));
    await bekle(() => a!.liste.single.hal == AktarimHali.bitti);
    expect(await File('${uzak.path}/Yayla ğüş.mp4').readAsBytes(), v);
    expect(hat.baglanti, 3);
    // Baştan başlasaydı toplam çok daha fazla olurdu.
    expect(hat.giden, lessThan(v.length + (9 << 20)));
    expect(await uzak.list().length, 1, reason: 'yarım parça kalmaz');
  }, skip: atla);

  test('alırken hat koparsa kaldığı bayttan sürer', () async {
    // Kesilen anda ağ tamponlarındaki birkaç MB boşa gider; baştan
    // başlasaydı 16 MB fazla gelirdi.
    final v = veri(24 << 20);
    final f = await File('${uzak.path}/film.mkv').writeAsBytes(v);
    hat.kesilecek = [16 << 20];
    await a!.al('m', 'ofis', [
      (yol: f.path, ad: 'film.mkv', klasor: false, boyut: v.length),
    ]);
    await bekle(() => a!.liste.single.hal == AktarimHali.bitti);
    expect(a!.liste.single.sonuc, '${g.path}/inen/film.mkv');
    expect(await File('${g.path}/inen/film.mkv').readAsBytes(), v);
    expect(hat.gelen, lessThan(v.length + (12 << 20)));
    // Aynı dosya yeniden: üstüne yazılmaz.
    await a!.al('m', 'ofis', [
      (yol: f.path, ad: 'film.mkv', klasor: false, boyut: v.length),
    ]);
    await bekle(() => a!.liste.last.hal == AktarimHali.bitti);
    expect(await File('${g.path}/inen/film (1).mkv').exists(), isTrue);
  }, skip: atla);

  test('duraklatılan, uygulama kapanınca kalan ve vazgeçilen', () async {
    final v = veri(10 << 20);
    hat.yavas = true;
    await gonder(await dosya('b.bin', v));
    await bekle(() => a!.liste.single.yapilan > 0);
    a!.durdur(a!.liste.single);
    await bekle(() => hat.acik == 0, 'hat kapanmadı');
    final yarida = a!.liste.single.yapilan;
    expect(yarida, lessThan(v.length));
    expect(await File('${uzak.path}/b.bin').exists(), isFalse);
    // yavaş diskte yazma uzun sürebilir
    final kuyruk = File('${g.path}/aktarim/kuyruk.json');
    await bekle(
      () =>
          kuyruk.existsSync() &&
          kuyruk.readAsStringSync() == jsonEncode(a!.liste),
      'kaydedilmedi',
    );
    a!.dispose();

    // Uygulama yeniden açıldı: duraklatılmış durur, sürdürünce tamamlanır.
    kur();
    await a!.yukle();
    expect(a!.liste.single.hal, AktarimHali.durdu);
    expect(a!.liste.single.yapilan, yarida);
    hat
      ..yavas = false
      ..giden = 0;
    a!.surdur(a!.liste.single);
    await bekle(() => a!.liste.single.hal == AktarimHali.bitti);
    expect(await File('${uzak.path}/b.bin').readAsBytes(), v);
    expect(hat.giden, lessThan(v.length));

    hat.yavas = true;
    await gonder(await dosya('c.bin', v));
    await bekle(() => a!.liste.last.yapilan > 0);
    await a!.kaldir(a!.liste.last);
    expect(a!.liste, hasLength(1));
    expect(await uzak.list().length, 1, reason: 'vazgeçilenin yarımı silinir');
  }, skip: atla);

  test('klasör iki yönde de klasör olarak gider', () async {
    for (var i = 0; i < 12; i++) {
      await dosya('Tatil/alt/$i.txt', utf8.encode('dosya $i'));
    }
    await dosya('Tatil/boş.txt', const []);
    await Directory('${g.path}/Tatil/boş klasör/iç').create(recursive: true);
    await a!.gonder(
      'm',
      'ofis',
      uzak.path,
      (await CihazDosyalari.yoldan('${g.path}/Tatil'))!,
    );
    await bekle(() => a!.liste.single.hal == AktarimHali.bitti);
    expect(
      await File('${uzak.path}/Tatil/alt/7.txt').readAsString(),
      'dosya 7',
    );
    expect(await File('${uzak.path}/Tatil/boş.txt').length(), 0);
    expect(
      await Directory('${uzak.path}/Tatil/boş klasör/iç').exists(),
      isTrue,
    );
    await a!.al('m', 'ofis', [
      (yol: '${uzak.path}/Tatil', ad: 'Tatil', klasor: true, boyut: 0),
    ]);
    await bekle(() => a!.liste.last.hal == AktarimHali.bitti);
    expect(
      await File('${g.path}/inen/Tatil/alt/11.txt').readAsString(),
      'dosya 11',
    );
    expect(await File('${g.path}/inen/Tatil/boş.txt').exists(), isTrue);
    expect(
      await Directory('${g.path}/inen/Tatil/boş klasör/iç').exists(),
      isTrue,
    );
  }, skip: atla);

  test('bağlantı kurulurken duraklatılan, gönderilmiş sayılmaz', () async {
    final yolVar = Completer<void>();
    final asil = a!;
    a = Aktarimlar(
      yol: (m) async {
        await yolVar.future;
        return asil.yol(m);
      },
      iste: asil.iste,
      klasor: Directory('${g.path}/aktarim2'),
    )..enUzunBekleme = const Duration(milliseconds: 50);
    asil.dispose();
    await gonder(await dosya('e.txt', utf8.encode('içerik')));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    a!.durdur(a!.liste.single);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(a!.liste.single.dosyalar.single.bitti, isFalse);
    a!.surdur(a!.liste.single);
    yolVar.complete();
    await bekle(() => a!.liste.single.hal == AktarimHali.bitti);
    expect(await File('${uzak.path}/e.txt').readAsString(), 'içerik');
  }, skip: atla);

  test('kapalı bilgisayar ötekine gönderileni bekletmez', () async {
    final asil = a!;
    a = Aktarimlar(
      yol: (m) => m == 'kapali'
          ? Future.delayed(
              const Duration(milliseconds: 30),
              () => throw const SocketException('kapalı'),
            )
          : asil.yol(m),
      iste: asil.iste,
      klasor: Directory('${g.path}/aktarim2'),
    )..enUzunBekleme = const Duration(milliseconds: 40);
    asil.dispose();
    for (var i = 0; i < 6; i++) {
      final f = await dosya('k$i.txt', [i]);
      await a!.gonder(
        'kapali',
        'öteki',
        uzak.path,
        (await CihazDosyalari.yoldan(f.path))!,
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await gonder(await dosya('acik.bin', veri(3 << 20)));
    await bekle(() => a!.liste.last.hal == AktarimHali.bitti);
    expect(a!.liste.take(6).every((x) => x.bekliyor), isTrue);
  }, skip: atla);

  test('yarıda değişen dosya baştan gider, iki hâli karışmaz', () async {
    final f = await dosya('degisen.bin', veri(8 << 20));
    hat.yavas = true;
    await gonder(f);
    await bekle(() => a!.liste.single.yapilan > 1 << 20);
    a!.durdur(a!.liste.single);
    await bekle(() => hat.acik == 0, 'hat kapanmadı');
    final yeni = veri((8 << 20) + 1).sublist(1); // aynı boyda
    await f.writeAsBytes(yeni);
    hat.yavas = false;
    a!.surdur(a!.liste.single);
    await bekle(() => a!.liste.single.hal == AktarimHali.bitti);
    expect(await File('${uzak.path}/degisen.bin').readAsBytes(), yeni);
  }, skip: atla);

  test(
    'değişme zamanı bilinmeyen dosya: aynıysa sürer, değilse baştan',
    () async {
      addTearDown(() => CihazDosyalari.denemeZamansiz = false);
      final v = veri(8 << 20);
      // Üçüncüsünde zaman önce biliniyor, sonra öğrenilemiyor.
      for (final (degissin, once) in [
        (false, false),
        (true, false),
        (true, true),
      ]) {
        CihazDosyalari.denemeZamansiz = !once;
        final ad = 'bulut$degissin$once.bin';
        final f = await dosya(ad, v);
        hat
          ..yavas = true
          ..giden = 0;
        await a!.gonder(
          'm',
          'ofis',
          uzak.path,
          Secilenler(
            dosyalar: [
              CihazDosyasi(
                kaynak: f.path,
                ad: ad,
                boyut: v.length,
                zaman: once
                    ? (await f.lastModified()).millisecondsSinceEpoch
                    : null,
              ),
            ],
          ),
        );
        await bekle(() => a!.liste.last.yapilan > 2 << 20);
        a!.durdur(a!.liste.last);
        await bekle(() => hat.acik == 0, 'hat kapanmadı');
        CihazDosyalari.denemeZamansiz = true;
        final yeni = degissin ? veri((8 << 20) + 1).sublist(1) : v;
        await f.writeAsBytes(yeni);
        hat
          ..yavas = false
          ..giden = 0;
        a!.surdur(a!.liste.last);
        await bekle(() => a!.liste.last.hal == AktarimHali.bitti);
        expect(await File('${uzak.path}/$ad').readAsBytes(), yeni);
        expect(hat.giden > v.length, degissin);
      }
    },
    skip: atla,
  );

  test('aynı anda inen aynı adlı dosyalar birbirini ezmez', () async {
    final l = <({String yol, String ad, bool klasor, int boyut})>[];
    for (var i = 0; i < 9; i++) {
      final f = await dosya('uzak/$i/rapor.pdf', [i]);
      l.add((yol: f.path, ad: 'rapor.pdf', klasor: false, boyut: 1));
    }
    // Listelendiğinde boştu, sonra dolduruldu.
    final f = await dosya('uzak/dolan.txt', utf8.encode('dolu'));
    l.add((yol: f.path, ad: 'dolan.txt', klasor: false, boyut: 0));
    await a!.al('m', 'ofis', l);
    await bekle(() => a!.liste.every((x) => x.hal == AktarimHali.bitti));
    final inen = Directory('${g.path}/inen').listSync().whereType<File>();
    expect({
      for (final x in inen)
        if (x.path.contains('rapor')) x.readAsBytesSync().single,
    }, hasLength(9));
    expect(await File('${g.path}/inen/dolan.txt').readAsString(), 'dolu');
    expect(inen, hasLength(10), reason: 'geçici dosya kalmaz');
  }, skip: atla);

  test('bozuk kuyruk aktarımı engellemez, yarımları sildirmez', () async {
    a!.dispose();
    final k = Directory('${g.path}/aktarim2');
    await File('${k.path}/eski/0').create(recursive: true);
    await File('${k.path}/kuyruk.json').writeAsString('[{"id":');
    for (var i = 0; i < 2; i++) {
      kur(k);
      await a!.yukle();
      await gonder(await dosya('f$i.txt', [i]));
      await bekle(() => a!.liste.last.hal == AktarimHali.bitti);
      a!.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await File('${k.path}/eski/0').exists(), isTrue);
    }
    kur();
  }, skip: atla);

  test('eski köprü söylenir, sonsuza dek denenmez', () async {
    final s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((i) async {
      final w = await WebSocketTransformer.upgrade(i);
      w.listen(
        (_) => w.add(
          jsonEncode({
            'no': 1,
            'sonuc': {'surum': '0.60.0'},
          }),
        ),
      );
    });
    final asil = a!;
    a = Aktarimlar(
      yol: (_) async => (host: '127.0.0.1', port: s.port, token: 'x'),
      iste: asil.iste,
      klasor: Directory('${g.path}/aktarim2'),
    );
    asil.dispose();
    await gonder(await dosya('e.txt', [1]));
    await bekle(() => a!.liste.single.hal == AktarimHali.hata);
    expect(a!.liste.single.hata, contains('köprü eski'));
    await s.close(force: true);
  }, skip: atla);

  test('kalıcı hata söylenir, sonsuza dek denenmez', () async {
    final f = await dosya('d.txt', [1, 2, 3]);
    await a!.gonder(
      'm',
      'ofis',
      '${g.path}/yok',
      Secilenler(
        dosyalar: [CihazDosyasi(kaynak: f.path, ad: 'd.txt', boyut: 3)],
      ),
    );
    await bekle(() => a!.liste.single.hal == AktarimHali.hata);
    expect(a!.liste.single.hata, contains('artık orada yok'));
    await f.delete();
    await a!.gonder(
      'm',
      'ofis',
      uzak.path,
      Secilenler(
        dosyalar: [CihazDosyasi(kaynak: f.path, ad: 'd.txt', boyut: 3)],
      ),
    );
    await bekle(() => a!.liste.last.hal == AktarimHali.hata);
    expect(a!.liste.last.hata, contains('yeniden seç'));
  }, skip: atla);
}

/// Araya giren hat: istenen baytta keser, yavaşlatır, sayar.
class _Vekil {
  _Vekil(this._s);
  final ServerSocket _s;
  int get port => _s.port;
  List<int> kesilecek = [];
  bool yavas = false;
  int giden = 0, gelen = 0, baglanti = 0, acik = 0;
  final _hepsi = <Socket>{};

  static Future<_Vekil> ac(int hedef) async {
    final v = _Vekil(await ServerSocket.bind('127.0.0.1', 0));
    v._s.listen((c) async {
      v
        ..baglanti += 1
        ..acik += 1;
      final sinir = v.kesilecek.isEmpty ? null : v.kesilecek.removeAt(0);
      final k = await Socket.connect('127.0.0.1', hedef);
      v._hepsi.addAll([c, k]);
      var gecen = 0;
      var kapandi = false;
      void kapat() {
        if (kapandi) return;
        kapandi = true;
        v.acik -= 1;
        c.destroy();
        k.destroy();
      }

      Stream<List<int>> say(Stream<List<int>> s, bool git) async* {
        await for (final b in s) {
          git ? v.giden += b.length : v.gelen += b.length;
          gecen += b.length;
          if (sinir != null && gecen > sinir) {
            kapat();
            return;
          }
          if (v.yavas) {
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
          yield b;
        }
      }

      unawaited(
        k.addStream(say(c, true)).then((_) => kapat(), onError: (_) => kapat()),
      );
      unawaited(
        c
            .addStream(say(k, false))
            .then((_) => kapat(), onError: (_) => kapat()),
      );
      unawaited(c.done.then((_) {}, onError: (_) {}));
      unawaited(k.done.then((_) {}, onError: (_) {}));
    });
    return v;
  }

  Future<void> kapat() async {
    await _s.close();
    for (final s in _hepsi) {
      s.destroy();
    }
  }
}
