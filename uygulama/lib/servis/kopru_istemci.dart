import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'kanit.dart';
import 'ws_ac.dart';

import '../dil/dil.dart';
import '../model/yol.dart';
import 'telefon_araclari.dart';

enum BaglantiDurumu { kapali, baglaniyor, bagli, yetkisiz }

class KopruHatasi implements Exception {
  KopruHatasi(this.mesaj, {this.ayrinti, this.ulasmadi = false});
  final String mesaj;

  /// Köprü "olmaz" demedi; yanıtı gelmedi (bağlantı koptu).
  final bool ulasmadi;

  /// Köprünün verdiği yapılandırılmış ayrıntı (ör. SSH hatasının türü).
  final Map<String, dynamic>? ayrinti;
  @override
  String toString() => mesaj;
}

class _Yetkisiz implements Exception {
  const _Yetkisiz();
}

class _Yabanci implements Exception {
  const _Yabanci();
}

/// Termux'taki Atölye köprüsüne WebSocket bağlantısı.
///
/// İstekler `no` ile eşlenir ([iste]); köprünün yayınladığı olaylar
/// ([olaylar]) her bağlı ekrana gider. Bağlantı koparsa kendiliğinden
/// yeniden bağlanır.
class KopruIstemci {
  KopruIstemci({
    required this.port,
    required this.token,
    this.cihazEkran = false,
    this.cihazTelefon = false,
    this.host = '127.0.0.1',
  });

  final int port;

  /// Cihaz kendi anahtarını alınca değişir (bağlantı kesilmeden).
  String token;

  /// Köprünün adresi: bu cihaz ya da tünelin ucu için 127.0.0.1; Tailscale'den
  /// doğrudan bağlantıda makinenin Tailscale adı (ör. ofis.tail123.ts.net).
  final String host;

  /// Bu telefonun kendi köprüsü (Termux): köprü ekran isteklerini (telefon
  /// kontrolü) bu istemciye gönderebilir.
  final bool cihazEkran;

  /// Bilgisayardaki köprüye: bu telefon oradaki ajanlara açık (telefon MCP'si).
  final bool cihazTelefon;

  final durum = ValueNotifier(BaglantiDurumu.kapali);
  final _olaylar = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get olaylar => _olaylar.stream;

  WebSocketChannel? _kanal;
  StreamSubscription? _abone;
  final _bekleyen = <int, Completer<Map<String, dynamic>>>{};
  int _no = 0;
  bool _kapatildi = false;
  Timer? _tekrar;
  int _deneme = 0;

  // Olay sırası (köprü 0.13+): köprü her olaya artan bir numara verir.
  // Yeniden bağlanırken son görülen numara söylenir, arada kaçanlar gelir.
  String? _kopruKimlik;
  int? _sira;
  int? _selamNo;

  /// Son bağlanışta kaçan olaylar köprüden geldi mi (geldiyse geçmişi
  /// yeniden yüklemeye gerek yok).
  bool devam = false;

  /// Bağlanırken köprüde bekleyen onaylar; eski köprüde null.
  List<Map<String, dynamic>>? acikOnaylar;

  Uri get _wsAdres => Uri(scheme: 'ws', host: host, port: port);

  /// Dosya ve sayfa adreslerindeki anahtar (köprü 0.27+): ana anahtar
  /// değil; önizlenen bir sayfa adresini okusa da köprüyü yönetemez. Eski
  /// köprüde ana anahtar.
  String? onizlemeAnahtari;
  String get _adresAnahtari =>
      onizlemeAnahtari ?? (Kanit.kanitli(token) ? '' : token);

  /// Karşıdaki program köprünün anahtarını bilmiyor (port başka bir programda
  /// ya da tünel başka yere çıkıyor): anahtar gönderilmedi, yeniden denenir.
  bool yabanci = false;

  /// Köprünün proje kökü (köprü 0.59+): sayfalara yalnız kendi projesini açan
  /// anahtar verilebilir.
  String? _kok;

