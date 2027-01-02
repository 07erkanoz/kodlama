import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../dil/dil.dart';
import 'calisma.dart';
import 'sohbet.dart';
import 'widget_akisi.dart';
import 'yol.dart';

enum IsHali { calisiyor, dusunuyor, bekliyor, hata, bitti }

/// Bir ajanın yürüttüğü iş: bir sohbet, onun açtığı yan oturum ya da alt ajan.
@immutable
class AjanIsi {
  const AjanIsi({
    required this.kimlik,
    required this.ajan,
    required this.baslik,
    required this.proje,
    required this.hal,
    this.makine = '',
    this.makineAdi = '',
    this.ne = '',
    this.eylem = '',
    this.dosya,
    this.adim = 0,
    this.model,
    this.plan,
    this.ana,
    this.basi,
    this.bitti,
    this.ozet,
    this.onaylar = const [],
    this.alt = false,
  });

  /// Bütün makinelerde tek: "makine/oturum" ya da "makine/oturum/alt ajan".
  final String kimlik;
  final String makine, makineAdi;
  final String ajan, baslik, proje;
  final IsHali hal;

  /// Şu an ne yaptığı, tek satır.
  final String ne;

  /// Son adımın türü (oku, yaz, ara, komut, web, plan…) ve dosyası.
  final String eylem;
  final String? dosya;

  /// Bu işte şimdiye kadar atılan adım sayısı.
  final int adim;
  final String? model;

  /// Ajanın kendi iş listesi: (biten, toplam).
  final (int, int)? plan;

  /// İşi veren sohbetin kimliği.
  final String? ana;
  final DateTime? basi, bitti;

  /// Köprüdeki oturum özeti (alt ajanda yok).
  final Map<String, dynamic>? ozet;
  final List<Map<String, dynamic>> onaylar;

  /// Claude'un kendi içindeki alt ajanı: ayrı sohbeti yoktur.
  final bool alt;

  bool get suruyor => hal == IsHali.calisiyor || hal == IsHali.dusunuyor;
  String? get oturum => ozet?['id'] as String?;

  /// Renkler ve yerler buna göre seçilir: aynı proje bir arada.
  String get projeKimligi => '$makine/$proje';
}

/// Yöneten ajanla işi alan arasında geçen son söz.
@immutable
class IsSozu {
  const IsSozu(this.kimden, this.kime, this.metin, this.an);
  final String kimden, kime, metin;
  final DateTime an;
}

/// Bir andaki bütün işler; sahneler ve iş panosu yalnız bunu görür.
@immutable
class IsTablosu {
  const IsTablosu(this.isler, {this.soz});
  final List<AjanIsi> isler;
  final IsSozu? soz;

  static const bos = IsTablosu([]);

  AjanIsi? is_(String? kimlik) =>
      isler.where((x) => x.kimlik == kimlik).firstOrNull;

  /// Başka ajanlara iş veren sohbet; birden çoksa en çok işi olan.
  AjanIsi? get sef {
    final sayi = <String, int>{};
    for (final x in isler) {
      if (x.ana != null) sayi[x.ana!] = (sayi[x.ana!] ?? 0) + 1;
    }
    AjanIsi? s;
    for (final x in isler) {
      final n = sayi[x.kimlik] ?? 0;
      if (n > 0 && (s == null || n > sayi[s.kimlik]!)) s = x;
    }
    return s;
  }

  /// Yalnız bir sohbet ve ona bağlı işler.
  IsTablosu yalniz(String kimlik) => IsTablosu([
    for (final x in isler)
      if (x.kimlik == kimlik || x.ana == kimlik) x,
  ], soz: soz?.kimden == kimlik || soz?.kime == kimlik ? soz : null);
}

/// Bütün makinelerdeki işleri köprü olaylarından canlı toplar.
class IsDurumu extends ChangeNotifier {
  IsDurumu(this.c, {this.sabit}) {
    _abone = c.olaylar.listen((e) => olay(c.etkinMakine, e));
    _arkaAbone = c.arkaOlaylar.listen(
      (e) => olay(e['makine'] as String? ?? '', e),
    );
    c.addListener(_degisti);
    _onaylariAl();
    _kur();
  }

  final Calisma c;

  /// Boştayken de gösterilecek sohbet (ekran onun içinden açıldıysa).
  final Sohbet? sabit;

  late final StreamSubscription _abone, _arkaAbone;
  Timer? _bekle, _dolum;
  final _iz = <String, _Iz>{};
  final _onaylar = <String, List<Map<String, dynamic>>>{};
  IsSozu? _soz;
  IsTablosu tablo = IsTablosu.bos;

