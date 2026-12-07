import 'package:flutter/material.dart';

import '../model/sohbet.dart';
import 'markdown.dart';
import 'ortak.dart';

/// "Claude'a", "Codex'e", "Antigravity'ye".
String ajanaYonelme(String ajan) => switch (ajan) {
  'claude' => "Claude'a",
  'codex' => "Codex'e",
  'agy' => "Antigravity'ye",
  'opencode' => "OpenCode'a",
  _ => ajan,
};

String _modelli(String ajan, String? model) =>
    ajanKisaAdi(ajan) +
    (model == null || model.isEmpty
        ? ''
        : ' · ${model[0].toUpperCase()}${model.substring(1)}');

const _yesil = Color(0xFF22C55E);

/// Çapraz incelemenin kartı: inceleyen, karar, tek cümlelik özet, önem
/// sayıları ve dosyaya göre gruplanmış bulgular (kısa başlık; dokununca
/// ayrıntı). Altta bulguları yazan ajana gönderen düğme.
class IncelemeKarti extends StatefulWidget {
  const IncelemeKarti({
    super.key,
    required this.oge,
    this.onLink,
    this.yazan,
    this.ilet,
  });
  final IncelemeOge oge;
  final void Function(String)? onLink;

  /// Yazan ajan ("Claude'a düzelttir" için).
  final String? yazan;

  /// Bulguları yazana gönder; null ise düğme yok.
  final Future<void> Function()? ilet;

  @override
  State<IncelemeKarti> createState() => _IncelemeKartiState();
}

