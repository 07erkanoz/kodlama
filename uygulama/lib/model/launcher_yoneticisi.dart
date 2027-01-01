import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../arayuz/ajan_ayarlari.dart';
import '../arayuz/tema.dart';
import '../arayuz/ortak.dart' show kendiModelVar;
import '../dil/dil.dart';
import '../servis/bildirim.dart';
import '../servis/kopru_istemci.dart';
import 'bildirim_yoneticisi.dart';
import 'calisma.dart';
import 'sesli_konusma.dart';
import 'sohbet.dart';
import 'widget_akisi.dart';
import 'widget_yoneticisi.dart';
import 'yanki_secimi.dart';

/// LifeOS Launcher'daki Atölye sayfasını besler (Launcher.kt): durum, seçili
/// sohbetin akışı, sesli konuşma ve Yankı seçimleri. Sayfa görünmüyorken
/// hiçbir şey hesaplanmaz.
class LauncherYoneticisi {
  LauncherYoneticisi(this.c, this.bildirim, this.widgetlar) {
    if (!Bildirim.destekleniyor) return;
    _kanal.setMethodCallHandler(_cagri);
    c.addListener(_degisti);
    bildirim.onayDegisti.addListener(_degisti);
    unawaited(_hazir());
  }

  static const _kanal = MethodChannel('atolye/launcher');

  final Calisma c;
  final BildirimYoneticisi bildirim;
  final WidgetYoneticisi widgetlar;

  bool _dinleniyor = false;
  Timer? _zaman, _akisZamani, _sesZamani;
  late final _akis = WidgetAkisi(c, _akisDegisti, sayfa: true);
  String _akisAsamasi = '';
  SesliKonusma? _ses;
  Sohbet? _sesSohbeti;
  String? _sesHatasi;

  /// Bağlı köprüde Gemini anahtarı var mı (null: bilinmiyor).
  bool? _geminiAnahtari;
  KopruIstemci? _anahtarSorulan;

  Future<void> _hazir() async {
    try {
      await _dinle(await _kanal.invokeMethod<bool>('hazir') ?? false);
    } catch (_) {} // Android tarafı yok (denemeler)
  }

  Future<Object?> _cagri(MethodCall m) async {
    if (m.method == 'dinle') {
      await _dinle(m.arguments == true);
      return null;
    }
    if (m.method != 'komut') return null;
    try {
      final j = (jsonDecode(m.arguments as String) as Map)
          .cast<String, dynamic>();
      return await _komut(j) ?? '';
    } catch (e) {
      return '$e'.replaceFirst('Exception: ', '');
    }
  }

  Future<void> _dinle(bool v) async {
    if (v == _dinleniyor) return;
    _dinleniyor = v;
    if (!v) {
      _zaman?.cancel();
      _akisZamani?.cancel();
      _sesZamani?.cancel();
      _zaman = _akisZamani = _sesZamani = null;
      _akis.kapat();
      _akisAsamasi = '';
      _sesiIzle(null);
      return;
    }
    _anahtarSorulan = null; // Atölye'de değişmiş olabilir
    c.oneGeldi();
    _gonder();
    _sesiGonder();
  }

  void _ver(String ad, Object? icerik) {
    if (!_dinleniyor) return;
    unawaited(
      _kanal
          .invokeMethod<void>('ver', {'ad': ad, 'json': jsonEncode(icerik)})
          .catchError((_) {}),
    );
  }

  // --- durum ve akış

  void _degisti() {
    if (!_dinleniyor) return;
    _zaman ??= Timer(const Duration(milliseconds: 300), _gonder);
  }

  void _gonder() {
    _zaman?.cancel();
    _zaman = null;
    if (!_dinleniyor) return;
    final d = durum(c, bildirim.onaylar);
    _ver('durum', d); // akıştan önce: sayfa hangi sohbeti beklediğini bilsin
    _akis.izle({?d['secili'] as String?});
    _akisDegisti();
    unawaited(_anahtariSor());
    _ver('secenek', secenek(c, geminiAnahtari: _geminiAnahtari));
    _sesiIzle(_acikSes());
  }

  void _akisDegisti() {
    if (!_dinleniyor) return;
    // Başka sohbete geçildi ya da içeriği geldi: hemen.
    final asama = _akis.asama;
    if (asama != _akisAsamasi) {
      _akisAsamasi = asama;
      _akisiGonder();
      return;
    }
    // Yazı akarken olaylar çok sık gelir: saniyede en çok bir.
    _akisZamani ??= Timer(const Duration(seconds: 1), _akisiGonder);
  }

