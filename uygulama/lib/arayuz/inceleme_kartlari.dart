import 'package:flutter/material.dart';

import '../model/sohbet.dart';
import 'markdown.dart';
import 'ortak.dart';

/// "Claude'a", "Codex'e", "Antigravity'ye".
String ajanaYonelme(String ajan) => switch (ajan) {
  'claude' => "Claude'a",
  'codex' => "Codex'e",
  'agy' => "Antigravity'ye",
  _ => ajan,
};

String _modelli(String ajan, String? model) =>
    ajanKisaAdi(ajan) +
    (model == null || model.isEmpty
        ? ''
        : ' · ${model[0].toUpperCase()}${model.substring(1)}');

const _yesil = Color(0xFF22C55E);

/// Çapraz incelemenin kartı: inceleyen, karar ve bulgular. İnceleme sürerken
/// "inceliyor" gösterir; tam rapor açılıp okunabilir.
class IncelemeKarti extends StatefulWidget {
  const IncelemeKarti({super.key, required this.oge, this.onLink});
  final IncelemeOge oge;
  final void Function(String)? onLink;

  @override
  State<IncelemeKarti> createState() => _IncelemeKartiState();
}

class _IncelemeKartiState extends State<IncelemeKarti> {
  bool _acik = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final o = widget.oge;
    final onemli = o.bulgular.where((b) => b.onem == 'onemli').toList();
    final notlar = o.bulgular.where((b) => b.onem != 'onemli').toList();
    final (renk, etiket) = switch ((o.durum, o.karar)) {
      ('basladi', _) => (r.primary, 'İnceliyor'),
      ('hata', _) => (r.error, 'İncelenemedi'),
      (_, 'onay') => (_yesil, 'Onay'),
      _ => (r.error, 'Düzelt'),
    };
    final sayac = o.sayi != null && o.ust != null && !o.elle
        ? '  ${o.sayi}/${o.ust}'
        : '';
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: r.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: r.outlineVariant),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AjanRozeti(ajan: o.ajan, boyut: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${_modelli(o.ajan, o.model)} incelemesi',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      TextSpan(
                        text: o.elle ? '  yalnız rapor' : sayac,
                        style: TextStyle(color: r.onSurfaceVariant),
                      ),
                    ],
                  ),
                  style: t.textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (o.durum == 'basladi')
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: renk),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: renk.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    etiket,
                    style: t.textTheme.labelSmall?.copyWith(
                      color: renk,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          if (o.durum == 'basladi')
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Bu turun değişikliklerini okuyor…',
                style: t.textTheme.bodySmall?.copyWith(
                  color: r.onSurfaceVariant,
                ),
              ),
            ),
          if (o.hata != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                o.hata!,
                style: t.textTheme.bodySmall?.copyWith(color: r.error),
              ),
            ),
          for (final b in [...onemli, ...notlar])
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      b.onem == 'onemli'
                          ? Icons.error_outline_rounded
                          : Icons.info_outline_rounded,
                      size: 16,
                      color: b.onem == 'onemli' ? r.error : r.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SelectableText(
                      b.metin,
                      style: t.textTheme.bodySmall?.copyWith(
                        color: b.onem == 'onemli'
                            ? r.onSurface
                            : r.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (o.durum == 'rapor' &&
              o.bulgular.isEmpty &&
              o.karar == 'onay' &&
              !_acik)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Sorun bulunmadı.',
                style: t.textTheme.bodySmall?.copyWith(
                  color: r.onSurfaceVariant,
                ),
              ),
            ),
          if (o.metin.trim().isNotEmpty) ...[
            if (_acik)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Markdown(o.metin, size: 13.5, onLink: widget.onLink),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _acik = !_acik),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  foregroundColor: r.onSurfaceVariant,
                  textStyle: t.textTheme.labelMedium,
                ),
                child: Text(_acik ? 'Raporu gizle' : 'Tam raporu göster'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// İnceleme bulgularının yazana iletildiği tur: kullanıcı balonu yerine
/// kısa bir satır (bulgular zaten kartta).
class IncelemeIletildiSatiri extends StatelessWidget {
  const IncelemeIletildiSatiri({
    super.key,
    required this.oge,
    required this.yazan,
  });
  final KullaniciOge oge;
  final String yazan;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final i = oge.inceleme ?? const {};
    final ajan = i['ajan'] as String? ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            Icons.subdirectory_arrow_right_rounded,
            size: 16,
            color: r.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${ajanKisaAdi(ajan)} bulguları ${ajanaYonelme(yazan)} '
              'iletildi; düzeltiyor',
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

/// Döngünün sonu: "2 incelemede onaylandı", "1 bulgu açık kaldı".
class IncelemeSonucSatiri extends StatelessWidget {
  const IncelemeSonucSatiri({super.key, required this.oge});
  final IncelemeSonucOge oge;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final o = oge;
    final kac = o.sayi == null ? '' : '${o.sayi} incelemede ';
    final (simge, renk, metin) = switch (o.karar) {
      'onay' => (Icons.check_circle_rounded, _yesil, '${kac}onaylandı'),
      'itiraz' => (
        Icons.forum_outlined,
        r.tertiary,
        'Yazan ajan ${o.acik} bulguya katılmadı; kararı sen ver',
      ),
      'durdu' => (
        Icons.stop_circle_outlined,
        r.onSurfaceVariant,
        'Düzeltme durduruldu; ${o.acik} bulgu açık',
      ),
      'kapandi' => (
        Icons.visibility_off_outlined,
        r.onSurfaceVariant,
        'İnceleme kapatıldı; ${o.acik} bulgu açık',
      ),
      _ => (
        Icons.warning_amber_rounded,
        const Color(0xFFF59E0B),
        'İnceleme sınırına gelindi; ${o.acik} önemli bulgu açık',
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(simge, size: 17, color: renk),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              metin + (o.notlar > 0 ? ' · ${o.notlar} not' : ''),
              style: t.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
