/// Atölye'nin ajanlarına (Claude Code, Codex, Antigravity…) kullanıcının izniyle
/// soru sorar. Ajanı, modeli ve hangi makinede çalışacağını kullanıcı Atölye'den
/// seçer.
///
/// ```dart
/// final atolye = Atolye(
///   tanitim: const AtolyeTanitim(
///     ad: 'Notlarım', kimlik: 'com.ornek.notlarim',
///     aciklama: 'Notlarını özetler',
///   ),
///   depo: BenimGizliDepom(),
/// );
/// if (await atolye.kurulu && !await atolye.bagli) await atolye.baglan();
/// final yanit = await atolye.sor('Şu notu özetle: …');
/// ```
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// Uygulamanın izin ekranında görünen tanıtımı.
class AtolyeTanitim {
  const AtolyeTanitim({
    required this.ad,
    required this.kimlik,
    this.aciklama,
    this.ajanlar = const [],
    this.model,
    this.effort,
    this.araclar = const [],
  });

  /// Uygulamanın adı. Android'de sistemin bildirdiği ad gösterilir.
  final String ad;

  /// Paket adı biçiminde kimlik (com.ornek.uygulama).
  final String kimlik;

  /// Atölye'yi ne için kullanacağı, tek cümle.
  final String? aciklama;

  /// Önerilen ajanlar ('claude', 'codex', 'agy', 'opencode', 'gemini'); boşsa
  /// kullanıcının seçtiği.
  final List<String> ajanlar;

  /// İlk ajan için önerilen model ve effort; kullanıcı Atölye'den değiştirebilir.
  final String? model, effort;

  /// Ajanların kullanabileceği araçların ([Atolye.dinle]).
  final List<AtolyeAraci> araclar;

  Map<String, String> get _ekler => {
    if (aciklama != null) 'aciklama': aciklama!,
    if (ajanlar.isNotEmpty) 'ajanlar': ajanlar.join(','),
    if (model != null) 'model': model!,
    if (effort != null) 'effort': effort!,
  };
}

/// Uygulamanın Atölye'deki ajanlara açtığı bir iş ("notlarda ara"). Kullanıcı
/// Atölye'den açıp kapatır.
class AtolyeAraci {
  const AtolyeAraci(
    this.ad,
    this.aciklama,
    this.islev, {
    this.baslik,
    this.sema = const {'type': 'object'},
    this.okur = false,
    this.siler = false,
  });

  /// Küçük harf, rakam ve _ (notlarda_ara).
  final String ad;

  /// Ajana: ne yapar, ne zaman kullanılır.
  final String aciklama;

  /// Kullanıcının Atölye'de gördüğü ad.
  final String? baslik;

  /// Girdinin JSON Schema'sı.
  final Map<String, dynamic> sema;

  /// Hiçbir şey değiştirmez / geri alınamaz (silen araç kapalı başlar).
  final bool okur, siler;

  /// Sonuç metin ya da JSON'a çevrilebilen bir değer; atılan hatayı ajan görür.
  final FutureOr<Object?> Function(Map<String, dynamic> girdi) islev;

  Map<String, dynamic> get _tanim => {
    'name': ad,
    'title': baslik ?? ad,
    'description': aciklama,
    'inputSchema': sema,
    'annotations': {'readOnlyHint': okur, 'destructiveHint': siler},
  };
}

/// Kullanıcının verdiği izin: köprünün portu ve bu uygulamaya özel anahtar.
class AtolyeIzni {
  const AtolyeIzni(this.port, this.anahtar);
  final int port;
  final String anahtar;
}

/// İznin saklandığı yer. Anahtar gizlidir: uygulamanın güvenli deposunu kullan,
/// yedekleme ve eşitlemeye katma.
abstract class AtolyeDepo {
  Future<AtolyeIzni?> oku();
  Future<void> yaz(AtolyeIzni? izin);
}

/// Yalnız uygulama açıkken saklar (deneme için).
class AtolyeGeciciDepo implements AtolyeDepo {
  AtolyeIzni? _izin;
  @override
  Future<AtolyeIzni?> oku() async => _izin;
  @override
  Future<void> yaz(AtolyeIzni? izin) async => _izin = izin;
}

/// [kod] sabittir (sdk/BELGE.md), dile göre değişmez; [mesaj] kullanıcıya gösterilir.
class AtolyeHatasi implements Exception {
  const AtolyeHatasi(this.kod, this.mesaj);
  final String kod, mesaj;