  void _akisiGonder() {
    _akisZamani?.cancel();
    _akisZamani = null;
    _ver('akis', _akisJson());
  }

  Map<String, dynamic> _akisJson() {
    final a = _akis.json(bildirim.onaylar);
    if (a.isEmpty) return {'oturum': null, 'satirlar': const <Object>[]};
    return {'oturum': a.keys.first, ...a.values.first as Map<String, dynamic>};
  }

  /// Sayfanın üstündeki her şey (denenebilsin diye ayrı).
  static Map<String, dynamic> durum(
    Calisma c,
    Map<String, List<Map<String, dynamic>>> onaylar,
  ) {
    final secili = c.ayarlar.launcherOturum;
    final o = WidgetYoneticisi.ozet(c, onaylar, secili: {?secili});
    final asil = {for (final x in c.oturumlar) x['id']: x};
    final oturumlar = [
      for (final x in (o['oturumlar'] as List).cast<Map<String, dynamic>>())
        {
          ...x,
          'model': ajanModelAdi(c, '${x['ajan']}', asil[x['id']]?['model']),
          'ne': x['onay'] == true
              ? tx('Onay bekliyor')
              : x['durum'] == 'calisiyor'
              ? tx('Çalışıyor')
              : _sonSoz(asil[x['id']]) ?? x['yer'] ?? '',
        },
    ];
    final var_ = oturumlar.any((x) => x['id'] == secili);
    return {
      'taze': true,
      'kurulum': c.ayarlar.kurulumBitti,
      'bagli': o['bagli'],
      'baglaniyor': c.baglanti == BaglantiDurumu.baglaniyor,
      'makine': {'id': c.etkinMakine, 'ad': c.makineAdi(c.etkinMakine)},
      'makineler': [
        for (final (id, ad) in c.makineListesi)
          {
            'id': id,
            'ad': ad,
            'bagli': id == c.etkinMakine
                ? o['bagli']
                : c.arkaMakineler[id]?.baglanti == BaglantiDurumu.bagli,
            'onaySayisi': id == c.etkinMakine
                ? o['onaySayisi']
                : c.arkaMakineler[id]?.onaySayisi ?? 0,
          },
      ],
      'calisan': o['calisan'],
      'onaySayisi': o['onaySayisi'],
      'secili': var_ ? secili : oturumlar.firstOrNull?['id'],
      'oturumlar': oturumlar,
      'kota': o['kota'],
      'hizli': [tx('Devam et'), tx('Testleri çalıştır'), tx('Özetle')],
    };
  }

  static String? _sonSoz(Map<String, dynamic>? o) {
    final m = WidgetAkisi.sade((o?['son_metin'] as String?) ?? '');
    return m.isEmpty ? null : m;
  }

  // --- Yankı: konuşan, işi yapan, model, efor

  /// Konuşana göre işi yapabilenler (kullanıcının onayladığı eşleşmeler).
  static List<String> isciler(Calisma c, String konusan) => [
    'claude',
    'codex',
    if (c.yetenek('isci_acp')) 'agy',
    if (konusan == 'gemini' && c.yetenek('isci_gemini')) 'gemini',
    if (kendiModelVar(c.ajanlar)) 'kendi',
  ];

  static Map<String, dynamic> secenek(Calisma c, {bool? geminiAnahtari}) {
    final konusan = c.sesKaynagi;
    final y = YankiSecimi.varsayilan(c.ayarlar);
    final isci = y.isci;
    final liste = {
      ...isciler(c, konusan),
      isci, // Atölye'de seçilen başka bir düzen de görünsün
    };
    final (model, effort) = _isciSecimi(y, isci);
    return {
      'konusan': konusan,
      'isci': isci,
      'model': model,
      'effort': effort,
      'geminiAnahtari': geminiAnahtari ?? true,
      'konusanlar': [
        {'id': 'codex', 'ad': 'Codex'},
        if (c.yetenek('gemini_ses')) {'id': 'gemini', 'ad': 'Gemini'},
      ],
      'isciler': [
        for (final i in liste)
          {
            'id': i,
            'ad': isciAdi(i),
            'renk': Tema.ajanRengi(i).toARGB32(),
            'modeller': [
              for (final m in _varsayilanBasta(_modeller(c, i)))
                {
                  'id': m['id'],
                  'ad': m['ad'],
                  'varsayilan': m['varsayilan'] == true,
                  'varsayilanEffort': m['varsayilan_effort'],
                  'effortlar': [
                    for (final e
                        in ((m['effortlar'] as List?) ?? const [])
                            .cast<String>())
                      {'id': e, 'ad': effortAdi(c, e)},
                  ],
                },
            ],
          },
      ],
    };
  }