  /// Biten iş bu kadar süre daha görünür (yöneteni sürüyorsa hep).
  static const bittiSuresi = Duration(minutes: 10);

  String get sabitKimlik => '${c.etkinMakine}/${sabit?.id}';

  void _onaylariAl() {
    for (final o in c.istemci.acikOnaylar ?? const <Map<String, dynamic>>[]) {
      if (o['oturum'] is String) {
        _onayEkle('${c.etkinMakine}/${o['oturum']}', o);
      }
    }
    // Yalnız son tur: önceki turların adımları bu işin değildir.
    final ogeler = sabit?.ogeler ?? const <Oge>[];
    final son = ogeler.lastIndexWhere((o) => o is KullaniciOge);
    if (sabit?.calisiyor ?? false) {
      (_iz[sabitKimlik] ??= _Iz()).calisiyor = true;
    }
    for (final o in ogeler.skip(son + 1)) {
      if (o is OnayOge && !o.kapandi) {
        _onayEkle(sabitKimlik, {
          'oturum': sabit!.id,
          'rid': o.rid,
          'arac': o.arac,
          'ozet': o.ozet,
        });
      }
      if (o is AracOge) _arac(_iz[sabitKimlik] ??= _Iz(), o);
    }
  }

  void _onayEkle(String k, Map<String, dynamic> e) {
    final l = _onaylar[k] ??= [];
    if (!l.any((x) => x['rid'] == e['rid'])) l.add(e);
  }

  @visibleForTesting
  void olay(String makine, Map<String, dynamic> e) {
    final ev = e['ev'];
    if (ev == 'onaylar_esitle') {
      _onaylar.removeWhere((k, _) => k.startsWith('$makine/'));
      for (final o in (e['onaylar'] as List? ?? const []).whereType<Map>()) {
        _onayEkle('$makine/${o['oturum']}', o.cast<String, dynamic>());
      }
      return _degisti();
    }
    final oid = e['oturum'];
    if (oid is! String) return;
    final k = '$makine/$oid', iz = _iz[k] ??= _Iz();
    switch (ev) {
      case 'durum':
        if (e['durum'] == 'calisiyor') {
          if (!iz.calisiyor) {
            iz
              ..basi = DateTime.now()
              ..ne = ''
              ..adim = 0
              ..eylem = ''
              ..sonMetin = ''
              ..plan = null
              ..dosya = null
              ..hata = null
              ..bitti = null;
          }
          iz.calisiyor = true;
        } else {
          iz.calisiyor = false;
        }
      case 'dusunce_parca' || 'dusunce':
        if (iz.dusunuyor) return;
        iz.dusunuyor = true;
      case 'parca' || 'metin':
        if (ev == 'metin' && e['metin'] is String) {
          iz.sonMetin = _tekSatir(e['metin'] as String);
        }
        final yeni = tx('Yanıtını yazıyor');
        if (!iz.dusunuyor && iz.ne == yeni) return;
        iz
          ..dusunuyor = false
          ..ne = yeni;
      case 'arac' when e['alt'] == null:
        final g = e['girdi'];
        final o = AracOge(
          '${e['aid'] ?? ''}',
          '${e['ad'] ?? ''}',
          '${e['ozet'] ?? ''}',
          g is String ? g : jsonEncode(g ?? const {}),
        );
        iz
          ..dusunuyor = false
          ..calisiyor = true
          ..bitti = null;
        _arac(iz, o);
        if (o.ad.endsWith('oturuma_yaz')) _yazdi(k, makine, o);
      case 'onay' when e['rid'] != null:
        _onayEkle(k, e);
      case 'onay_kapandi':
        _onaylar[k]?.removeWhere((x) => x['rid'] == e['rid']);
      case 'bitti':
        _onaylar.remove(k);
        iz
          ..calisiyor = false
          ..dusunuyor = false
          ..hata = e['hata'] as String?
          ..bitti = DateTime.now();
        final is_ = tablo.is_(k);
        if (is_?.ana != null && e['hata'] == null) {
          // Tur baştan izlendiyse köprünün özetindeki metin eski turundur.
          final son = iz.sonMetin.isNotEmpty || iz.basi != null
              ? iz.sonMetin
              : (is_!.ozet?['son_metin'] as String?) ?? '';
          final m = _tekSatir(son);
          _soz = IsSozu(
            k,
            is_!.ana!,
            m.isEmpty ? tx('Bitti') : m,
            DateTime.now(),
          );
        }
      default:
        return;
    }
    _degisti();
  }