  /// Kullanıcı izni kaldırmış ya da hiç vermemiş: [Atolye.baglan] gerekir.
  bool get izinGerek => kod == 'izin_yok';
  @override
  String toString() => mesaj;
}

class AtolyeAjani {
  const AtolyeAjani(this.ad, {required this.kurulu, required this.giris});
  final String ad;
  final bool kurulu, giris;
}

/// Ajan bir adım için izin istiyor (dosya yazmak, komut çalıştırmak…).
class AtolyeOnayi {
  const AtolyeOnayi(this.arac, this.ozet);
  final String arac, ozet;
}

class Atolye {
  Atolye({required this.tanitim, AtolyeDepo? depo, this.portBul})
    : depo = depo ?? AtolyeGeciciDepo();

  final AtolyeTanitim tanitim;
  final AtolyeDepo depo;

  /// Bilgisayarda köprünün portu (testler için); verilmezse Atölye'nin yazdığı dosyadan.
  final Future<int> Function()? portBul;

  static const _kanal = MethodChannel('atolye_baglanti');
  static const protokol = 2;

  /// Atölye bu cihazda var mı.
  Future<bool> get kurulu async {
    if (Platform.isAndroid) {
      return await _kanal.invokeMethod<bool>('kurulu') ?? false;
    }
    return portBul != null || await _portDosyasi.exists();
  }

  Future<bool> get bagli async => await depo.oku() != null;

  /// Kullanıcıdan izin ister. Vermezse [AtolyeHatasi] ('izin_verilmedi').
  Future<void> baglan() async =>
      _sakla(Platform.isAndroid ? await _androidIzni() : await _masaustuIzni());

  /// Anahtarı unutur. İznin kendisi Atölye › Ayarlar › Bağlı uygulamalar'dan kaldırılır.
  Future<void> unut() => _sirayla(() => depo.yaz(null));

  Future<AtolyeIzni> _androidIzni({
    bool uyandir = false,
    bool sorma = false,
  }) async {
    final r = await _kanal.invokeMapMethod<String, dynamic>('baglan', {
      ...tanitim._ekler,
      'uyandir': uyandir,
      'sorma': sorma,
    });
    final port = r?['port'], anahtar = r?['token'];
    if (port is int && anahtar is String && anahtar.isNotEmpty) {
      return AtolyeIzni(port, anahtar);
    }
    throw AtolyeHatasi(
      '${r?['kod'] ?? 'baglanamadi'}',
      '${r?['hata'] ?? 'Atölye yanıt vermedi.'}',
    );
  }

  static String get _ev =>
      Platform.environment['ATOLYE_EV'] ??
      '${Platform.environment['HOME'] ?? Platform.environment['USERPROFILE']}/.atolye';

  static File get _portDosyasi => File('$_ev/kopru.port');

  /// Köprünün kanıt verdiği anahtar, depoda bu önekle durur: ona bir daha
  /// düz anahtar gönderilmez.
  static const _kanitli = 'kanitli:';

  /// Aynı bilgi, bu çalışmada: aynı anda açılan bağlantılar depoyu beklemesin.
  static final _kanitlilar = <String>{};

  static String _ham(String anahtar) => anahtar.startsWith(_kanitli)
      ? anahtar.substring(_kanitli.length)
      : anahtar;

  static bool _ayni(AtolyeIzni? a, AtolyeIzni b) =>
      a != null && _ham(a.anahtar) == _ham(b.anahtar);

  static Future<void> _son = Future.value();

  /// Depo yazmaları sırayla: geç biten bir yazma kanıt bilgisini ezmesin.
  static Future<T> _sirayla<T>(Future<T> Function() is_) {
    final f = _son.then((_) => is_());
    _son = f.then((_) {}, onError: (_) {});
    return f;
  }