  /// Uygulamanın içinde açılan sayfa kendi adresini okuyabilir: ona bütün
  /// projeleri açan anahtar değil, yalnız kendi projesininki gider. Köprü bu
  /// anahtarla gizli dosyaları (.env, .git) vermez; gizli bir klasördeki sayfa
  /// (ajanların tasarımları .atolye/ekler'dedir) yalnız kendi klasörünü açar.
  String _sayfaAnahtari(String yol) {
    final anahtar = onizlemeAnahtari, kok = _kok;
    if (anahtar == null || kok == null) return _adresAnahtari;
    final ic = yol.startsWith('$kok/')
        ? yol.substring(kok.length + 1).split('/')
        : const <String>[];
    final gizli =
        ic.length > 2 &&
        ic.sublist(1, ic.length - 1).any((x) => x.startsWith('.')) &&
        !ic.any((x) => x.toLowerCase() == '.git');
    final klasor = ic.length > 1 && !gizli
        ? '$kok/${ic.first}'
        : yol.substring(0, yol.lastIndexOf('/').clamp(0, yol.length));
    if (klasor.isEmpty) return _adresAnahtari;
    final imza = Hmac(
      sha256,
      utf8.encode(anahtar),
    ).convert(utf8.encode(klasor));
    final kod = base64Url.encode(utf8.encode(klasor)).replaceAll('=', '');
    return 'k.$kod.$imza';
  }

  /// Köprünün sunduğu bir dosyanın adresi (resim, PDF…).
  Uri dosyaAdresi(String yol) => Uri(
    scheme: 'http',
    host: host,
    port: port,
    path: '/dosya',
    queryParameters: {
      'yol': yol,
      't': Kanit.dosyaImzasi(token, 'dosya', yol) ?? _adresAnahtari,
    },
  );

  /// Dosyalar sayfasındaki dosyanın küçük resmi.
  Uri kucukAdresi(String yol, int en) => Uri(
    scheme: 'http',
    host: host,
    port: port,
    path: '/kucuk',
    queryParameters: {
      'yol': yol,
      't': Kanit.dosyaImzasi(token, 'kucuk', yol) ?? token,
      'en': '$en',
    },
  );

  /// Dosyayı yolu adreste olacak biçimde verir (köprü 0.7+): HTML
  /// sayfaları göreli css/js/resimleriyle tarayıcıda düzgün açılır.
  Uri sayfaAdresi(String yol) => Uri(
    scheme: 'http',
    host: host,
    port: port,
    pathSegments: [
      's',
      _sayfaAnahtari(yol),
      ...yol.yolParcalari,
      if (yol.endsWith('/')) '',
    ],
  );

  Uri get saglikAdresi =>
      Uri(scheme: 'http', host: host, port: port, path: '/saglik');

  Future<void> baglan() async {
    _kapatildi = false;
    _tekrar?.cancel();
    if (durum.value == BaglantiDurumu.bagli ||
        durum.value == BaglantiDurumu.baglaniyor) {
      return;
    }
    durum.value = BaglantiDurumu.baglaniyor;
    try {
      var kanal = await _hatAc();
      if (kanal == null) return;
      final kimligi = await _tanis();
      if (kimligi == null) {
        // Kanıt veremeyen eski köprü: tanımadığı iletiden sonra hattı kapatır.
        _hattiBirak();
        kanal = await _hatAc();
        if (kanal == null) return;
        // Bu sırada başka bir bağlantı köprünün kanıtını görmüş olabilir.
        if (Kanit.kanitli(token)) throw const _Yabanci();
      }
      final yanit = await _istek({
        'op': 'hello',
        ...kimligi ?? {'token': token},
        // Köprü ajanlara giden notları ve kendi iletilerini bu dilde yazar.
        'dil': Dil.kod,
        if (_kopruKimlik != null) 'kimlik': _kopruKimlik,
        if (_sira != null) 'son': _sira,
        if (cihazEkran || cihazTelefon)
          // "denetim": dokunmadan önce ödeme/gönderme denetimini telefon yapar.
          'cihaz': [
            if (cihazEkran) 'ekran',
            if (cihazTelefon) 'telefon',
            'denetim',
            // Kamera, pano, konum, SMS… (TelefonAraclari.kt)
            'araclar',
          ],
        if (cihazEkran || cihazTelefon)
          'cihaz_bilgi': ?await TelefonAraclari.cihaz(),
      }, selam: true);
      if (yanit['hata'] != null) {
        await _yetkisizKapat();
        return;
      }
      _deneme = 0;
      yabanci = false;
      durum.value = BaglantiDurumu.bagli;
    } on _Yetkisiz {
      await _yetkisizKapat();
    } on _Yabanci {
      yabanci = true;
      _hattiBirak();
      _koptu();
    } catch (_) {
      _koptu();
    }
  }