  static String _tekSatir(String m) {
    final t = WidgetAkisi.sade(m);
    return t.length > 160 ? '${t.substring(0, 159)}…' : t;
  }

  void _yazdi(String k, String makine, AracOge o) {
    final g = _json(o.girdi);
    final kime = _hedef(makine, '${g['oturum'] ?? g['id'] ?? ''}');
    if (kime != null) {
      _soz = IsSozu(
        k,
        kime,
        _tekSatir('${g['mesaj'] ?? g['metin'] ?? ''}'),
        DateTime.now(),
      );
    }
  }

  String? _hedef(String makine, String id) =>
      _oturumBul(tablo.isler, makine, id)?.kimlik;

  /// "oturum" aynı makinede, "oturum@makine" ötekilerde aranır: iki makinede
  /// aynı kimlik varsa iş yanlış yönetene bağlanmasın.
  static AjanIsi? _oturumBul(List<AjanIsi> l, String makine, String? id) {
    if (id == null || id.isEmpty) return null;
    final p = id.split('@'), uzak = p.length > 1;
    final ayni = l.where((x) => x.oturum == p[0]);
    return ayni.where((x) => (x.makine != makine) == uzak).firstOrNull ??
        ayni.firstOrNull;
  }

  static Map<String, dynamic> _json(String g) {
    try {
      return (jsonDecode(g) as Map).cast<String, dynamic>();
    } catch (_) {
      return const {};
    }
  }

  void _arac(_Iz iz, AracOge o) {
    final (tur, m) = WidgetAkisi.aracOzeti(o);
    iz
      ..eylem = tur
      ..adim += 1;
    if (tur == 'oku' || tur == 'yaz') iz.dosya = m;
    iz.ne = switch (tur) {
      'oku' => tx('{ad} okuyor', {'ad': m}),
      'yaz' => tx('{ad} düzenliyor', {'ad': m}),
      'ara' => tx('Arıyor: {ad}', {'ad': m}),
      'web' => tx('Webde: {ad}', {'ad': m}),
      _ => m,
    };
    if (o.ad == 'TodoWrite') {
      final l = (_json(o.girdi)['todos'] as List? ?? const []).whereType<Map>();
      if (l.isNotEmpty) {
        iz.plan = (l.where((x) => x['status'] == 'completed').length, l.length);
      }
    }
  }

  /// Olaylar çok sık gelir: tablo saniyede en çok on kez kurulur.
  void _degisti() => _bekle ??= Timer(const Duration(milliseconds: 100), () {
    _bekle = null;
    _kur();
    notifyListeners();
  });