  /// İzni yazar; aynı anahtar daha önce kanıtlandıysa bu bilgi silinmez.
  /// [yerine]: yalnız depoda hâlâ bu izin duruyorsa yazar; bağlanırken
  /// unutulan ya da yenilenen izin geri gelmesin, onunla bağlanılmasın.
  Future<AtolyeIzni> _sakla(AtolyeIzni izin, {AtolyeIzni? yerine}) =>
      _sirayla(() async {
        final ham = _ham(izin.anahtar);
        final eski = await depo.oku();
        if (yerine != null && !_ayni(eski, yerine)) {
          throw eski == null
              ? const AtolyeHatasi('izin_yok', 'Önce Atölye’ye bağlan.')
              : const AtolyeHatasi(
                  'baglanamadi',
                  'İzin yenilendi; yeniden dene.',
                );
        }
        final kanitli =
            izin.anahtar != ham ||
            eski?.anahtar == '$_kanitli$ham' ||
            _kanitlilar.contains(ham);
        final yeni = AtolyeIzni(izin.port, kanitli ? '$_kanitli$ham' : ham);
        await depo.yaz(yeni);
        return yeni;
      });

  /// Bağlanır ve tanışır. Köprü anahtarı bildiğini kanıtlar, sonra biz:
  /// anahtarın kendisi gönderilmez (köprü kapalıyken portu başka bir program
  /// tutabilir). Yalnız kanıt vermeyi bilmeyen eski köprüye düz gider.
  Future<_Baglanti> _gir(_Baglanti b, AtolyeIzni izin) async {
    final anahtar = _ham(izin.anahtar);
    final isaretli = izin.anahtar != anahtar;
    final kesin =
        isaretli ||
        anahtar.startsWith('ak1_') ||
        (!Platform.isAndroid &&
            portBul == null &&
            await File('$_ev/kanit').exists());
    const yabanci = AtolyeHatasi(
      'kopru_kapali',
      'Yanıt veren program Atölye değil: Atölye’yi aç ve yeniden dene.',
    );
    String imza(String metin) =>
        '${Hmac(sha256, utf8.encode(anahtar)).convert(utf8.encode(metin))}';
    final r = Random.secure();
    final n = [
      for (var i = 0; i < 16; i++)
        r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    final Map<String, dynamic> y;
    try {
      y = await b.iste('selam', {
        'iz': imza('atolye-iz').substring(0, 16),
        'n': n,
      });
    } on AtolyeHatasi catch (e) {
      if (!e.izinGerek || b.kanitBilir) rethrow;
      if (kesin) throw yabanci;
      await b.kapat();
      final eski = await _Baglanti.ac(izin.port);
      try {
        // Bu sırada başka bir bağlantı köprünün kanıtını görmüş olabilir.
        if (_kanitlilar.contains(anahtar)) throw yabanci;
        return eski..selam = await eski.iste('hello', {'token': anahtar});
      } catch (_) {
        await eski.kapat();
        rethrow;
      }
    }
    if (y['kanit'] != imza('kopru|$n|${y['n']}')) throw yabanci;
    _kanitlilar.add(anahtar);
    if (!isaretli) await _sakla(izin, yerine: izin);
    return b
      ..selam = await b.iste('hello', {'kanit': imza('uygulama|$n|${y['n']}')});
  }

  Future<int> _port() async {
    if (portBul != null) return portBul!();
    try {
      return int.parse((await _portDosyasi.readAsString()).trim());
    } catch (_) {
      return 8765;
    }
  }

  Future<AtolyeIzni> _masaustuIzni() async {
    final port = await _port();
    final b = await _Baglanti.ac(port);
    try {
      final r = await b.iste('izin_iste', {
        'ad': tanitim.ad,
        'kimlik': tanitim.kimlik,
        ...tanitim._ekler,
        if (tanitim.araclar.isNotEmpty)
          'araclar': [for (final a in tanitim.araclar) a._tanim],
      }, const Duration(seconds: 130));
      return AtolyeIzni((r['port'] as int?) ?? port, r['token'] as String);
    } finally {
      await b.kapat();
    }
  }

  /// [sorma]: izin yoksa Atölye'nin izin penceresi açılmaz. [uyandir]: kapalı
  /// köprü Android'de başlatılır (Atölye'nin ekranı bir an öne gelir).
  Future<_Baglanti> _baglan({bool sorma = false, bool uyandir = true}) async {
    var izin = await depo.oku();
    if (izin == null) {
      throw const AtolyeHatasi('izin_yok', 'Önce Atölye’ye bağlan.');
    }
    final ilk = izin;
    var yeni = false;
    _Baglanti b;
    try {
      b = await _Baglanti.ac(izin.port);
    } on AtolyeHatasi {
      if (Platform.isAndroid && !uyandir) rethrow;
      // Köprü kapalı ya da portu değişmiş: Android'de Atölye başlatır, izin yeniden sorulmaz.
      try {
        izin = Platform.isAndroid
            ? await _androidIzni(uyandir: true, sorma: sorma)
            : AtolyeIzni(await _port(), izin.anahtar);
      } on AtolyeHatasi catch (e) {
        if (e.izinGerek) await _sil(ilk);
        rethrow;
      }
      b = await _Baglanti.ac(izin.port);
      yeni = true;
    }
    b.izin = izin;
    try {
      if (yeni) b.izin = await _sakla(izin, yerine: ilk);
      final giden = b.izin;
      // Eski köprüde yeni bir bağlantı döner.
      return (await _gir(b, giden))..izin = giden;
    } catch (e) {
      await b.kapat();
      if (e is AtolyeHatasi && e.izinGerek) await _sil(b.izin);
      rethrow;
    }
  }

  /// Kaldırılan izni unutur; bu arada yenilendiyse yenisine dokunmaz.
  Future<void> _sil(AtolyeIzni giden) => _sirayla(() async {
    if (_ayni(await depo.oku(), giden)) await depo.yaz(null);
  });

  Future<T> _ile<T>(Future<T> Function(_Baglanti) is_) async {
    final b = await _baglan();
    try {
      return await is_(b);
    } on AtolyeHatasi catch (e) {
      if (e.izinGerek) await _sil(b.izin);
      rethrow;
    } finally {
      await b.kapat();
    }
  }

  Future<List<AtolyeAjani>> ajanlar() => _ile(
    (b) async => [
      for (final a in (b.selam['ajanlar'] as List?) ?? const [])
        if (a is Map)
          AtolyeAjani(
            '${a['ad']}',
            kurulu: a['kurulu'] == true,
            giris: a['giris'] == true,
          ),
    ],
  );

  /// Kısa soru: araçsız, geçmişsiz tek yanıt. En hızlısı. [ajan] verilmezse
  /// kullanıcının seçtiği yanıtlar.
  Future<String> tekTur(
    String metin, {
    String? ajan,
    String? model,
    String? effort,
    Duration sure = const Duration(minutes: 2),
  }) => _ile((b) async {
    final r = await b.iste('tek_tur', {
      'ajan': ?ajan,
      'metin': metin,
      'model': ?model,
      'effort': ?effort,
      'sure': sure.inSeconds,
    }, sure + const Duration(seconds: 15));
    return '${r['metin'] ?? ''}';
  });

  /// Sohbet: ajan araç kullanabilir, [oturum] verilirse aynı sohbet sürer.
  ///
  /// [parca] yanıt yazılırken gelir. [onay] ajanın izin istediği adımlara karar verir;
  /// verilmezse hepsi reddedilir. Her adımı kullanıcıya sor, kendiliğinden onaylama.
  Future<({String metin, String oturum})> sor(
    String metin, {
    String? ajan,
    String? model,
    String? effort,
    String? baslik,
    String? oturum,
    void Function(String metin)? parca,
    Future<bool> Function(AtolyeOnayi istek)? onay,
    Future<void>? iptal,
    Duration sessizlik = const Duration(minutes: 6),
  }) => _ile((b) async {
    var id = oturum;
    var vazgecildi = false;
    unawaited(iptal?.then((_) => vazgecildi = true));
    if (id == null) {
      final r = await b.iste('oturum_ac', {
        'ajan': ?ajan,
        'mod': 'sor',
        'model': ?model,
        'effort': ?effort,
        'baslik': baslik ?? tanitim.ad,
      });
      id = '${(r['oturum'] as Map)['id']}';
    }
    // Sohbet açılırken durdurulan iş hiç başlamasın.
    await Future<void>.value();
    if (vazgecildi) throw const AtolyeHatasi('durduruldu', 'Durduruldu.');
    final bitti = Completer<void>();
    // Yanıt anahtarına göre birikir: bir metin parça parça ya da bütün gelebilir.
    final metinler = <String, String>{};
    late Timer bekci;
    var sorulan = 0; // kullanıcı karar verirken sessizlik sayılmaz
    void uyandi() {
      if (sorulan > 0) return;
      bekci = Timer(sessizlik, () {
        if (!bitti.isCompleted) {
          bitti.completeError(
            const AtolyeHatasi(
              'zaman_asimi',
              'Ajan uzun süredir yanıt vermiyor.',
            ),
          );
        }
      });
    }

    uyandi();
    final abone = b.olaylar.listen(
      (e) {
        if (e['oturum'] != id) return;
        bekci.cancel();
        uyandi();
        final anahtar = '${e['anahtar'] ?? ''}';
        switch (e['ev']) {
          case 'parca':
            metinler[anahtar] = '${metinler[anahtar] ?? ''}${e['metin'] ?? ''}';
            parca?.call(metinler[anahtar]!);
          case 'metin':
            metinler[anahtar] = '${e['metin'] ?? ''}';
            parca?.call(metinler[anahtar]!);
          case 'arac':
            metinler.clear(); // araçtan önceki ara sözler yanıt değildir
          case 'onay':
            sorulan++;
            bekci.cancel();
            unawaited(() async {
              var evet = false;
              try {
                evet =
                    await onay?.call(
                      AtolyeOnayi('${e['arac'] ?? ''}', '${e['ozet'] ?? ''}'),
                    ) ??
                    false;
              } catch (_) {}
              if (--sorulan == 0 && !bitti.isCompleted) {
                bekci.cancel();
                uyandi();
              }
              try {
                await b.iste('onay', {
                  'oturum': id,
                  'rid': e['rid'],
                  'karar': evet ? 'izin' : 'red',
                });
              } catch (_) {}
            }());
          case 'bitti':
            if (bitti.isCompleted) return;
            final hata = e['hata'];
            hata == null || hata == false
                ? bitti.complete()
                : bitti.completeError(AtolyeHatasi('ajan_hatasi', '$hata'));
        }
      },
      onDone: () {
        if (!bitti.isCompleted) bitti.completeError(b.kesilme);
      },
    );
    unawaited(
      iptal?.then((_) async {
        try {
          await b.iste('durdur', {'oturum': id});
        } catch (_) {}
        if (!bitti.isCompleted) {
          bitti.completeError(const AtolyeHatasi('durduruldu', 'Durduruldu.'));
        }
      }),
    );
    // Yanıt beklenmeden önce hata gelirse yakalanmamış sayılmasın.
    bitti.future.ignore();
    try {
      await b.iste('gonder', {'oturum': id, 'metin': metin});
      try {
        await bitti.future;
      } on AtolyeHatasi catch (e) {
        if (e.kod == 'zaman_asimi') {
          // Bırakılan iş arkada sürmesin.
          try {
            await b.iste('durdur', {'oturum': id}, const Duration(seconds: 10));
          } catch (_) {}
        }
        rethrow;
      }
      return (metin: metinler.values.join('\n\n').trim(), oturum: id);
    } finally {
      bekci.cancel();
      await abone.cancel();
    }
  });

  /// Ajanların [AtolyeTanitim.araclar] çağrılarını yanıtlar; uygulama açıkken
  /// bir kez çağır. Kopan bağlantı yeniden kurulur; kapalı köprü yalnız bir kez
  /// başlatılır, sonra açılması beklenir. [dur] tamamlanınca biter;
  /// izin kaldırılırsa [AtolyeHatasi] ('izin_yok').
  Future<void> dinle({Future<void>? dur}) async {
    var bitti = false, ilk = true;
    _Baglanti? acik;
    unawaited(
      dur?.then((_) {
        bitti = true;
        acik?.kapat();
      }),
    );
    while (!bitti) {
      try {
        // Kapalı köprü bir kez uyandırılır: yinelense Atölye'nin ekranı birkaç
        // saniyede bir öne gelir, kullanıcının kapattığı köprü de açılırdı.
        final uyandir = ilk;
        ilk = false;
        final b = acik = await _baglan(sorma: true, uyandir: uyandir);
        if (bitti) return await b.kapat(); // bağlanırken durduruldu
        final sonu = Completer<void>();
        b.olaylar.listen((e) {
          if (e['ev'] == 'arac_cagri') unawaited(_cagri(b, e));
        }, onDone: sonu.complete);
        try {
          await b.iste('arac_bildir', {
            'araclar': [for (final a in tanitim.araclar) a._tanim],
          });
          await sonu.future;
          if (b.izinKaldirildi) throw _kaldirildi;
        } on AtolyeHatasi catch (e) {
          if (e.izinGerek) await _sil(b.izin);
          rethrow;
        } finally {
          await b.kapat();
        }
      } on AtolyeHatasi catch (e) {
        final izinsiz = e.izinGerek || e.kod == 'izin_verilmedi';
        if (izinsiz && !bitti) rethrow;
      }
      if (!bitti) {
        await Future.any<void>([
          Future<void>.delayed(const Duration(seconds: 5)),
          ?dur,
        ]);
      }
    }
  }

  Future<void> _cagri(_Baglanti b, Map<String, dynamic> e) async {
    Map<String, dynamic> y;
    try {
      final a = tanitim.araclar.firstWhere((a) => a.ad == e['arac']);
      y = {
        'yanit': await a.islev(
          ((e['girdi'] as Map?) ?? const {}).cast<String, dynamic>(),
        ),
      };
      jsonEncode(y);
    } catch (h) {
      y = {'hata_metni': '$h'};
    }
    try {
      await b.iste('arac_yanit', {'cagri': e['no'], ...y});
    } catch (_) {}
  }

  /// Bir sohbeti Atölye'den siler.
  Future<void> sohbetiSil(String oturum) =>
      _ile((b) => b.iste('oturum_sil', {'oturum': oturum}));
}

const _kaldirildi = AtolyeHatasi('izin_yok', 'Atölye’deki izin kaldırılmış.');
const _kesildi = AtolyeHatasi(
  'baglanti_kesildi',
  'Atölye ile bağlantı kesildi.',
);

class _Baglanti {
  _Baglanti(this._ws) {
    _ws.listen(
      (ham) {
        final Map<String, dynamic> m;
        try {
          m = (jsonDecode('$ham') as Map).cast<String, dynamic>();
        } catch (_) {
          return;
        }
        if (m.containsKey('ev')) {
          _olaylar.add(m);
          return;
        }
        final c = _bekleyen.remove(m['no']);
        if (c == null) return;
        if (m['kanit'] == true) kanitBilir = true;
        if (m['hata'] != null) {
          final kod =
              m['kod'] ??
              (m['hata'] == 'yetkisiz' ? 'izin_yok' : 'ajan_hatasi');
          c.completeError(AtolyeHatasi('$kod', '${m['hata']}'));
        } else {
          c.complete((m['sonuc'] as Map?)?.cast<String, dynamic>() ?? const {});
        }
      },
      onDone: _bitti,
      onError: (_) => _bitti(),
      cancelOnError: true,
    );
  }