class _IncelemeKartiState extends State<IncelemeKarti> {
  bool _acik = false;
  bool _gonderiliyor = false;
  final _acikBulgular = <int>{};

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final o = widget.oge;
    final onemli = o.bulgular.where((b) => b.onem == 'onemli').length;
    final notlar = o.bulgular.length - onemli;
    final (renk, etiket) = switch ((o.durum, o.karar)) {
      ('basladi', _) => (r.primary, 'İnceliyor'),
      ('hata', _) => (r.error, 'İncelenemedi'),
      (_, 'onay') => (_yesil, 'Onay'),
      _ => (r.error, 'Düzelt'),
    };
    final sayac = o.sayi != null && o.ust != null && !o.elle
        ? '  ${o.sayi}/${o.ust}'
        : '';
    // dosyaya göre grupla (sıra korunur: en önemli bulgu en üstte)
    final gruplar = <String, List<(int, Bulgu)>>{};
    for (final (i, b) in o.bulgular.indexed) {
      (gruplar[b.dosya ?? ''] ??= []).add((i, b));
    }
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: r.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: r.outlineVariant),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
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
                        text: sayac,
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
                _Hap(etiket, renk),
            ],
          ),
          if (o.durum == 'basladi')
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Değişiklikleri okuyor…',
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
          if (o.degerlendirme.isNotEmpty) _yazanYaniti(t, o),
          if (o.ozet.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                o.ozet,
                style: t.textTheme.bodyMedium?.copyWith(height: 1.35),
              ),
            ),
          if (o.durum == 'rapor' && o.bulgular.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 6,
                children: [
                  if (onemli > 0) _Hap('$onemli önemli', r.error),
                  if (notlar > 0) _Hap('$notlar not', const Color(0xFFD97706)),
                ],
              ),
            ),
          for (final MapEntry(key: dosya, value: liste) in gruplar.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 2),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: dosya.isEmpty || widget.onLink == null
                    ? null
                    : () => widget.onLink!(dosya),
                child: Row(
                  children: [
                    Icon(
                      dosya.isEmpty
                          ? Icons.notes_rounded
                          : Icons.description_outlined,
                      size: 14,
                      color: r.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        dosya.isEmpty ? 'Genel' : _kisaYol(dosya),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: monospace.copyWith(
                          fontSize: 12,
                          color: r.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            for (final (i, b) in liste) _bulgu(t, i, b),
          ],
          if (o.durum == 'rapor' &&
              o.bulgular.isEmpty &&
              o.karar == 'onay' &&
              o.ozet.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Sorun bulunmadı.',
                style: t.textTheme.bodySmall?.copyWith(
                  color: r.onSurfaceVariant,
                ),
              ),
            ),
          if (_acik && o.metin.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Markdown(o.metin, size: 13.5, onLink: widget.onLink),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                if (o.durum == 'rapor' &&
                    o.bulgular.isNotEmpty &&
                    !o.iletildi &&
                    widget.ilet != null)
                  FilledButton.tonalIcon(
                    onPressed: _gonderiliyor ? null : _ilet,
                    icon: _gonderiliyor
                        ? const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.build_circle_outlined, size: 18),
                    label: Text(
                      '${ajanaYonelme(widget.yazan ?? 'claude')} düzelttir',
                    ),
                  ),
                if (o.iletildi)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.check_rounded, size: 16, color: _yesil),
                      const SizedBox(width: 4),
                      Text(
                        '${ajanaYonelme(widget.yazan ?? 'claude')} iletildi',
                        style: t.textTheme.labelMedium?.copyWith(color: _yesil),
                      ),
                    ],
                  ),
                if (o.metin.trim().isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _acik = !_acik),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: r.onSurfaceVariant,
                      textStyle: t.textTheme.labelMedium,
                    ),
                    child: Text(_acik ? 'Ham raporu gizle' : 'Ham rapor'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  bool _yanitAcik = false;

  /// Yazanın önceki bulgulara yanıtı: kabul, düzeltme, itiraz.
  Widget _yazanYaniti(ThemeData t, IncelemeOge o) {
    final r = t.colorScheme;
    final yazan = ajanKisaAdi(widget.yazan ?? 'claude');
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: r.surfaceContainerHighest.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _yanitAcik = !_yanitAcik),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AjanRozeti(ajan: widget.yazan ?? 'claude', boyut: 14),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '$yazan önceki bulgulara yanıt verdi',
                      style: t.textTheme.labelMedium?.copyWith(
                        color: r.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Icon(
                    _yanitAcik
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: r.outline,
                  ),
                ],
              ),
              if (_yanitAcik)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SelectableText(
                    o.degerlendirme,
                    style: t.textTheme.bodySmall?.copyWith(height: 1.4),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _ilet() async {
    setState(() => _gonderiliyor = true);
    final m = ScaffoldMessenger.of(context);
    try {
      await widget.ilet!();
      widget.oge.iletildi = true;
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('İletilemedi: $e')));
    } finally {
      if (mounted) setState(() => _gonderiliyor = false);
    }
  }

  Widget _bulgu(ThemeData t, int i, Bulgu b) {
    final r = t.colorScheme;
    final onemli = b.onem == 'onemli';
    final renk = onemli ? r.error : const Color(0xFFD97706);
    final baslik = b.baslik.isNotEmpty ? b.baslik : b.metin;
    final acik = _acikBulgular.contains(i);
    final ayrintiVar = b.ayrinti.isNotEmpty;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: ayrintiVar
          ? () => setState(
              () => acik ? _acikBulgular.remove(i) : _acikBulgular.add(i),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 2, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(top: 6, right: 10),
              decoration: BoxDecoration(color: renk, shape: BoxShape.circle),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    baslik,
                    style: t.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      height: 1.3,
                    ),
                  ),
                  if (acik)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: SelectableText(
                        b.ayrinti,
                        style: t.textTheme.bodySmall?.copyWith(
                          color: r.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (b.satir != null)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 1),
                child: Text(
                  'L${b.satir}',
                  style: monospace.copyWith(
                    fontSize: 11.5,
                    color: r.onSurfaceVariant,
                  ),
                ),
              ),
            if (ayrintiVar)
              Icon(
                acik ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                size: 18,
                color: r.outline,
              ),
          ],
        ),
      ),
    );
  }
}

/// Uzun yolda dosya adı kesilmesin: son iki parça ("…/user/a.service").
String _kisaYol(String yol) {
  final p = yol.split('/');
  return p.length <= 3 ? yol : '…/${p[p.length - 2]}/${p.last}';
}

class _Hap extends StatelessWidget {
  const _Hap(this.metin, this.renk);
  final String metin;
  final Color renk;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: renk.withValues(alpha: .13),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      metin,
      style: Theme.of(context).textTheme.labelSmall
          ?.copyWith(color: renk, fontWeight: FontWeight.w600),
    ),
  );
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