  /// Sayfa, model seçilmemişse listenin ilkini gösterir (sözleşme).
  static List<Map<String, dynamic>> _varsayilanBasta(
    List<Map<String, dynamic>> l,
  ) => [
    ...l.where((m) => m['varsayilan'] == true),
    ...l.where((m) => m['varsayilan'] != true),
  ];

  static List<Map<String, dynamic>> _modeller(Calisma c, String ajan) {
    if (!c.modeller.containsKey(ajan) && c.baglanti == BaglantiDurumu.bagli) {
      unawaited(c.modelleriYukle(ajan));
    }
    return c.modeller[ajan] ?? const [];
  }

  /// Codex işi yaparken ses ajanının kendisidir: modeli ayrı alanda durur.
  static (String?, String?) _isciSecimi(YankiSecimi y, String isci) =>
      isci == 'codex'
      ? (y.ajanModel, y.ajanEffort)
      : isci == y.isci
      ? (y.claudeModel, y.claudeEffort)
      : (null, null);

  /// Değişen alanları seçime işler. Her ajanın son modeli ve eforu hatırlanır.
  static Future<YankiSecimi> yankiSec(Calisma c, Map<String, dynamic> j) async {
    final a = c.ayarlar;
    if (j['konusan'] case final String k) {
      if (k == 'gemini' && !c.yetenek('gemini_ses')) {
        throw Exception(tx('Bu makinedeki köprü Gemini sesini bilmiyor.'));
      }
      a.sesKaynagi = k;
    }
    final liste = isciler(c, c.sesKaynagi);
    var y = YankiSecimi.varsayilan(a);
    final eski = y.isci;
    var isci = (j['isci'] as String?) ?? eski;
    if (!liste.contains(isci)) isci = 'codex';
    if (isci != eski) {
      final (m, e) = a.yankiSonModel(isci);
      y = y.kopya(
        isci: isci,
        claudeModel: () => isci == 'codex' ? null : m,
        claudeEffort: () => isci == 'codex' ? null : e,
        // Eski köprü yazıyı yalnız Codex'e ya da Claude'a verebilir.
        yazili: c.yetenek('isci_gemini') || isci == 'claude' ? isci : 'codex',
        yaziliModel: () => null,
        yaziliEffort: () => null,
      );
    }
    if (j.containsKey('model') || j.containsKey('effort')) {
      String? bos(Object? v) => v is String && v.isNotEmpty ? v : null;
      var (m, e) = _isciSecimi(y, isci);
      if (j.containsKey('model')) {
        m = bos(j['model']);
        e = uygunEffort(c, isci, m, e);
      }
      if (j.containsKey('effort')) e = bos(j['effort']);
      y = isci == 'codex'
          ? y.kopya(ajanModel: () => m, ajanEffort: () => e)
          : y.kopya(claudeModel: () => m, claudeEffort: () => e);
      if (isci != 'codex') a.yankiSonModelYaz(isci, m, e);
    }
    y.kaydet(a);
    c.ayarDegisti();
    return y;
  }

  Future<void> _anahtariSor() async {
    if (c.baglanti != BaglantiDurumu.bagli ||
        identical(_anahtarSorulan, c.istemci) ||
        !c.yetenek('gemini_ses') ||
        !c.yetenek('kimlik_kanali')) {
      return;
    }
    _anahtarSorulan = c.istemci;
    try {
      final r = await c.istemci.iste('kimlik_durum');
      _geminiAnahtari =
          r['gemini'] == true ||
          ((r['anahtarlar'] as List?) ?? const []).contains('GEMINI_API_KEY');
      _degisti();
    } catch (_) {
      _anahtarSorulan = null;
    }
  }

  // --- sesli konuşma

  Sohbet? _acikSes() {
    final s = c.secili;
    if (s != null && s.ses.acik) return s;
    return _sesSohbeti?.ses.acik == true ? _sesSohbeti : null;
  }