  static Future<_Baglanti> ac(int port) async {
    try {
      return _Baglanti(
        await WebSocket.connect(
          'ws://127.0.0.1:$port',
        ).timeout(const Duration(seconds: 10)),
      );
    } catch (_) {
      throw const AtolyeHatasi(
        'kopru_kapali',
        'Atölye çalışmıyor: aç ve yeniden dene.',
      );
    }
  }

  final WebSocket _ws;
  final _bekleyen = <int, Completer<Map<String, dynamic>>>{};
  final _olaylar = StreamController<Map<String, dynamic>>.broadcast();
  Map<String, dynamic> selam = const {};

  /// Köprü "selam"ı biliyor ama anahtarı tanımadı.
  bool kanitBilir = false;
  int _no = 0;

  Stream<Map<String, dynamic>> get olaylar => _olaylar.stream;
  bool get izinKaldirildi => _ws.closeCode == 4401;
  AtolyeHatasi get kesilme => izinKaldirildi ? _kaldirildi : _kesildi;

  /// Bu bağlantının girdiği izin.
  late AtolyeIzni izin;

  void _bitti() {
    final e = kesilme;
    for (final c in _bekleyen.values) {
      c.completeError(e);
    }
    _bekleyen.clear();
    if (!_olaylar.isClosed) _olaylar.close();
  }

  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> arg = const {},
    Duration sure = const Duration(seconds: 60),
  ]) {
    final no = ++_no;
    final c = _bekleyen[no] = Completer();
    if (_ws.readyState != WebSocket.open) {
      _bekleyen.remove(no);
      return Future.error(kesilme);
    }
    _ws.add(jsonEncode({'no': no, 'op': op, ...arg}));
    return c.future.timeout(
      sure,
      onTimeout: () {
        _bekleyen.remove(no);
        throw const AtolyeHatasi('zaman_asimi', 'Atölye yanıt vermedi.');
      },
    );
  }

  Future<void> kapat() => _ws.close();
}