  Future<void> _yetkisizKapat() async {
    final kanal = _kanal;
    yabanci = false;
    durum.value = BaglantiDurumu.yetkisiz;
    _kapatildi = true;
    await kanal?.sink.close();
  }

  /// Hattı açar; bu sırada kapatıldıysak null.
  Future<WebSocketChannel?> _hatAc() async {
    final kanal = wsAc(_wsAdres);
    await kanal.ready.timeout(const Duration(seconds: 5));
    if (_kapatildi) {
      // Bağlanırken kapatıldı (makine değişti): görünmeyen bağlantı kalmasın.
      unawaited(kanal.sink.close());
      durum.value = BaglantiDurumu.kapali;
      return null;
    }
    _kanal = kanal;
    void bitti() {
      if (!identical(_kanal, kanal)) return;
      // Tanışırken kapanan hattın ne olacağına [baglan] karar verir.
      _tanisiyor ? _bekleyenleriDusur() : _koptu();
    }

    _abone = kanal.stream.listen(
      _gelen,
      onDone: bitti,
      onError: (_) => bitti(),
    );
    return kanal;
  }

  void _hattiBirak() {
    unawaited(_abone?.cancel());
    _abone = null;
    unawaited(_kanal?.sink.close().catchError((_) => null));
    _kanal = null;
  }

  bool _tanisiyor = false;

  /// Köprü anahtarı bildiğini kanıtlar; dönen, "hello"ya eklenecek bizim
  /// kanıtımız. Kanıtı bilmeyen eski köprüde null.
  Future<Map<String, dynamic>?> _tanis() async {
    final sayi = Kanit.yeniSayi(), anahtar = token;
    final Map<String, dynamic> y;
    _tanisiyor = true;
    try {
      y = await _istek(Kanit.selam(anahtar, sayi));
    } finally {
      _tanisiyor = false;
    }
    if (y['hata'] != null) {
      if (y['kanit'] == true) throw const _Yetkisiz();
      if (Kanit.kanitli(anahtar)) throw const _Yabanci();
      return null;
    }
    final kanit = Kanit.yanitla(anahtar, sayi, y['sonuc']);
    if (kanit == null) throw const _Yabanci();
    // Kanıt görüldü: bundan sonrası kopsa da düz anahtara dönülmez.
    Kanit.isaretle(anahtar);
    return {'kanit': kanit};
  }

  void _gelen(dynamic ham) {
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(ham as String) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final no = m['no'];
    if (no is int && _bekleyen.containsKey(no)) {
      // Selam yanıtı burada, eşzamanlı işlenir: hemen ardından gelen
      // kaçan olaylar doğru sırayla değerlendirilsin.
      if (no == _selamNo) _selamIsle(m);
      _bekleyen.remove(no)!.complete(m);
      return;
    }
    if (m['ev'] != null) {
      final s = m['sira'];
      if (s is int) {
        final son = _sira;
        if (son != null && s <= son) return; // zaten görüldü
        _sira = s;
      }
      _onayTut(m);
      _olaylar.add(m);
    }
  }