  void _kur() {
    final l = <AjanIsi>[];
    final simdi = DateTime.now();
    void ekle(
      String makine,
      List<Map<String, dynamic>> oturumlar,
      List<Map<String, dynamic>> Function(String oid) onaylari,
    ) {
      final ad = c.makineAdi(makine);
      for (final o in oturumlar) {
        final oid = o['id'] as String, k = '$makine/$oid';
        final iz = _iz[k], onay = onaylari(oid);
        final calisiyor = o['durum'] == 'calisiyor';
        // Özet bitişten önce gelebilir: iş arada panodan kaybolmasın.
        if (iz != null && iz.calisiyor && !calisiyor) iz.bitti ??= simdi;
        final hal = onay.isNotEmpty
            ? IsHali.bekliyor
            : calisiyor
            ? (iz?.dusunuyor ?? false ? IsHali.dusunuyor : IsHali.calisiyor)
            : iz?.hata != null
            ? IsHali.hata
            : IsHali.bitti;
        final son = (o['son_metin'] as String? ?? '').trim();
        final ne = switch (hal) {
          IsHali.bekliyor => tx('İzin bekliyor'),
          IsHali.dusunuyor => tx('Düşünüyor'),
          IsHali.calisiyor =>
            iz == null || iz.ne.isEmpty ? tx('Çalışıyor') : iz.ne,
          IsHali.hata => iz!.hata!,
          IsHali.bitti => son.isEmpty ? tx('Bitti') : son,
        };
        // Yöneten başka makinedeyse "oturum@makine".
        final ana = o['ana_oturum'] as String?;
        final baslik = (o['baslik'] as String? ?? '').trim();
        l.add(
          AjanIsi(
            kimlik: k,
            makine: makine,
            makineAdi: ad,
            ajan: o['ajan'] as String? ?? 'claude',
            baslik: baslik.isEmpty ? tx('Oturum') : baslik,
            proje: o['asistan'] == true
                ? tx('Asistan')
                : ((o['uzak_klasor'] ?? o['cwd']) as String? ?? '').yolAdi,
            hal: hal,
            ne: ne,
            model: o['model'] as String?,
            plan: iz?.plan,
            eylem: iz?.eylem ?? '',
            dosya: iz?.dosya,
            adim: iz?.adim ?? 0,
            ana: ana,
            basi: calisiyor ? iz?.basi : null,
            bitti: iz?.bitti,
            ozet: o,
            onaylar: onay,
          ),
        );
        if (!calisiyor) continue;
        for (final a in (o['alt_ajanlar'] as List? ?? const [])) {
          if (a is! Map) continue;
          l.add(
            AjanIsi(
              kimlik: '$k/${a['aid']}',
              makine: makine,
              makineAdi: ad,
              ajan: o['ajan'] as String? ?? 'claude',
              baslik: '${a['aciklama'] ?? tx('Alt ajan')}',
              proje: l.last.proje,
              hal: IsHali.calisiyor,
              ne: '${a['son_arac'] ?? tx('Çalışıyor')}',
              ana: k,
              alt: true,
            ),
          );
        }
      }
    }

    ekle(
      c.etkinMakine,
      c.oturumlar,
      (oid) => _onaylar['${c.etkinMakine}/$oid'] ?? const [],
    );
    for (final m in c.arkaMakineler.values) {
      ekle(m.id, m.oturumlar, (oid) => m.onaylar[oid] ?? const []);
    }

    // Yönetenin kısa kimliği tablodakine çevrilir (başka makinede olabilir).
    final analari = {
      for (final x in l)
        if (!x.alt) x.kimlik: _oturumBul(l, x.makine, x.ana)?.kimlik,
    };
    String? anasi(AjanIsi x) => x.alt ? x.ana : analari[x.kimlik];
    final suren = {
      for (final x in l)
        if (x.suruyor || x.hal == IsHali.bekliyor) x.kimlik,
    };
    final analar = {
      for (final x in l)
        if (suren.contains(x.kimlik)) ?anasi(x),
    };
    bool goster(AjanIsi x) {
      if (suren.contains(x.kimlik) || analar.contains(x.kimlik)) return true;
      if (sabit != null && x.kimlik == sabitKimlik) return true;
      final b = _iz[x.kimlik]?.bitti;
      if (b == null) return false;
      return suren.contains(anasi(x)) || simdi.difference(b) < bittiSuresi;
    }

    tablo = IsTablosu([
      for (final x in l)
        if (goster(x))
          x.ana == anasi(x)
              ? x
              : AjanIsi(
                  kimlik: x.kimlik,
                  makine: x.makine,
                  makineAdi: x.makineAdi,
                  ajan: x.ajan,
                  baslik: x.baslik,
                  proje: x.proje,
                  hal: x.hal,
                  ne: x.ne,
                  model: x.model,
                  plan: x.plan,
                  eylem: x.eylem,
                  dosya: x.dosya,
                  adim: x.adim,
                  ana: anasi(x),
                  basi: x.basi,
                  bitti: x.bitti,
                  ozet: x.ozet,
                  onaylar: x.onaylar,
                ),
    ], soz: _soz);

    // Süresi dolan biten iş, yeni olay gelmese de ekrandan kalkar.
    final kalan = {for (final x in tablo.isler) x.kimlik};
    _iz.removeWhere((k, v) {
      final b = v.bitti;
      if (kalan.contains(k)) return false;
      return b == null ? !v.calisiyor : simdi.difference(b) >= bittiSuresi;
    });
    Duration? sonra;
    for (final e in _iz.entries) {
      final b = e.value.bitti;
      if (b == null || !kalan.contains(e.key)) continue;
      final s = bittiSuresi - simdi.difference(b);
      if (s > Duration.zero && (sonra == null || s < sonra)) sonra = s;
    }
    _dolum?.cancel();
    _dolum = sonra == null
        ? null
        : Timer(sonra + const Duration(seconds: 1), _degisti);
  }

  @override
  void dispose() {
    _bekle?.cancel();
    _dolum?.cancel();
    c.removeListener(_degisti);
    unawaited(_abone.cancel());
    unawaited(_arkaAbone.cancel());
    super.dispose();
  }
}

/// Bir sohbetin canlı olaylarından akılda tutulanlar.
class _Iz {
  bool calisiyor = false, dusunuyor = false;
  String ne = '', sonMetin = '', eylem = '';
  String? dosya;
  int adim = 0;
  String? hata;
  (int, int)? plan;
  DateTime? basi, bitti;
}