  void _sesiIzle(Sohbet? s) {
    final yeni = s?.ses;
    if (identical(yeni, _ses)) return;
    _ses?.removeListener(_sesDegisti);
    _ses?.seviye.removeListener(_seviyeDegisti);
    _sesSohbeti?.removeListener(_sesDegisti);
    _ses = yeni;
    _sesSohbeti = s;
    yeni?.addListener(_sesDegisti);
    yeni?.seviye.addListener(_seviyeDegisti);
    s?.addListener(_sesDegisti);
    _sesDegisti();
  }

  void _seviyeDegisti() {
    if (!_dinleniyor) return;
    unawaited(
      _kanal
          .invokeMethod<void>('seviye', _ses?.seviye.value ?? 0.0)
          .catchError((_) {}),
    );
  }

  void _sesDegisti() {
    if (!_dinleniyor) return;
    // Söz hece hece uzar: saniyede en çok on kez.
    _sesZamani ??= Timer(const Duration(milliseconds: 100), () {
      _sesZamani = null;
      _sesiGonder();
    });
  }

  void _sesiGonder() {
    final s = _sesSohbeti;
    _ver('ses', s == null ? sesJson(null, hata: _sesHatasi) : sesJson(s));
  }

  static Map<String, dynamic> sesJson(Sohbet? s, {String? hata}) {
    final k = s?.ses;
    final is_ = s?.etkinlik;
    final satirlar = [...?k?.satirlar];
    final son = satirlar.length <= 6
        ? satirlar
        : satirlar.sublist(satirlar.length - 6);
    return {
      'durum': (k?.durum ?? SesDurumu.kapali).name,
      'sessiz': k?.sessiz ?? false,
      'hata': k?.hata ?? hata,
      'konusan': k?.gemini == true ? 'Gemini' : 'Codex',
      'isci': s == null ? '' : isciAdi(s.yanki ? s.isci : s.ajan),
      'is': is_ == null ? '' : _kucuk(is_.metin),
      'simge': k == null || !k.acik
          ? ''
          : konuSimgesi([
              if (is_ != null) '${is_.metin} ${is_.ayrinti ?? ''}',
              for (final x in son.reversed) x.metin,
            ]),
      'satirlar': [
        for (final x in son)
          if (x.metin.trim().isNotEmpty)
            {'ben': x.kullanici, 'm': x.metin.trim()},
      ],
    };
  }

  /// "Testleri çalıştırıyor" → "testleri çalıştırıyor" (ajanın adından sonra).
  static String _kucuk(String m) {
    if (m.isEmpty) return m;
    final ilk = switch (m[0]) {
      'I' when Dil.kod == 'tr' => 'ı',
      'İ' => 'i',
      final h => h.toLowerCase(),
    };
    return '$ilk${m.substring(1)}';
  }

  /// Kıvılcım animasyonunun çizeceği resim: metinlerin ilk eşleşeni; yoksa ''.
  static String konuSimgesi(List<String> metinler) {
    for (final m in metinler) {
      final k = m.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase();
      for (final (ad, kural) in _simgeler) {
        if (kural.hasMatch(k)) return ad;
      }
    }
    return '';
  }

  static RegExp _k(String s) => RegExp('(?<![a-zçğıöşü])(?:$s)');
  static final _simgeler = [
    ('hata', _k('hata|çök|başarısız|error|fail|crash|bug')),
    ('fatura', _k('fatura|makbuz|ödeme|ınvoice|invoice|receipt|payment')),
    (
      'takvim',
      _k('takvim|randevu|ajanda|toplantı|calendar|meeting|appointment'),
    ),
    ('saat', _k('saat|alarm|zamanla|hatırlat|clock|timer|remind')),
    ('hava', _k('hava|yağmur|sıcaklık|weather|rain|forecast')),
    ('mesaj', _k('mesaj|e-?posta|sohbete|message|mail')),
    ('telefon', _k('telefon|ekran|android|phone|screen')),
    ('ses', _k('müzik|şarkı|ses|music|song|audio')),
    ('resim', _k('resim|fotoğraf|görsel|simge|ıcon|icon|ımage|image|photo')),
    ('grafik', _k('grafik|rapor|istatistik|chart|graph|report')),
    ('tup', _k('test|dene')),
    ('web', _k('site|web|internet|tarayıcı|sayfa|browser|http')),
    ('ara', _k('ara(?:ma|r|yor|dı|ştır)?(?![a-zçğıöşü])|bul|search|find')),
    ('klasor', _k('klasör|proje|depo|folder|repo|project')),
    ('dosya', _k('dosya|belge|oku|file|document|read')),
    ('kod', _k('kod|derle|düzenle|komut|code|build|edit|command|commit')),
    ('tik', _k('bitti|tamam|hazır|done|finished|ready')),
  ];

