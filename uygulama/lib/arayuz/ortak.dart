import 'dart:convert';

import 'package:flutter/material.dart';

import 'ajan_isareti.dart';

import 'tema.dart';
import '../dil/dil.dart';
import '../model/yol.dart';

const monospace = TextStyle(
  fontFamily: 'monospace',
  fontFamilyFallback: ['JetBrains Mono', 'DejaVu Sans Mono', 'Roboto Mono'],
);

/// Ajana iş verilebilir mi: kurulu; anahtarla çalışansa anahtarı da var.
bool ajanHazir(Map<String, dynamic> a) =>
    a['kurulu'] == true && (a['api'] != true || a['giris'] == true);

/// Kullanıcının bağladığı bir model var mı: köprü ancak o zaman bildirir.
bool kendiModelVar(List<Map<String, dynamic>> ajanlar) =>
    ajanlar.any((a) => a['ad'] == 'kendi' && ajanHazir(a));

String ajanAdi(String ajan) => switch (ajan) {
  'claude' => 'Claude Code',
  'codex' => 'Codex',
  'agy' => 'Antigravity',
  'opencode' => 'OpenCode',
  'gemini' => 'Gemini',
  'kendi' => tx('Kendi modelin'),
  _ => ajan,
};

/// Kısa ad (seçim çipleri, widget): Claude, Codex, Antigravity.
String ajanKisaAdi(String ajan) => switch (ajan) {
  'claude' => 'Claude',
  'codex' => 'Codex',
  'agy' => 'Antigravity',
  'opencode' => 'OpenCode',
  'gemini' => 'Gemini',
  'kendi' => tx('Kendi modelin'),
  _ => ajan,
};

/// Giriş penceresinde hesabın adı: ajanlar ve GitHub.
String girisAdi(String ad) => switch (ad) {
  'gh' => 'GitHub',
  'claude_jeton' => tx('Claude (sunucu anahtarı)'),
  _ => ajanAdi(ad),
};

/// "az önce", "5 dk", "3 sa", "dün", "12 Kas".
String goreliZaman(num? saniye) {
  if (saniye == null) return '';
  final t = DateTime.fromMillisecondsSinceEpoch((saniye * 1000).round());
  final fark = DateTime.now().difference(t);
  if (fark.inMinutes < 1) return tx('az önce');
  if (fark.inMinutes < 60) return tx('{n} dk', {'n': fark.inMinutes});
  if (fark.inHours < 24) return tx('{n} sa', {'n': fark.inHours});
  if (fark.inDays == 1) return tx('dün');
  if (fark.inDays < 7) return tx('{n} gün', {'n': fark.inDays});
  return kisaTarih(t);
}

/// "12 Kas" / "12 Nov".
String kisaTarih(DateTime t) {
  const aylar = [
    'Oca',
    'Şub',
    'Mar',
    'Nis',
    'May',
    'Haz',
    'Tem',
    'Ağu',
    'Eyl',
    'Eki',
    'Kas',
    'Ara',
  ];
  const ingilizceAylar = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final ay = (Dil.ingilizce ? ingilizceAylar : aylar)[t.month - 1];
  return tx('{g} {ay}', {'g': t.day, 'ay': ay});
}

/// Ajanın küçük kimlik rozeti: renkli harf, nötr zemin.
class AjanRozeti extends StatelessWidget {
  const AjanRozeti({
    super.key,
    required this.ajan,
    this.boyut = 28,
    this.calisiyor = false,
  });