  /// [acikOnaylar] bağlantı boyunca güncel kalır: sonradan açılan bir ekran
  /// bekleyen izinleri buradan doğru görür.
  void _onayTut(Map<String, dynamic> m) {
    final l = acikOnaylar;
    if (l == null) return;
    bool ayni(Map<String, dynamic> x) =>
        x['rid'] == m['rid'] && x['oturum'] == m['oturum'];
    switch (m['ev']) {
      case 'onay' when m['rid'] != null:
        if (!l.any(ayni)) l.add(m);
      case 'onay_kapandi':
        l.removeWhere(ayni);
      case 'bitti':
        l.removeWhere((x) => x['oturum'] == m['oturum']);
    }
  }

  void _selamIsle(Map<String, dynamic> m) {
    _selamNo = null;
    final s = m['sonuc'];
    if (m['hata'] != null || s is! Map) return;
    final kimlik = s['kimlik'] as String?;
    devam = s['devam'] == true && kimlik != null && kimlik == _kopruKimlik;
    _kopruKimlik = kimlik;
    onizlemeAnahtari = s['onizleme'] as String?;
    _kok = s['kok'] as String?;
    _mesajKimligi = s['mesaj_kimligi'] == true;
    Kanit.saat(token, s['saat']);
    // Devam edilmiyorsa sıra köprünün şimdiki numarasından başlar.
    if (!devam) _sira = s['sira'] as int?;
    final o = s['onaylar'];
    acikOnaylar = o is List
        ? [for (final x in o.whereType<Map>()) x.cast<String, dynamic>()]
        : null;
  }

  void _koptu() {
    _abone?.cancel();
    _abone = null;
    _kanal = null;
    _bekleyenleriDusur();
    if (durum.value != BaglantiDurumu.yetkisiz) {
      durum.value = BaglantiDurumu.kapali;
    }
    if (_kapatildi) return;
    final bekle = Duration(seconds: (1 << _deneme.clamp(0, 4)));
    _deneme++;
    _tekrar = Timer(bekle, baglan);
  }

  void _bekleyenleriDusur() {
    for (final c in _bekleyen.values) {
      if (!c.isCompleted) {
        c.completeError(KopruHatasi(tx('bağlantı koptu'), ulasmadi: true));
      }
    }
    _bekleyen.clear();
  }

  /// Uzun sürebilen işler: yanıtı 60 sn yerine 10 dakika beklenir (yoksa
  /// iş köprüde sürerken uygulama "yanıt vermedi" derdi).
  static const _uzunIsler = {
    'opencode_entegrasyonlar',
    'opencode_giris_baslat',
    'uzak_kopru_hazirla',
    'git_klonla',
    'git_push',
    'git_pull',
    'git_commit',
    'gh_pr',
    'gh_anahtar_ekle',
    'sunucu_anahtar_gonder',
    'sunucu_dene',
    'uzak_kopru_kaldir',
    'yukle',
    'derleme_baslat',
    'derleme_indir',
    'kopru_guncelle',
    'ses_araci', // onay beklenebilir
    'gemini_dene',
    'kendi_incele', // sunucudaki her modelin özelliği ayrı sorulur
    'adb_kur',
    'adb_esle',
    'adb_baglan',
    'arac_liste', // denetlerken araçların sunucularına bağlanılır
    'arac_ekle',
    'arac_sil',
    'kota_surdur', // öteki ajan açılırken
  };

  Future<Map<String, dynamic>> _istek(
    Map<String, dynamic> m, {
    bool selam = false,
  }) {
    final kanal = _kanal;
    if (kanal == null) {
      return Future.error(KopruHatasi(tx('bağlı değil'), ulasmadi: true));
    }
    final no = ++_no;
    if (selam) _selamNo = no;
    final c = Completer<Map<String, dynamic>>();
    _bekleyen[no] = c;
    kanal.sink.add(jsonEncode({...m, 'no': no}));
    return c.future.timeout(
      _uzunIsler.contains(m['op'])
          ? const Duration(minutes: 10)
          : const Duration(seconds: 60),
      onTimeout: () {
        _bekleyen.remove(no);
        throw KopruHatasi(tx('köprü yanıt vermedi'), ulasmadi: true);
      },
    );
  }

