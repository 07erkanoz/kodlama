/// Yapılan işi kimin inceleyeceği: hangi ajan hazır, hangisi önerilir.
library;

enum InceleyenHali { hazir, girisYok, girisYenile, anahtarYok, kuruluDegil }

const _sira = ['claude', 'codex', 'agy', 'opencode', 'gemini', 'kendi'];

/// Aboneliği ve kotası olmayan, kullanıcının anahtarıyla ya da kendi
/// sunucusuyla çalışan ajan: seçilmedikçe önerilmez.
bool anahtarliAjan(String ajan) => ajan == 'gemini' || ajan == 'kendi';

/// [ajanlar] işin yapıldığı makinenin ajanlarıdır; boşsa (eski köprü, daha
/// bağlanmadı) bilinmiyor demektir ve engel sayılmaz. [yazan] o sohbeti
/// yürüten ajandır: çalıştığı belli.
InceleyenHali inceleyenHali(
  List<Map<String, dynamic>> ajanlar,
  String ajan, {
  required String yazan,
}) {
  if (ajan == yazan) return InceleyenHali.hazir;
  if (ajanlar.isEmpty) {
    return anahtarliAjan(ajan) ? InceleyenHali.anahtarYok : InceleyenHali.hazir;
  }
  final a = ajanlar.where((x) => x['ad'] == ajan).firstOrNull;
  if (a?['kurulu'] != true) return InceleyenHali.kuruluDegil;
  if (a!['giris'] == false) {
    return a['api'] == true ? InceleyenHali.anahtarYok : InceleyenHali.girisYok;
  }
  return a['giris_sorunu'] != null
      ? InceleyenHali.girisYenile
      : InceleyenHali.hazir;
}

/// Listenin sırası: hazır olanlar, sohbetin kendi ajanı, giriş bekleyenler,
/// kurulu olmayanlar.
List<(String, InceleyenHali)> inceleyenler(
  List<Map<String, dynamic>> ajanlar, {
  required String yazan,
  bool gemini = false,
}) {
  int yer((String, InceleyenHali) x) => x.$1 == yazan
      ? 1
      : switch (x.$2) {
          InceleyenHali.hazir => 0,
          InceleyenHali.kuruluDegil => 3,
          _ => 2,
        };
  final l = [
    for (final a in _sira)
      if (switch (a) {
        _ when a == yazan => true,
        'gemini' => gemini,
        'kendi' => ajanlar.any((x) => x['ad'] == a), // bağlanmışsa bildirilir
        _ => true,
      })
        (a, inceleyenHali(ajanlar, a, yazan: yazan)),
  ];
  return [for (var i = 0; i < 4; i++) ...l.where((x) => yer(x) == i)];
}

/// Düğmenin inceleyeni: [istenen]lerden (sohbette seçilen, son seçilen) hazır
/// olan ilki; yoksa hazır başka bir ajan; o da yoksa sohbetin kendi ajanı,
/// temiz bir oturumda. [anahtarliAjan] seçilmedikçe önerilmez.
/// Kotası [dolu] olan hiç önerilmez.
String inceleyenSec(
  List<Map<String, dynamic>> ajanlar, {
  required String yazan,
  bool gemini = false,
  Iterable<String?> istenen = const [],
  bool Function(String ajan)? dolu,
}) {
  final hazir = [
    for (final (a, h) in inceleyenler(ajanlar, yazan: yazan, gemini: gemini))
      if (h == InceleyenHali.hazir && !(dolu?.call(a) ?? false)) a,
  ];
  return istenen.where(hazir.contains).firstOrNull ??
      hazir.where((a) => a != yazan && !anahtarliAjan(a)).firstOrNull ??
      yazan;
}
