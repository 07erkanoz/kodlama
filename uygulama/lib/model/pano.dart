import 'dart:async';

import 'package:flutter/foundation.dart';

import '../dil/dil.dart';
import 'calisma.dart';
import 'is_durumu.dart';
import 'yol.dart';

/// Panodaki iş hangi sütunda.
enum PanoHali { yapilacak, calisiyor, bitti }

/// Panodaki tek iş: köprüde duran kart ve/ya onu yürüten sohbet.
@immutable
class PanoIsi {
  const PanoIsi({
    required this.makine,
    required this.makineAdi,
    required this.hal,
    this.kart,
    this.is_,
    this.sira,
    this.veren,
    this.altSayisi = 0,
  });

  final String makine, makineAdi;
  final PanoHali hal;

  /// Köprüdeki görev; panoya yazılmadan açılmış sohbette yok.
  final Map<String, dynamic>? kart;

  /// Canlı sohbet; iş başlamadıysa ya da çoktan bittiyse yok.
  final AjanIsi? is_;

  /// "Sırayla yap" sırasındaki yeri (1'den).
  final int? sira;

  /// Bu işi veren sohbetin başlığı.
  final String? veren;

  /// Süren alt ajanlar.
  final int altSayisi;

  String get kimlik => kart != null ? '$makine#${kart!['id']}' : is_!.kimlik;
  String? get id => kart?['id'] as String?;
  String? get oturum => kart?['oturum'] as String? ?? is_?.oturum;

  /// Sırada ya da başlatılmak üzere.
  bool get bekliyor => kart?['durum'] == 'bekliyor';
  bool get hata =>
      hal == PanoHali.bitti &&
      (kart != null ? kart!['durum'] == 'hata' : is_!.hal == IsHali.hata);
  bool get izin => is_?.hal == IsHali.bekliyor;
  bool get oncelikli => kart?['oncelik'] == true;

  String get ajan =>
      (is_?.ajan ?? kart?['calisan_ajan'] ?? kart?['ajan'] ?? 'claude')
          as String;

  String get metin => kart?['metin'] as String? ?? '';

  String get baslik {
    final b = (kart?['baslik'] as String? ?? '').trim();
    if (b.isNotEmpty) return b;
    if (kart == null) return is_!.baslik;
    return metin
        .split('\n')
        .firstWhere((x) => x.trim().isNotEmpty, orElse: () => '')
        .trim();
  }

  /// Başlıkta olmayan ayrıntı, tek paragraf; yoksa null.
  String? get ayrinti {
    if (kart == null) return null;
    final b = baslik;
    var m = metin.trim();
    if (m.startsWith(b)) m = m.substring(b.length);
    m = m.replaceAll(RegExp(r'\s+'), ' ').trim();
    return m.isEmpty ? null : m;
  }

  String get proje => kart != null ? kartProjesi(kart!) : is_!.proje;

  static String kartProjesi(Map<String, dynamic> g) {
    final y = ((g['sunucu'] != null ? g['uzak_klasor'] : g['cwd']) as String?)
        ?.yolAdi;
    return y == null || y.isEmpty || y == '~'
        ? (g['sunucu'] as String? ?? '')
        : y;
  }

  /// Süren işte ne zamandır, bitende ne zaman.
  DateTime? get zaman => switch (hal) {
    PanoHali.yapilacak => null,
    PanoHali.calisiyor => is_?.basi ?? _an(kart?['baslama']),
    PanoHali.bitti => is_?.bitti ?? _an(kart?['bitis']),
  };

  static DateTime? _an(Object? s) =>
      s is num ? DateTime.fromMillisecondsSinceEpoch((s * 1000).round()) : null;
}

/// Yeni işin gideceği yer: bir makinedeki proje.
@immutable
class PanoHedefi {
  const PanoHedefi({
    required this.makine,
    required this.ad,
    this.cwd,
    this.sunucu,
    this.uzakKlasor,
    this.ajan,
  });
  final String makine, ad;
  final String? cwd, sunucu, uzakKlasor;

  /// Projenin son sohbetindeki ajan.
  final String? ajan;

  String get anahtar => '$makine|${sunucu ?? ''}|${uzakKlasor ?? cwd ?? ''}';

  Map<String, dynamic> get alanlar => {
    'cwd': sunucu == null ? cwd : null,
    'sunucu': sunucu,
    'uzak_klasor': sunucu == null ? null : uzakKlasor,
  };
}