  /// Sayfadan konuşma: Yankı seçimleriyle, son Asistan sohbetinde (yarım
  /// günden eskiyse yenisinde).
  Future<String?> _sesiBaslat() async {
    _sesHatasi = null;
    if (_acikSes() != null) return null;
    final engel = await _bagliOl();
    if (engel != null) return _sesOlmadi(engel);
    if (!c.yetenek('ses') || !c.yetenek('asistan')) {
      return _sesOlmadi(tx('Bu makinedeki köprü sesli konuşmayı bilmiyor.'));
    }
    try {
      final s = await _sesSohbetiniAc();
      if (s == null) return _sesOlmadi(tx('Sesli konuşma açılamadı.'));
      if (!s.calisiyor) {
        await s.yankiDegistir(YankiSecimi.varsayilan(c.ayarlar));
      }
      _sesiIzle(s);
      await c.sesiBaslat(s);
      if (s.ses.acik) return null;
      return _sesOlmadi(s.ses.hata ?? tx('Sesli konuşma açılamadı.'));
    } catch (e) {
      return _sesOlmadi('$e'.replaceFirst('Exception: ', ''));
    }
  }

  Future<Sohbet?> _sesSohbetiniAc() async {
    final s = c.secili;
    if (s != null && s.asistan) return s;
    final sinir =
        DateTime.now().millisecondsSinceEpoch / 1000 -
        12 * Duration.secondsPerHour;
    num zaman(Map o) => (o['guncelleme'] as num?) ?? 0;
    final eskiler = [
      for (final o in c.oturumlar)
        if (o['asistan'] == true && zaman(o) > sinir) o,
    ]..sort((a, b) => zaman(b).compareTo(zaman(a)));
    if (eskiler.isEmpty) {
      await c.asistanAc();
    } else {
      await c.sec(eskiler.first);
    }
    return c.secili;
  }

  /// Konuşma açılamadı: mikrofonu tutan servis de eski hâline dönsün.
  String _sesOlmadi(String neden) {
    _sesHatasi = neden;
    Timer(const Duration(milliseconds: 200), bildirim.servisiYenile);
    _sesiGonder();
    return neden;
  }

  // --- komutlar

  /// Motor yeni açıldıysa köprüye bağlanmasını bekler; olmazsa nedeni.
  Future<String?> _bagliOl() async {
    for (var i = 0; i < 60 && c.baglanti != BaglantiDurumu.bagli; i++) {
      if (i > 8 && c.baglanti == BaglantiDurumu.kapali) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return c.baglanti == BaglantiDurumu.bagli
        ? null
        : tx('Köprüye bağlı değil');
  }

  /// Olduysa null, olmadıysa kullanıcıya gösterilecek neden.
  Future<String?> _komut(Map<String, dynamic> j) async {
    final oturum = j['oturum'] as String? ?? '';
    switch (j['ad']) {
      case 'sec':
        c.ayarlar.launcherOturum = oturum;
        _gonder();
      case 'gonder':
        final metin = (j['metin'] as String? ?? '').trim();
        if (metin.isEmpty) return null;
        return await _bagliOl() ?? await widgetlar.komutGonder(oturum, metin);
      case 'durdur':
        return widgetlar.komutGonder(oturum, null);
      case 'onay':
        final engel = await _bagliOl();
        if (engel != null) return engel;
        await c.onayVer(oturum, '${j['rid']}', '${j['karar']}');
      case 'makine':
        final id = '${j['id']}';
        await _acikSes()?.ses.bitir();
        await c.profilSec(id == 'yerel' ? null : id);
      case 'baglan':
        await c.yenidenBaglan();
      case 'yenile':
        final engel = await _bagliOl();
        if (engel != null) return engel;
        await c.yenile();
        unawaited(c.kotaYenile());
      case 'ses':
        return _sesiBaslat();
      case 'sesBitir':
        await _acikSes()?.ses.bitir();
      case 'sesSustur':
        _acikSes()?.ses.sessizeAl();
      case 'yanki':
        final y = await yankiSec(c, j);
        // Açık konuşmada da hemen geçerli olsun.
        final s = _acikSes();
        if (s != null && s.yanki && !s.calisiyor) await s.yankiDegistir(y);
        _gonder();
      default:
        return tx('Bilinmeyen komut');
    }
    return null;
  }
}
