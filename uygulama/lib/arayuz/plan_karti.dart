import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/sohbet.dart';
import 'markdown.dart';

/// Planı adımlara böler: önce üst düzey numaralı maddeler ("1. …", "2) …"),
/// yoksa ara başlıklar ("## …"); ikisi de yoksa planın tamamı tek adımdır.
/// Maddenin altındaki girintili satırlar adımın parçasıdır.
List<String> planAdimlari(String plan) {
  final satirlar = plan.split('\n');
  List<String> topla(RegExp bas, {required bool baslik}) {
    final adimlar = <String>[];
    StringBuffer? acik;
    for (final s in satirlar) {
      final m = bas.firstMatch(s);
      if (m != null) {
        if (acik != null) adimlar.add(acik.toString().trim());
        acik = StringBuffer(m.group(1)!.trim());
        continue;
      }
      if (acik == null) continue;
      // Numaralı maddede girintisiz yeni bir paragraf ya da başlık maddeyi bitirir.
      if (!baslik &&
          s.trim().isNotEmpty &&
          !s.startsWith(RegExp(r'\s')) &&
          !s.trimLeft().startsWith(RegExp(r'[-*+]\s'))) {
        adimlar.add(acik.toString().trim());
        acik = null;
        continue;
      }
      if (baslik && RegExp(r'^#{1,2}\s').hasMatch(s)) {
        adimlar.add(acik.toString().trim());
        acik = null;
        continue;
      }
      acik.write('\n$s');
    }
    if (acik != null) adimlar.add(acik.toString().trim());
    return adimlar.where((x) => x.isNotEmpty).toList();
  }

  final numarali = topla(
    RegExp(r'^ {0,3}(?:\*\*)?\d+[.)](?:\*\*)?\s+(.+)$'),
    baslik: false,
  );
  if (numarali.length >= 2) return numarali;
  final basliklar = topla(RegExp(r'^#{2,4}\s+(.+)$'), baslik: true);
  if (basliklar.length >= 2) return basliklar;
  final t = plan.trim();
  return t.isEmpty ? const [] : [t];
}

/// Plan akışının kartı: plan kipinde biten turun altında. Uygula kipi plandan
/// önceki hâline döndürüp planı uygulatır; Kaydet projeye .atolye/plan.md
/// yazar; Kuyruğa böl adımları görev kuyruğuna koyar.
class PlanKarti extends StatefulWidget {
  const PlanKarti({
    super.key,
    required this.oge,
    required this.sohbet,
    required this.sonPlan,
    required this.kuyrukVar,
    this.hasatVar = false,
  });
  final PlanOge oge;
  final Sohbet sohbet;

  /// Sohbetteki en son plan ve ondan sonra yeni bir mesaj yok: Uygula yalnız
  /// bunda etkin.
  final bool sonPlan;
  final bool kuyrukVar;
  final bool hasatVar;

  @override
  State<PlanKarti> createState() => _PlanKartiState();
}

class _PlanKartiState extends State<PlanKarti> {
  bool _acik = false;
  bool _calisiyor = false;

  PlanOge get p => widget.oge;
  Sohbet get s => widget.sohbet;

  void _bildir(String m) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _yap(Future<void> Function() is_) async {
    setState(() => _calisiyor = true);
    try {
      await is_();
    } catch (e) {
      _bildir('$e');
    }
    if (mounted) setState(() => _calisiyor = false);
  }

  Future<void> _kaydet() => _yap(() async {
    final yol = await s.planKaydet(p);
    _bildir(tx('Plan kaydedildi: {yol}', {'yol': yol}));
  });