  /// Bir işlem iste; köprü hata dönerse [KopruHatasi] atar.
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> params = const {},
  ]) async {
    final yanit = await _istek({'op': op, ...params});
    if (yanit['hata'] != null) {
      final a = yanit['hata_ayrinti'];
      throw KopruHatasi(
        yanit['hata'].toString(),
        ayrinti: a is Map ? a.cast<String, dynamic>() : null,
      );
    }
    return (yanit['sonuc'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  /// Tailscale'den doğrudan eşleşme: anahtarsız bağlanır, köprü bu cihazın
  /// kendi Tailscale hesabında olduğunu doğrularsa anahtarını verir.
  /// {token, surum, makine, port}.
  /// [cihaz]: bu cihazın tanıtımı; makine ona özel bir anahtar verir.
  /// [vazgecildi] true dönerse istenmez, null döner.
  Future<Map<String, dynamic>?> eslesTailscale([
    Map<String, dynamic>? cihaz,
    bool Function()? vazgecildi,
  ]) async {
    final WebSocketChannel k;
    try {
      k = wsAc(_wsAdres);
      await k.ready.timeout(const Duration(seconds: 6));
    } catch (_) {
      throw KopruHatasi(
        tx(
          "{a} adresindeki köprüye ulaşılamadı. O makinede Atölye'yi aç ve "
          "güncelle.",
          {'a': host},
        ),
        ayrinti: const {'ulasilamadi': true},
      );
    }
    try {
      if (vazgecildi?.call() ?? false) return null;
      k.sink.add(jsonEncode({'no': 1, 'op': 'ts_esles', 'cihaz': ?cihaz}));
      final ham = await k.stream.first.timeout(const Duration(seconds: 10));
      final y = jsonDecode(ham as String) as Map<String, dynamic>;
      if (y['hata'] != null) throw KopruHatasi('${y['hata']}');
      final r = (y['sonuc'] as Map?)?.cast<String, dynamic>();
      if (r == null || r['token'] is! String) {
        throw KopruHatasi(tx('Köprü eşleşmeyi tanımadı: köprüyü güncelle.'));
      }
      return r;
    } finally {
      await k.sink.close();
    }
  }

  /// Köprü aynı mesajı kimliğinden tanır, ikinci kez işlemez (köprü 0.69+).
  bool _mesajKimligi = false;

  /// Yanıtı gelmeyen mesajlar (sohbet → içeriği ve kimliği). Yazma kutusuna
  /// dönen aynı metin yeniden gönderilirse aynı kimlikle gider: ilki aslında
  /// ulaştıysa iş iki kez yapılmaz. Uygulama kapanıp açılsa da bilinir
  /// ([ulasmayaniSakla]); on dakika sonra aynı metin yeni bir mesajdır.
  static final _ulasmayan = <String, (String, String, DateTime)>{};
  static const _ulasmayanOmru = Duration(minutes: 10);
  static void Function(String)? _ulasmayaniYaz;
  static final _rastgele = Random.secure();

  /// Açılışta bir kez: önceki çalışmada yanıtı gelmeyen mesajlar ve bundan
  /// sonrakilerin yazılacağı yer. Mesajın kendisi değil özeti saklanır.
  static void ulasmayaniSakla(String? kayit, void Function(String) yaz) {
    _ulasmayan.clear();
    _ulasmayaniYaz = yaz;
    try {
      for (final e in (jsonDecode(kayit ?? '{}') as Map).entries) {
        final v = e.value as List;
        _ulasmayan['${e.key}'] = (
          v[0] as String,
          v[1] as String,
          DateTime.fromMillisecondsSinceEpoch(v[2] as int),
        );
      }
    } catch (_) {} // bozuk kayıt: boş say
  }

  static void _ulasmayanDegis(String oturum, (String, String)? mesaj) {
    if (mesaj == null && !_ulasmayan.containsKey(oturum)) return;
    final simdi = DateTime.now();
    mesaj == null
        ? _ulasmayan.remove(oturum)
        : _ulasmayan[oturum] = (mesaj.$1, mesaj.$2, simdi);
    _ulasmayan.removeWhere((_, x) => _eskidi(x.$3, simdi));
    _ulasmayaniYaz?.call(
      jsonEncode({
        for (final e in _ulasmayan.entries)
          e.key: [e.value.$1, e.value.$2, e.value.$3.millisecondsSinceEpoch],
      }),
    );
  }

  static bool _eskidi(DateTime an, DateTime simdi) =>
      simdi.difference(an).abs() > _ulasmayanOmru;

  /// Sohbete mesaj gönderir. Bağlantı o sırada koptuysa yeniden kurulmasını
  /// bekler ve kendiliğinden bir daha dener.
  Future<void> mesajGonder(Map<String, dynamic> m) async {
    final oturum = '${m['oturum']}';
    final icerik = sha1.convert(utf8.encode(jsonEncode(m))).toString();
    final eski = _ulasmayan[oturum];
    var yeniden =
        eski != null && eski.$1 == icerik && !_eskidi(eski.$3, DateTime.now());
    final kimlik = yeniden
        ? eski.$2
        : [
            for (var i = 0; i < 4; i++)
              _rastgele.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
          ].join();
    // Önce yazılır: uygulama yanıtı beklerken kapanabilir.
    _ulasmayanDegis(oturum, (icerik, kimlik));
    for (var deneme = 1; ; deneme++) {
      try {
        await iste('gonder', {
          ...m,
          'mesaj': kimlik,
          if (yeniden) 'yeniden': true,
        });
        _ulasmayanDegis(oturum, null);
        return;
      } on KopruHatasi catch (e) {
        if (!e.ulasmadi) {
          _ulasmayanDegis(oturum, null);
          rethrow;
        }
        _ulasmayanDegis(oturum, (icerik, kimlik));
        if (deneme >= 3 || !_mesajKimligi || !await _bagliOlunca()) rethrow;
        yeniden = true;
      }
    }
  }

  Future<bool> _bagliOlunca() async {
    final c = Completer<bool>();
    void bak() {
      if (c.isCompleted) return;
      if (durum.value == BaglantiDurumu.bagli) c.complete(true);
      if (_kapatildi) c.complete(false);
    }

    durum.addListener(bak);
    bak();
    try {
      return await c.future.timeout(
        const Duration(seconds: 45),
        onTimeout: () => false,
      );
    } finally {
      durum.removeListener(bak);
    }
  }

  /// Uygulama öne geldi: telefon uyurken kopmuş bağlantı hemen anlaşılsın
  /// (yoklamayı beklemeden). Yanıt gelmezse yeniden bağlanılır.
  Future<void> yokla() async {
    final kanal = _kanal;
    if (kanal == null) {
      if (!_kapatildi && durum.value == BaglantiDurumu.kapali) {
        _deneme = 0;
        await baglan();
      }
      return;
    }
    try {
      final yanit = _istek({'op': 'dil', 'dil': Dil.kod});
      while (true) {
        final bas = DateTime.now();
        try {
          await yanit.timeout(const Duration(seconds: 5));
          break;
        } on TimeoutException {
          // Yanıt, inmekte olan büyük bir verinin arkasında bekliyor
          // olabilir: veri geliyorsa bağlantı sağlamdır.
          if (!identical(kanal, _kanal)) return;
          if (sonHareket(kanal)?.isAfter(bas) != true) rethrow;
        }
      }
    } on TimeoutException {
      if (!identical(kanal, _kanal)) return;
      unawaited(kanal.sink.close());
      _deneme = 0;
      _koptu();
    } catch (_) {
      // hata yanıtı da yanıttır; koptuysa _koptu zaten çalıştı
    }
  }

  Future<void> kapat() async {
    _kapatildi = true;
    _tekrar?.cancel();
    await _kanal?.sink.close();
    durum.value = BaglantiDurumu.kapali;
  }
}
