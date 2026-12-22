/// Kullanım sınırlarının tek kuralı. Üst çubuk, sol menü, kullanım sayfası,
/// pencere çubuğu ve ana ekran widget'ı aynı değeri buradan alır.
library;

/// Ajan → pencereler ({ad, kullanim, sifirlanma, okundu, hesap}).
typedef Kotalar = Map<String, List<dynamic>>;

/// Bir kullanım sınırının yüzdesi. Sıfırlanma zamanı geçmişse sınır yenilenmiştir:
/// köprü yeniden okuyana kadar eski (ör. %100) değer gösterilmez, 0 sayılır.
int kotaYuzdesi(Map p) {
  final sifir = p['sifirlanma'] as num?;
  if (sifir != null &&
      sifir > 0 &&
      sifir * 1000 <= DateTime.now().millisecondsSinceEpoch) {
    return 0;
  }
  return ((p['kullanim'] as num?) ?? 0).round();
}

/// Önce Claude, sonra Codex; ötekiler (Antigravity) ardından.
List<String> kotaSirasi(Kotalar kotalar) => [
  for (final a in const ['claude', 'codex'])
    if (kotalar[a]?.isNotEmpty ?? false) a,
  for (final a in kotalar.keys)
    if (a != 'claude' && a != 'codex' && kotalar[a]!.isNotEmpty) a,
];

/// Ajanın en dolu sınırı: işi ilk o durdurur. Özet gösteren her yer bunu yazar.
Map? enDoluKota(Kotalar kotalar, String ajan) {
  Map? en;
  for (final p in (kotalar[ajan] ?? const []).whereType<Map>()) {
    if (en == null || kotaYuzdesi(p) > kotaYuzdesi(en)) en = p;
  }
  return en;
}

/// Bütün ajanların en dolu sınırı.
({String ajan, Map pencere})? enDoluSinir(Kotalar kotalar) {
  ({String ajan, Map pencere})? en;
  for (final a in kotaSirasi(kotalar)) {
    final p = enDoluKota(kotalar, a);
    if (p != null && (en == null || kotaYuzdesi(p) > kotaYuzdesi(en.pencere))) {
      en = (ajan: a, pencere: p);
    }
  }
  return en;
}

String? _hesap(List<dynamic>? l) =>
    l?.whereType<Map>().map((p) => p['hesap'] as String?).nonNulls.firstOrNull;

/// En son ne zaman okunduğu (unix sn).
num kotaOkundu(List<dynamic>? l) => (l ?? const []).whereType<Map>().fold<num>(
  0,
  (t, p) => ((p['okundu'] as num?) ?? 0) > t ? p['okundu'] as num : t,
);

/// [kotalar] ve öteki makinelerin okudukları: aynı hesap başka bir makinede
/// daha yeni okunduysa o değer geçerlidir (sınır hesabındır, makinenin değil).
Kotalar guncelKota(Kotalar kotalar, Iterable<Kotalar> digerleri) => {
  for (final e in kotalar.entries)
    e.key: [e.value, for (final d in digerleri) d[e.key]]
        .whereType<List<dynamic>>()
        .where(
          (l) =>
              identical(l, e.value) ||
              (_hesap(l) != null && _hesap(l) == _hesap(e.value)),
        )
        .reduce((a, b) => kotaOkundu(b) > kotaOkundu(a) ? b : a),
};

/// [diger] makinenin yalnız başka bir hesaba ait kotaları (aynı hesap ikinci
/// kez listelenmez). Hesabı bilinmeyen (eski köprü) ayrı gösterilir.
Kotalar farkliHesaplar(Kotalar kotalar, Kotalar diger) => {
  for (final e in diger.entries)
    if (_hesap(e.value) == null || _hesap(e.value) != _hesap(kotalar[e.key]))
      e.key: e.value,
};
