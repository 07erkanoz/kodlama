import 'dart:async';

import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/is_durumu.dart';
import 'sahne/sahne.dart';

/// Bir işin satırı: kim, ne yapıyor, hangi projede; izin bekliyorsa düğmeleri.
/// İş panosu ve çalışma alanı aynı satırı kullanır.
class IsSatiri extends StatelessWidget {
  const IsSatiri({
    super.key,
    required this.calisma,
    required this.is_,
    this.makineGoster = false,
    this.icerlek = false,
    this.secili = false,
    this.dokun,
    this.ac,
  });

  final Calisma calisma;
  final AjanIsi is_;
  final bool makineGoster, icerlek, secili;
  final VoidCallback? dokun;

  /// Sohbeti açar; verilirse ⋯ menüsünde yazma ve durdurma da olur.
  final Future<void> Function(AjanIsi)? ac;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), r = t.colorScheme, x = is_;
    final renk = switch (x.hal) {
      IsHali.bekliyor => bekleyenRenk,
      IsHali.hata => r.error,
      _ => sahneRengi(x.ajan),
    };
    final plan = x.plan;
    return Material(
      color: secili ? r.primary.withValues(alpha: .10) : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: dokun,
        child: Padding(
          padding: EdgeInsets.fromLTRB(icerlek ? 34 : 12, 9, 4, 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 5, right: 11),
                    child: _Isik(
                      renk: renk,
                      canli: x.suruyor || x.hal == IsHali.bekliyor,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          x.baslik,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 1),
                        Text(
                          x.ne,
                          maxLines: x.hal == IsHali.bitti ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall?.copyWith(
                            color: x.hal == IsHali.hata
                                ? r.error
                                : r.onSurface.withValues(alpha: .82),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (makineGoster && x.makineAdi.isNotEmpty)
                              x.makineAdi,
                            x.proje,
                            if ((x.model ?? '').isNotEmpty) x.model!,
                            if (plan != null && plan.$2 > 0)
                              tx('{a}/{b} adım', {'a': plan.$1, 'b': plan.$2}),
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.labelSmall?.copyWith(
                            color: r.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (ac != null && x.oturum != null)
                    PopupMenuButton<VoidCallback>(
                      tooltip: tx('Seçenekler'),
                      icon: const Icon(Icons.more_vert_rounded, size: 20),
                      onSelected: (f) => f(),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: () => _dene(context, () => ac!(x)),
                          child: Text(tx('Sohbeti aç')),
                        ),
                        PopupMenuItem(
                          value: () => iseYazdir(context, calisma, x),
                          child: Text(tx('Mesaj yaz')),
                        ),
                        if (x.suruyor || x.hal == IsHali.bekliyor)
                          PopupMenuItem(
                            value: () => _dene(
                              context,
                              () => calisma.isiDurdur(x.makine, x.oturum!),
                            ),
                            child: Text(tx('Durdur')),
                          ),
                      ],
                    ),
                ],
              ),
              for (final o in x.onaylar)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 8, 2),
                  child: IsOnayi(calisma: calisma, is_: x, onay: o),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bekleyen izin: ne istendiği ve üç düğme.
class IsOnayi extends StatefulWidget {
  const IsOnayi({
    super.key,
    required this.calisma,
    required this.is_,
    required this.onay,
  });
  final Calisma calisma;
  final AjanIsi is_;
  final Map<String, dynamic> onay;

  @override
  State<IsOnayi> createState() => _IsOnayiState();
}

class _IsOnayiState extends State<IsOnayi> {
  bool _gidiyor = false;

  Future<void> _karar(String k) async {
    final o = widget.onay, m = ScaffoldMessenger.maybeOf(context);
    setState(() => _gidiyor = true);
    try {
      await widget.calisma.onayVer(
        '${o['oturum'] ?? widget.is_.oturum}',
        '${o['rid']}',
        k,
      );
    } catch (e) {
      m?.showSnackBar(
        SnackBar(content: Text(tx('Onay iletilemedi: {e}', {'e': e}))),
      );
    }
    if (mounted) setState(() => _gidiyor = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), o = widget.onay;
    final ozet = '${o['ozet'] ?? ''}'.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ozet.isEmpty ? '${o['arac'] ?? ''}' : '${o['arac'] ?? ''}: $ozet',
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: t.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: bekleyenRenk,
                foregroundColor: const Color(0xFF231400),
              ),
              onPressed: _gidiyor ? null : () => _karar('izin'),
              child: Text(tx('İzin ver')),
            ),
            OutlinedButton(
              onPressed: _gidiyor ? null : () => _karar('hep'),
              child: Text(tx('Bu oturumda hep')),
            ),
            TextButton(
              onPressed: _gidiyor ? null : () => _karar('red'),
              child: Text(tx('Reddet')),
            ),
          ],
        ),
      ],
    );
  }
}

class _Isik extends StatelessWidget {
  const _Isik({required this.renk, required this.canli});
  final Color renk;
  final bool canli;

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: canli ? renk : renk.withValues(alpha: .45),
      boxShadow: [
        if (canli) BoxShadow(color: renk.withValues(alpha: .6), blurRadius: 7),
      ],
    ),
  );
}

/// İşleri okunur sıraya dizer: yöneten, hemen altında verdiği işler.
List<(AjanIsi, bool)> isSirasi(Iterable<AjanIsi> isler) {
  final l = isler.toList();
  final var_ = {for (final x in l) x.kimlik};
  final sonuc = <(AjanIsi, bool)>[];
  void ekle(AjanIsi x, bool alt) {
    if (sonuc.any((y) => y.$1.kimlik == x.kimlik)) return;
    sonuc.add((x, alt));
    for (final y in l) {
      if (y.ana == x.kimlik) ekle(y, true);
    }
  }

  for (final x in l) {
    if (x.ana == null || !var_.contains(x.ana)) ekle(x, false);
  }
  for (final x in l) {
    ekle(x, false);
  }
  return sonuc;
}

/// Sohbeti açıp üstteki ekranları kapatır.
Future<void> isiAc(BuildContext context, Calisma c, AjanIsi x) async {
  final o = x.ozet;
  if (o == null) return;
  final n = Navigator.of(context);
  await c.makinedeAc(x.makine, o);
  if (n.mounted) unawaited(Future(() => n.popUntil((r) => r.isFirst)));
}

Future<void> _dene(BuildContext context, Future<void> Function() f) async {
  final m = ScaffoldMessenger.maybeOf(context);
  try {
    await f();
  } catch (e) {
    m?.showSnackBar(SnackBar(content: Text(tx('Yapılamadı: {e}', {'e': e}))));
  }
}

/// Sohbeti açmadan ona mesaj yazdırır.
Future<void> iseYazdir(
  BuildContext context,
  Calisma calisma,
  AjanIsi is_,
) async {
  final k = TextEditingController();
  final metin = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(is_.baslik, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: TextField(
        controller: k,
        autofocus: true,
        minLines: 2,
        maxLines: 6,
        decoration: InputDecoration(hintText: tx('Mesaj yaz')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Vazgeç')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, k.text.trim()),
          child: Text(tx('Gönder')),
        ),
      ],
    ),
  );
  if (metin == null || metin.isEmpty || !context.mounted) return;
  await _dene(context, () => calisma.iseYaz(is_.makine, is_.oturum!, metin));
}
