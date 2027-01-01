import '../dil/dil.dart';
import '../servis/ayarlar.dart';

/// Yankı modunun rolleri ve seçimleri. Sesi Codex ya da Gemini taşır
/// (Ayarlar.sesKaynagi); her rolün ajanı, modeli ve düşünme gücü ayrı seçilir.
class YankiSecimi {
  const YankiSecimi({
    this.ajanModel,
    this.ajanEffort,
    this.isci = 'claude',
    this.claudeModel,
    this.claudeEffort,
    this.yazili = 'codex',
    this.yaziliModel,
    this.yaziliEffort,
    this.durumNotu = 'onemli',
  });

  /// Ses ajanı: sesin işi devrettiği Codex (oturumun kendi modeli).
  final String? ajanModel, ajanEffort;

  /// Sesle istenen işi yapan: 'codex' (ses ajanı), 'claude', 'opencode',
  /// 'agy' ya da 'gemini' (Gemini API). [claudeModel] ve [claudeEffort] işi
  /// yapanın modelidir.
  final String isci;
  final String? claudeModel, claudeEffort;

  /// Yazılı mesajları yanıtlayan: 'codex' ya da öteki işçilerden biri
  /// (Codex'e uğramaz).
  final String yazili;
  final String? yaziliModel, yaziliEffort;

  /// Ses açıkken Claude'un durumunun sese bildirilmesi.
  final String durumNotu;

  static YankiSecimi varsayilan(Ayarlar a) => YankiSecimi(
    ajanModel: a.yankiCodexModel,
    ajanEffort: a.yankiCodexEffort ?? 'low',
    isci: a.yankiIsci,
    claudeModel: a.yankiClaudeModel,
    claudeEffort: a.yankiClaudeEffort,
    yazili: a.yankiYazili,
    yaziliModel: a.yankiYaziliModel,
    yaziliEffort: a.yankiYaziliEffort,
    durumNotu: a.yankiDurumNotu,
  );

  /// Bu seçimi yeni Yankı ve Asistan oturumlarının varsayılanı yap.
  void kaydet(Ayarlar a) {
    a
      ..yankiCodexModel = ajanModel
      ..yankiCodexEffort = ajanEffort
      ..yankiIsci = isci
      ..yankiClaudeModel = claudeModel
      ..yankiClaudeEffort = claudeEffort
      ..yankiYazili = yazili
      ..yankiYaziliModel = yaziliModel
      ..yankiYaziliEffort = yaziliEffort
      ..yankiDurumNotu = durumNotu;
  }

  YankiSecimi kopya({
    String? Function()? ajanModel,
    String? Function()? ajanEffort,
    String? isci,
    String? Function()? claudeModel,
    String? Function()? claudeEffort,
    String? yazili,
    String? Function()? yaziliModel,
    String? Function()? yaziliEffort,
    String? durumNotu,
  }) => YankiSecimi(
    ajanModel: ajanModel != null ? ajanModel() : this.ajanModel,
    ajanEffort: ajanEffort != null ? ajanEffort() : this.ajanEffort,
    isci: isci ?? this.isci,
    claudeModel: claudeModel != null ? claudeModel() : this.claudeModel,
    claudeEffort: claudeEffort != null ? claudeEffort() : this.claudeEffort,
    yazili: yazili ?? this.yazili,
    yaziliModel: yaziliModel != null ? yaziliModel() : this.yaziliModel,
    yaziliEffort: yaziliEffort != null ? yaziliEffort() : this.yaziliEffort,
    durumNotu: durumNotu ?? this.durumNotu,
  );

  /// Köprünün oturum_ac / yanki_ayar alanları (ses ajanının modeli hariç).
  Map<String, Object?> kopruAlanlari() => {
    'isci': isci,
    'claude_model': claudeModel ?? '',
    'claude_effort': claudeEffort ?? '',
    'yazili': yazili,
    'yazili_model': yaziliModel ?? '',
    'yazili_effort': yaziliEffort ?? '',
    'durum_notu': durumNotu,
  };

  /// Kim ne yapıyor: hepsi aynı ajansa onun adı, yoksa 'karisik'.
  /// OpenCode kartı yazıyı Codex'te bırakabilir (eski kayıtlar).
  String get duzen =>
      isci == yazili || (isci == 'opencode' && yazili == 'codex')
      ? isci
      : 'karisik';

  /// Çipte görünen kısa özet; [gemini]: sesi Gemini taşıyor.
  String ozet({bool gemini = false}) {
    if (duzen == 'karisik') return tx('Yankı · Karışık');
    if (isci == (gemini ? 'gemini' : 'codex')) {
      return gemini ? tx('Yankı · Hepsi Gemini') : tx('Yankı · Hepsi Codex');
    }
    return tx('Yankı · {a} çalışır', {'a': isciAdi(isci)});
  }
}

/// Yankı'da işi yapabilenler.
const yankiIscileri = [
  'codex',
  'claude',
  'gemini',
  'opencode',
  'agy',
  'kendi', // bağlandıysa
];

String isciAdi(String isci) => switch (isci) {
  'claude' => 'Claude',
  'opencode' => 'OpenCode',
  'agy' => 'Antigravity',
  'gemini' => 'Gemini',
  'kendi' => tx('Kendi modelin'),
  _ => 'Codex',
};

/// Seçilebilen Gemini Live modelleri; ilki köprünün varsayılanı.
const geminiSesModelleri = <(String, String)>[
  ('gemini-live-1', 'Gemini Live 1'),
  ('gemini-3.8-live', 'Gemini 3.8 Live'),
  ('gemini-3.8-live-extended-thinking', 'Gemini 3.8 Live · Extended Thinking'),
];

/// Gemini Live'ın hazır sesleri (ad, biliniyorsa cinsiyet).
const geminiSesleri = <(String, String)>[
  ('Kore', 'kadın'),
  ('Aoede', 'kadın'),
  ('Leda', 'kadın'),
  ('Zephyr', 'kadın'),
  ('Puck', 'erkek'),
  ('Charon', 'erkek'),
  ('Fenrir', 'erkek'),
  ('Orus', 'erkek'),
  ('Achernar', ''),
  ('Achird', ''),
  ('Algenib', ''),
  ('Algieba', ''),
  ('Alnilam', ''),
  ('Autonoe', ''),
  ('Callirrhoe', ''),
  ('Despina', ''),
  ('Enceladus', ''),
  ('Erinome', ''),
  ('Gacrux', ''),
  ('Iapetus', ''),
  ('Laomedeia', ''),
  ('Pulcherrima', ''),
  ('Rasalgethi', ''),
  ('Sadachbia', ''),
  ('Sadaltager', ''),
  ('Schedar', ''),
  ('Sulafat', ''),
  ('Umbriel', ''),
  ('Vindemiatrix', ''),
  ('Zubenelgenubi', ''),
];

/// Kayıtlı Gemini sesi listede yoksa Gemini'nin varsayılanı.
String? gecerliGeminiSesi(String ses) =>
    geminiSesleri.any((v) => v.$1 == ses) ? ses : null;