/// Bütün makinelerin iş panosu: kartlar köprülerden, süren işler canlı
/// olaylardan gelir.
class PanoDurumu extends ChangeNotifier {
  PanoDurumu(this.c, this.isler) {
    _aboneler = [
      c.olaylar.listen((e) => _olay(c.etkinMakine, e)),
      c.arkaOlaylar.listen((e) => _olay(e['makine'] as String? ?? '', e)),
    ];
    c.addListener(_baglantilar);
    isler.addListener(_kur);
    _baglantilar();
    _kur();
    // "8 dk" gibi süreler kendiliğinden ilerlesin.
    _saat = Timer.periodic(const Duration(seconds: 30), (_) => _kur());
  }

  final Calisma c;
  final IsDurumu isler;
  late final List<StreamSubscription> _aboneler;
  late final Timer _saat;
  final _kuyruklar = <String, Map<String, dynamic>>{};
  final _okunan = <String>{};
  bool _kapandi = false;

  List<PanoIsi> hepsi = const [];
  List<PanoHedefi> hedefler = const [];

  /// Kartları okunamayan makinenin hatası.
  String? hata;

  bool get yuklendi => _okunan.every(_kuyruklar.containsKey);

  /// Sıra duraklatılmış mı.
  bool get duraklatildi => _kuyruklar.values.any((k) => k['duraklat'] == true);

  /// Aynı anda en çok kaç iş.
  int get paralel => _kuyruklar.values.fold(
    1,
    (n, k) => (k['paralel'] as int? ?? 1) > n ? k['paralel'] as int : n,
  );

  void _olay(String makine, Map<String, dynamic> e) {
    // Eski köprünün kuyruğu panoda gösterilmez: kart işlemlerini bilmez.
    if (e['ev'] == 'kuyruk' &&
        e['kuyruk'] is Map &&
        c.panoMakineleri.contains(makine)) {
      _kuyruklar[makine] = (e['kuyruk'] as Map).cast<String, dynamic>();
      _kur();
    }
  }

  /// Yeni bağlanan makinenin kartları okunur; kopanınki son hâliyle durur.
  void _baglantilar() {
    final bagli = {...c.panoMakineleri};
    _okunan.removeWhere((m) => !bagli.contains(m));
    final bilinen = {for (final m in c.makineListesi) m.$1, c.etkinMakine};
    _kuyruklar.removeWhere((m, _) => !bilinen.contains(m));
    for (final m in bagli) {
      if (_okunan.add(m)) unawaited(_oku(m));
    }
    _kur();
  }

  Future<void> _oku(String makine) async {
    try {
      final k = await c.panoIste(makine, 'kuyruk_listesi');
      hata = null;
      _koy(makine, k);
    } catch (e) {
      _okunan.remove(makine);
      hata = '$e';
      if (!_kapandi) notifyListeners();
    }
  }

  void _koy(String makine, Map<String, dynamic> k) {
    if (_kapandi) return;
    _kuyruklar[makine] = k;
    _kur();
  }

  Future<void> iste(
    String makine,
    String op, [
    Map<String, dynamic> p = const {},
  ]) async => _koy(makine, await c.panoIste(makine, op, p));

  /// Bağlı bütün makinelere.
  Future<void> hepsineIste(
    String op, [
    Map<String, dynamic> Function(String makine)? p,
  ]) async {
    for (final m in c.panoMakineleri) {
      await iste(m, op, p?.call(m) ?? const {});
    }
  }

  List<Map<String, dynamic>> _gorevler(String makine) =>
      ((_kuyruklar[makine]?['gorevler'] as List?) ?? const [])
          .whereType<Map>()
          .map((g) => g.cast<String, dynamic>())
          .toList();

