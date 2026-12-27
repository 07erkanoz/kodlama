import 'dart:async';

import '../servis/kopru_istemci.dart';

/// O an bağlı olunan bir makinenin köprüsü. [ad] boşsa köprünün kendi adı.
typedef KomsuMakine = ({String id, String? ad, KopruIstemci istemci});

/// Köprüler arası ajan mesajlarında uygulamanın payı: bağlı olduğu makinelerin
/// köprülerini birbirine tanıtır (her birine ötekinin kendisi için verdiği
/// anahtarı götürür) ve doğrudan yolu olmayanların isteklerini taşır.
class Komsuluk {
  Komsuluk(this.makineler);

  /// Bağlı ve bu işi bilen köprüler.
  final List<KomsuMakine> Function() makineler;

  Timer? _zaman;
  bool _bitti = false;
  String _onceki = '';

  /// Makine → köprünün kendini tanıtması (`komsu_bilgi`).
  final _bilgi = <String, Map<String, dynamic>>{};

  /// Bu çalışmada tanıştırılanlar: hangi köprüye kimin hangi yolu verildi.
  final _tanisan = <String>{};

  /// Bağlantılar değiştikçe çağrılır; bir şey değişmediyse iş yapmaz.
  void bak() {
    final simdi = [
      for (final m in makineler()) '${m.id}/${identityHashCode(m.istemci)}',
    ].join(' ');
    if (simdi == _onceki) return;
    _onceki = simdi;
    tazele();
  }

  void tazele() {
    _zaman?.cancel();
    if (!_bitti) _zaman = Timer(const Duration(seconds: 2), esitle);
  }

  void kapat() {
    _bitti = true;
    _zaman?.cancel();
  }

  Future<void> esitle() async {
    final l = <(KomsuMakine, Map<String, dynamic>)>[];
    await Future.wait([
      for (final m in makineler())
        m.istemci.iste('komsu_bilgi').then((b) {
          _bilgi[m.id] = b;
          // Aynı köprüye çıkan ikinci bağlantı ayrı makine değildir.
          if (!l.any((x) => x.$2['kimlik'] == b['kimlik'])) l.add((m, b));
        }, onError: (_) {}),
    ]);
    if (_bitti) return;
    final acik = [
      for (final x in l)
        if (x.$2['acik'] == true) x,
    ];
    await Future.wait([
      for (final (m, b) in l)
        _yok(
          m.istemci.iste('komsu_tasiyici', {
            'hedefler': {
              if (b['acik'] == true)
                for (final (h, hb) in acik)
                  if (hb['kimlik'] != b['kimlik'])
                    hb['kimlik'] as String: _ad(h, hb),
            },
          }),
        ),
      for (final x in acik)
        for (final y in acik)
          if (x.$2['kimlik'] != y.$2['kimlik']) _yok(_tanit(x, y)),
    ]);
  }

  static Future<void> _yok(Future<void> f) => f.then((_) {}, onError: (_) {});

  String _ad(KomsuMakine m, Map<String, dynamic> b) =>
      m.ad ?? b['ad'] as String? ?? '';

  /// [x] köprüsüne [y]'yi tanıtır: adı, yolu ve kendisi için verdiği anahtar.
  Future<void> _tanit(
    (KomsuMakine, Map<String, dynamic>) x,
    (KomsuMakine, Map<String, dynamic>) y,
  ) async {
    final yb = y.$2, ad = _ad(y.$1, yb);
    final iz = [x.$2['kimlik'], yb['kimlik'], ad, yb['ts'], yb['port']].join();
    if (!_tanisan.add(iz)) return;
    try {
      final r = await y.$1.istemci.iste('komsu_anahtar', {
        'kimlik': x.$2['kimlik'],
        'ad': _ad(x.$1, x.$2),
      });
      await x.$1.istemci.iste('komsu_ekle', {
        'kimlik': yb['kimlik'],
        'ad': ad,
        'token': r['token'],
        'ts': yb['ts'],
        'port': yb['port'],
        'adresler': yb['adresler'],
      });
    } catch (_) {
      _tanisan.remove(iz); // sonraki bağlanışta yeniden
      rethrow;
    }
  }

  /// [gelen] köprüsünün "bunu şu köprüye götür" isteği (`komsu_tasi` olayı).
  Future<void> tasi(KopruIstemci gelen, Map<String, dynamic> e) async {
    Map<String, dynamic> yanit = const {'yok': true};
    final l = makineler();
    KomsuMakine? bul(bool Function(KomsuMakine) f) => l.where(f).firstOrNull;
    final hedef = bul((m) => _bilgi[m.id]?['kimlik'] == e['hedef']);
    final kim = bul((m) => identical(m.istemci, gelen));
    if (hedef != null && kim != null) {
      final b = _bilgi[kim.id] ?? const {};
      try {
        yanit = {
          'sonuc': await hedef.istemci.iste('komsu_istek', {
            'kimden': b['kimlik'],
            'ad': _ad(kim, b),
            'istek': e['istek'],
          }),
        };
      } on KopruHatasi catch (h) {
        // Yanıtı gelmediyse köprü sonra yine dener; mesajın kimliği var, iki kez
        // işlenmez.
        if (!h.ulasmadi) yanit = {'hata': h.mesaj};
      }
    }
    await _yok(gelen.iste('komsu_sonuc', {'rid': e['rid'], ...yanit}));
  }
}