  Future<void> _bol() async {
    final adimlar = planAdimlari(p.metin);
    final secim = await showDialog<(List<String>, bool)>(
      context: context,
      builder: (_) =>
          _KuyrugaBolPenceresi(adimlar: adimlar, hasatVar: widget.hasatVar),
    );
    if (secim == null || secim.$1.isEmpty) return;
    final (secilen, hasat) = secim;
    await _yap(() async {
      await s.planKaydet(p);
      final mod = s.planOncesi != null && s.planOncesi != 'plan'
          ? s.planOncesi!
          : 'otomatik';
      for (final (i, adim) in secilen.indexed) {
        final ilk = adim.split('\n').first.replaceAll('**', '').trim();
        await s.istemci.iste('kuyruk_ekle', {
          'ajan': s.ajan,
          'cwd': s.cwd,
          'mod': mod,
          'model': s.model,
          'effort': s.effort,
          if (hasat) 'hasat': true,
          'baslik': tx('Plan {n}/{toplam}: {adim}', {
            'n': i + 1,
            'toplam': secilen.length,
            'adim': ilk.length > 60 ? '${ilk.substring(0, 60)}…' : ilk,
          }),
          'metin': tx(
            'Projedeki .atolye/plan.md planının {n}/{toplam}. adımını uygula. Önce '
            'planı oku; yalnız bu adımı yap, sonraki adımlara geçme. Adım bitince '
            'plan dosyasında bu adımı tamamlandı diye işaretle.\n\nAdım {n}: {adim}',
            {'n': i + 1, 'toplam': secilen.length, 'adim': adim},
          ),
        });
      }
      p.sonuc = 'kuyruk';
      _bildir(
        tx('{n} adım kuyruğa eklendi (sırayla çalışır).', {
          'n': secilen.length,
        }),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final uzak = s.sunucu != null;
    final uygulanabilir =
        widget.sonPlan && p.sonuc == null && s.mod == 'plan' && !s.calisiyor;
    final arac = p.planKaynagi == 'arac';
    final uzun = p.metin.split('\n').length > 14;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: r.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: r.primary.withValues(alpha: .45)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.checklist_rounded, size: 18, color: r.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  p.sonuc == 'uygula'
                      ? tx('Plan uygulanıyor')
                      : p.sonuc == 'kuyruk'
                      ? tx('Plan kuyruğa bölündü')
                      : tx('Plan hazır'),
                  style: t.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (p.kayit != null)
                Text(
                  p.kayit!,
                  style: t.textTheme.labelSmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          // Claude'un planı akışta metin olarak yok (plan aracında geldi): burada.
          if (arac) ...[
            const SizedBox(height: 8),
            ClipRect(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: _acik || !uzun ? double.infinity : 260,
                ),
                child: SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  child: Markdown(p.metin),
                ),
              ),
            ),
            if (uzun)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _acik = !_acik),
                  child: Text(_acik ? tx('Daralt') : tx('Tamamını göster')),
                ),
              ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (widget.sonPlan && p.sonuc == null)
                FilledButton.icon(
                  onPressed: uygulanabilir && !_calisiyor
                      ? () => _yap(() => s.planUygula(p))
                      : null,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(tx('Uygula')),
                ),
              if (!uzak)
                OutlinedButton.icon(
                  onPressed: _calisiyor ? null : _kaydet,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: Text(
                    p.kayit == null ? tx('Kaydet') : tx('Yeniden kaydet'),
                  ),
                ),
              if (!uzak && widget.kuyrukVar && p.sonuc == null)
                OutlinedButton.icon(
                  onPressed: _calisiyor ? null : _bol,
                  icon: const Icon(Icons.playlist_add_rounded, size: 18),
                  label: Text(tx('Kuyruğa böl')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _KuyrugaBolPenceresi extends StatefulWidget {
  const _KuyrugaBolPenceresi({required this.adimlar, this.hasatVar = false});
  final List<String> adimlar;
  final bool hasatVar;

  @override
  State<_KuyrugaBolPenceresi> createState() => _KuyrugaBolPenceresiState();
}

class _KuyrugaBolPenceresiState extends State<_KuyrugaBolPenceresi> {
  late final _secili = List<bool>.filled(widget.adimlar.length, true);
  bool _hasat = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final n = _secili.where((x) => x).length;
    return AlertDialog(
      title: Text(tx('Kuyruğa böl')),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tx(
                'Plan .atolye/plan.md olarak kaydedilir. Seçtiğin her adım kuyrukta '
                'ayrı bir görev olur, aynı ajanla sırayla çalışır ve planı oradan okur.',
              ),
              style: t.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final (i, a) in widget.adimlar.indexed)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _secili[i],
                      onChanged: (v) => setState(() => _secili[i] = v ?? false),
                      title: Text(
                        '${i + 1}. ${a.split('\n').first.replaceAll('**', '')}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
            if (widget.hasatVar)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _hasat,
                onChanged: (v) => setState(() => _hasat = v),
                title: Text(tx('Yalnız boşa gidecek kotayla')),
                subtitle: Text(
                  tx(
                    'Adımlar, ajanın kotası sıfırlanmak üzereyken boşta '
                    'kalan kısmıyla kendiliğinden çalışır.',
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Vazgeç')),
        ),
        FilledButton(
          onPressed: n == 0
              ? null
              : () => Navigator.pop(context, (
                  [
                    for (final (i, a) in widget.adimlar.indexed)
                      if (_secili[i]) a,
                  ],
                  _hasat,
                )),
          child: Text(tx('{n} adımı ekle', {'n': n})),
        ),
      ],
    );
  }
}