  void _kur() {
    if (_kapandi) return;
    final canli = {for (final x in isler.tablo.isler) x.kimlik: x};
    final altlar = <String, int>{}, baglanan = <String>{};
    // Yönetenin kendisi dursa da verdiği işler sürüyorsa iş bitmiş değildir.
    final sureninAnasi = <String>{};
    for (final x in canli.values) {
      if (x.ana == null || !(x.suruyor || x.hal == IsHali.bekliyor)) continue;
      sureninAnasi.add(x.ana!);
      if (x.alt) altlar[x.ana!] = (altlar[x.ana!] ?? 0) + 1;
    }
    bool surer(AjanIsi x) =>
        x.suruyor ||
        x.hal == IsHali.bekliyor ||
        sureninAnasi.contains(x.kimlik);

    final l = <PanoIsi>[];
    for (final makine in _kuyruklar.keys) {
      final gorevler = _gorevler(makine);
      final sirada = [
        for (final g in gorevler)
          if (g['durum'] == 'bekliyor') g,
      ];
      final sirali = [
        ...sirada.where((g) => g['oncelik'] == true),
        ...sirada.where((g) => g['oncelik'] != true),
      ];
      for (final g in gorevler) {
        final x = canli['$makine/${g['oturum']}'];
        final suruyor = g['durum'] == 'calisiyor' || (x != null && surer(x));
        // Aynı sohbet birkaç kartı üstüne almış olabilir: yalnız süreni canlıdır.
        final canliKart =
            suruyor && x != null && g['alindi'] != true ||
            g['durum'] == 'calisiyor';
        if (x != null && canliKart) baglanan.add(x.kimlik);
        if (x != null && g['alindi'] != true) baglanan.add(x.kimlik);
        final hal = switch (g['durum']) {
          'yapilacak' || 'bekliyor' => PanoHali.yapilacak,
          _ => canliKart ? PanoHali.calisiyor : PanoHali.bitti,
        };
        l.add(
          PanoIsi(
            makine: makine,
            makineAdi: c.makineAdi(makine),
            hal: hal,
            kart: g,
            is_: hal == PanoHali.calisiyor ? x : null,
            sira: g['durum'] == 'bekliyor' ? sirali.indexOf(g) + 1 : null,
            altSayisi: altlar[x?.kimlik] ?? 0,
          ),
        );
      }
    }
    for (final x in canli.values) {
      if (x.alt || baglanan.contains(x.kimlik)) continue;
      l.add(
        PanoIsi(
          makine: x.makine,
          makineAdi: x.makineAdi,
          hal: surer(x) ? PanoHali.calisiyor : PanoHali.bitti,
          is_: x,
          veren: canli[x.ana]?.baslik,
          altSayisi: altlar[x.kimlik] ?? 0,
        ),
      );
    }
    hepsi = l;
    _hedefleriKur();
    notifyListeners();
  }

  void _hedefleriKur() {
    final l = <String, PanoHedefi>{};
    void ekle(PanoHedefi h) {
      if (h.ad.isNotEmpty) l.putIfAbsent(h.anahtar, () => h);
    }

    final makineler = c.panoMakineleri;
    // En son çalışılan proje üstte.
    final son =
        [
          for (final m in makineler)
            for (final o in c.makineOturumlari(m))
              if (o['asistan'] != true &&
                  o['yanki'] != true &&
                  o['ana_oturum'] == null &&
                  o['istemci'] == null)
                (m, o),
        ]..sort(
          (a, b) => ((b.$2['guncelleme'] as num?) ?? 0).compareTo(
            (a.$2['guncelleme'] as num?) ?? 0,
          ),
        );
    for (final (m, o) in son) {
      ekle(
        PanoHedefi(
          makine: m,
          ad: PanoIsi.kartProjesi(o),
          cwd: o['cwd'] as String?,
          sunucu: o['sunucu'] as String?,
          uzakKlasor: o['uzak_klasor'] as String?,
          ajan: o['ajan'] as String?,
        ),
      );
    }
    if (makineler.contains(c.etkinMakine)) {
      for (final p in c.projeler) {
        ekle(
          PanoHedefi(
            makine: c.etkinMakine,
            ad: '${p['ad'] ?? ''}',
            cwd: p['yol'] as String?,
          ),
        );
      }
      if (c.kok != null) {
        ekle(
          PanoHedefi(
            makine: c.etkinMakine,
            ad: tx('Projeler klasörü'),
            cwd: c.kok,
          ),
        );
      }
    }
    hedefler = l.values.toList();
  }

  @override
  void dispose() {
    _kapandi = true;
    _saat.cancel();
    c.removeListener(_baglantilar);
    isler.removeListener(_kur);
    for (final a in _aboneler) {
      unawaited(a.cancel());
    }
    super.dispose();
  }
}

/// "8 dk", "2 sa": ne kadar sürdüğü.
String gecenSure(DateTime z) {
  final f = DateTime.now().difference(z);
  if (f.inMinutes < 1) return tx('yeni başladı');
  if (f.inHours < 1) return tx('{n} dk', {'n': f.inMinutes});
  return f.inDays < 1
      ? tx('{n} sa', {'n': f.inHours})
      : tx('{n} gün', {'n': f.inDays});
}

/// "1 sa önce", "3 gün önce".
String onceSure(DateTime z) {
  final f = DateTime.now().difference(z);
  if (f.inMinutes < 1) return tx('az önce');
  if (f.inHours < 1) return tx('{n} dk önce', {'n': f.inMinutes});
  if (f.inDays < 1) return tx('{n} sa önce', {'n': f.inHours});
  return f.inDays == 1 ? tx('1 gün önce') : tx('{n} gün önce', {'n': f.inDays});
}