  final String ajan;
  final double boyut;
  final bool calisiyor;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final renk = Tema.ajanRengi(ajan);
    return SizedBox(
      width: boyut,
      height: boyut,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: boyut,
            height: boyut,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: ajan != 'codex'
                  ? renk.withValues(alpha: .14)
                  : r.onSurface.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(boyut * .3),
            ),
            // Claude turuncu; Codex'in işareti tek renk (temaya göre siyah/beyaz).
            child: AjanIsareti(
              ajan: ajan,
              boyut: boyut * .6,
              renk: ajan != 'codex' ? renk : r.onSurface,
            ),
          ),
          // Çalışırken köşede dönen halka: birden çok oturum aynı anda
          // çalışıyorsa her biri ayrı ayrı döner.
          if (calisiyor)
            Positioned(
              right: -3,
              bottom: -3,
              child: Container(
                width: 13,
                height: 13,
                padding: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  color: r.surfaceContainerLow,
                  shape: BoxShape.circle,
                ),
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: r.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Kaydırılabilir kod/çıktı kutusu.
class KodKutusu extends StatelessWidget {
  const KodKutusu({
    super.key,
    required this.metin,
    this.hata = false,
    this.enFazla = 260,
  });

  final String metin;
  final bool hata;
  final double enFazla;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Container(
      constraints: BoxConstraints(maxHeight: enFazla),
      width: double.infinity,
      decoration: BoxDecoration(
        color: hata ? r.errorContainer : r.surfaceContainerLowest,
        border: Border.all(color: r.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: SelectableText(
          metin.trimRight(),
          style: monospace.copyWith(
            fontSize: 12,
            height: 1.5,
            color: hata ? r.onErrorContainer : r.onSurface,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- diff

enum SatirTuru { ayni, eklendi, silindi, baslik }

class DiffSatiri {
  const DiffSatiri(this.tur, this.metin);
  final SatirTuru tur;
  final String metin;
}

/// İki metin arasındaki satır farkı (LCS). Büyük metinlerde basitçe
/// tamamı silindi/eklendi gösterilir.
List<DiffSatiri> satirFarki(String eski, String yeni) {
  final a = eski.split('\n');
  final b = yeni.split('\n');
  if (a.length * b.length > 250000) {
    return [
      for (final s in a) DiffSatiri(SatirTuru.silindi, s),
      for (final s in b) DiffSatiri(SatirTuru.eklendi, s),
    ];
  }
  final n = a.length, m = b.length;
  final l = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      l[i][j] = a[i] == b[j]
          ? l[i + 1][j + 1] + 1
          : (l[i + 1][j] > l[i][j + 1] ? l[i + 1][j] : l[i][j + 1]);
    }
  }
  final out = <DiffSatiri>[];
  var i = 0, j = 0;
  while (i < n && j < m) {
    if (a[i] == b[j]) {
      out.add(DiffSatiri(SatirTuru.ayni, a[i]));
      i++;
      j++;
    } else if (l[i + 1][j] >= l[i][j + 1]) {
      out.add(DiffSatiri(SatirTuru.silindi, a[i++]));
    } else {
      out.add(DiffSatiri(SatirTuru.eklendi, b[j++]));
    }
  }
  while (i < n) {
    out.add(DiffSatiri(SatirTuru.silindi, a[i++]));
  }
  while (j < m) {
    out.add(DiffSatiri(SatirTuru.eklendi, b[j++]));
  }
  return out;
}

/// Birleşik (unified) diff metnini satırlara ayırır.
List<DiffSatiri> birlesikFark(String diff) => [
  for (final s in diff.split('\n'))
    if (s.startsWith('+++') ||
        s.startsWith('---') ||
        s.startsWith('diff --git') ||
        s.startsWith('index ') ||
        s.startsWith('new file mode') ||
        s.startsWith('deleted file mode') ||
        s.startsWith('similarity index') ||
        s.startsWith('rename ') ||
        s.startsWith('\\ No newline'))
      DiffSatiri(SatirTuru.baslik, s)
    else if (s.startsWith('@@'))
      DiffSatiri(SatirTuru.baslik, s)
    else if (s.startsWith('+'))
      DiffSatiri(SatirTuru.eklendi, s.substring(1))
    else if (s.startsWith('-'))
      DiffSatiri(SatirTuru.silindi, s.substring(1))
    else
      DiffSatiri(SatirTuru.ayni, s.startsWith(' ') ? s.substring(1) : s),
];

/// Bir aracın girdisinden gösterilecek değişiklik: dosya yolu ve satırlar.
/// Değişiklik içermeyen girdilerde null döner.
List<(String yol, List<DiffSatiri> satirlar)>? girdidenFark(String girdi) {
  Object? j;
  try {
    j = jsonDecode(girdi);
  } catch (_) {
    return null;
  }
  if (j is! Map) return null;
  final yol = (j['file_path'] ?? j['notebook_path'] ?? j['path'] ?? '')
      .toString();
  if (j['old_string'] != null && j['new_string'] != null) {
    return [(yol, satirFarki('${j['old_string']}', '${j['new_string']}'))];
  }
  if (j['edits'] is List) {
    return [
      for (final e in (j['edits'] as List).cast<Map>())
        (yol, satirFarki('${e['old_string']}', '${e['new_string']}')),
    ];
  }
  if (j['content'] != null && yol.isNotEmpty) {
    return [
      (
        yol,
        [
          for (final s in '${j['content']}'.split('\n'))
            DiffSatiri(SatirTuru.eklendi, s),
        ],
      ),
    ];
  }
  if (j['changes'] is List) {
    return [
      for (final c in (j['changes'] as List).cast<Map>())
        ('${c['path'] ?? ''}', birlesikFark('${c['diff'] ?? ''}')),
    ];
  }
  return null;
}

class DiffGorunumu extends StatelessWidget {
  const DiffGorunumu({
    super.key,
    required this.yol,
    required this.satirlar,
    this.enFazla = 360,
  });

  final String yol;
  final List<DiffSatiri> satirlar;
  final double enFazla;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final koyu = r.brightness == Brightness.dark;
    final yesil = koyu ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
    final kirmizi = koyu ? const Color(0xFFF87171) : const Color(0xFFB91C1C);
    final eklenen = satirlar.where((s) => s.tur == SatirTuru.eklendi).length;
    final silinen = satirlar.where((s) => s.tur == SatirTuru.silindi).length;
    return Container(
      decoration: BoxDecoration(
        color: r.surfaceContainerLowest,
        border: Border.all(color: r.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (yol.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              color: r.surfaceContainer,
              child: Row(
                children: [
                  Icon(
                    Icons.description_outlined,
                    size: 14,
                    color: r.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      yol.yolAdi,
                      overflow: TextOverflow.ellipsis,
                      style: monospace.copyWith(
                        fontSize: 12,
                        color: r.onSurface,
                      ),
                    ),
                  ),
                  if (eklenen > 0)
                    Text(
                      '+$eklenen ',
                      style: TextStyle(
                        color: yesil,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (silinen > 0)
                    Text(
                      '−$silinen',
                      style: TextStyle(
                        color: kirmizi,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: enFazla),
            child: LayoutBuilder(
              builder: (context, kisit) => SingleChildScrollView(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: kisit.maxWidth),
                    child: IntrinsicWidth(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final s in satirlar)
                            Container(
                              color: switch (s.tur) {
                                SatirTuru.eklendi => yesil.withValues(
                                  alpha: .12,
                                ),
                                SatirTuru.silindi => kirmizi.withValues(
                                  alpha: .12,
                                ),
                                SatirTuru.baslik => r.surfaceContainer,
                                SatirTuru.ayni => null,
                              },
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 1,
                              ),
                              child: Text(
                                '${switch (s.tur) {
                                  SatirTuru.eklendi => '+',
                                  SatirTuru.silindi => '−',
                                  SatirTuru.baslik => ' ',
                                  SatirTuru.ayni => ' ',
                                }} ${s.metin}',
                                style: monospace.copyWith(
                                  fontSize: 12,
                                  height: 1.5,
                                  color: switch (s.tur) {
                                    SatirTuru.eklendi => yesil,
                                    SatirTuru.silindi => kirmizi,
                                    SatirTuru.baslik => r.onSurfaceVariant,
                                    SatirTuru.ayni => r.onSurface,
                                  },
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tek satırlık yazı: yer yetmezse "Varsa…" diye kesilmez, küçülür.
class SiganYazi extends StatelessWidget {
  const SiganYazi(this.metin, {super.key, this.style});
  final String metin;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Text(metin, maxLines: 1, style: style),
  );
}
