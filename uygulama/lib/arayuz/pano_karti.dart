import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/pano.dart';
import '../model/widget_akisi.dart';
import 'ortak.dart';
import 'sahne/sahne.dart';

/// İş panosundaki tek kart.
class PanoKarti extends StatelessWidget {
  const PanoKarti({
    super.key,
    required this.is_,
    this.makineGoster = false,
    this.dokun,
    this.menu,
    this.baslat,
    this.karar,
    this.gidiyor = false,
  });

  final PanoIsi is_;
  final bool makineGoster;
  final VoidCallback? dokun;

  /// Uzun basınca ya da sağ tıkta.
  final void Function(Offset yer)? menu;
  final VoidCallback? baslat;

  /// Bekleyen izne cevap: 'izin' ya da 'red'.
  final void Function(String karar)? karar;

  /// Cevap yolda: düğmeler ikinci kez basılmasın.
  final bool gidiyor;

  static const dugmeYazisi = TextStyle(
    fontWeight: FontWeight.w600,
    fontSize: 13.5,
  );

  static Color yesil(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark
      ? const Color(0xFF4ADE80)
      : const Color(0xFF15803D);

  /// İstenen izin, kullanıcının anlayacağı cümleyle.
  static String izinMetni(Map<String, dynamic> o) {
    final arac = '${o['arac'] ?? ''}', ozet = '${o['ozet'] ?? ''}'.trim();
    if (ozet.isEmpty) return tx('İzin istiyor: {x}', {'x': arac});
    return switch (arac) {
      'Bash' || 'Komut' => tx('Komut çalıştırmak istiyor: {x}', {'x': ozet}),
      'Write' ||
      'Edit' ||
      'MultiEdit' ||
      'NotebookEdit' => tx('Dosya değiştirmek istiyor: {x}', {'x': ozet}),
      _ => '$arac: $ozet',
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), r = t.colorScheme, x = is_;
    final koyu = t.brightness == Brightness.dark;
    final sari = koyu ? bekleyenRenk : const Color(0xFF9A5B00);
    final kucuk = t.textTheme.bodySmall!.copyWith(
      color: r.onSurfaceVariant,
      fontSize: 12.5,
    );
    Widget simgeli(IconData i, String s, [Color? renk]) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(i, size: 14, color: renk ?? r.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            s,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: kucuk.copyWith(color: renk),
          ),
        ),
      ],
    );
    final k = x.kart, zaman = x.zaman;
    final ekleyen = k?['ekleyen'] as String?;
    final ust = [
      simgeli(Icons.folder_outlined, x.proje),
      if (makineGoster) simgeli(Icons.devices_rounded, x.makineAdi),
      if (zaman != null)
        simgeli(
          Icons.schedule_rounded,
          x.hal == PanoHali.bitti ? onceSure(zaman) : gecenSure(zaman),
        ),
      if (x.veren != null)
        simgeli(Icons.subdirectory_arrow_right_rounded, x.veren!),
      if (x.altSayisi > 0)
        simgeli(Icons.groups_outlined, tx('{n} alt ajan', {'n': x.altSayisi})),
      if (x.sira != null)
        simgeli(
          Icons.playlist_play_rounded,
          k?['hemen'] == true && k?['not'] == null
              ? tx('Başlıyor')
              : tx('Sırada {n}.', {'n': x.sira}),
          r.primary,
        ),
      if (x.bekliyor && k?['not'] == 'kota')
        simgeli(
          Icons.hourglass_bottom_rounded,
          tx('Kotanın açılmasını bekliyor'),
          sari,
        ),
      if (x.bekliyor && k?['not'] == 'hasat')
        simgeli(
          Icons.hourglass_bottom_rounded,
          tx('Boşa gidecek kotayı bekliyor'),
        ),
      if (x.oncelikli && x.hal != PanoHali.bitti)
        simgeli(Icons.flag_rounded, tx('Öncelikli'), r.error),
      if (ekleyen != null)
        simgeli(
          Icons.auto_awesome_outlined,
          tx('{ajan} buldu', {'ajan': ajanKisaAdi(ekleyen)}),
          r.primary,
        ),
    ];
    final onaylar = x.is_?.onaylar ?? const [];
    final plan = x.is_?.plan;
    final ne = x.hal == PanoHali.calisiyor && !x.izin
        ? x.is_?.ne ?? tx('Çalışıyor')
        : null;
    final sonuc = x.hal != PanoHali.bitti
        ? ''
        : WidgetAkisi.sade('${k != null ? k['sonuc'] ?? '' : x.is_!.ne}')
              .trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: r.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: x.izin ? bekleyenRenk : r.outlineVariant,
            width: x.izin ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: GestureDetector(
          onSecondaryTapUp: menu == null
              ? null
              : (d) => menu!(d.globalPosition),
          onLongPressStart: menu == null
              ? null
              : (d) => menu!(d.globalPosition),
          child: InkWell(
            onTap: dokun,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AjanRozeti(ajan: x.ajan, boyut: 30),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              WidgetAkisi.sade(x.baslik),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: t.textTheme.titleSmall?.copyWith(
                                fontSize: 15,
                                height: 1.3,
                                color: x.hal == PanoHali.bitti
                                    ? r.onSurfaceVariant
                                    : r.onSurface,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Wrap(spacing: 10, runSpacing: 2, children: ust),
                          ],
                        ),
                      ),
                      if (x.hal == PanoHali.yapilacak && baslat != null)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: IconButton(
                            tooltip: tx('Başlat'),
                            onPressed: baslat,
                            style: IconButton.styleFrom(
                              fixedSize: const Size.square(38),
                              minimumSize: const Size.square(38),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              backgroundColor: r.primary.withValues(alpha: .14),
                              foregroundColor: r.primary,
                            ),
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 22,
                            ),
                          ),
                        ),
                      if (x.hal == PanoHali.bitti)
                        Icon(
                          x.hata
                              ? Icons.error_rounded
                              : Icons.check_circle_rounded,
                          size: 20,
                          color: x.hata ? r.error : yesil(context),
                          semanticLabel: x.hata ? tx('Olmadı') : tx('Bitti'),
                        ),
                    ],
                  ),
                  if (x.hal == PanoHali.yapilacak)
                    if (x.ayrinti case final a?) ...[
                      const SizedBox(height: 8),
                      Text(
                        a,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: kucuk,
                      ),
                    ],
                  if (sonuc.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      sonuc,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: kucuk.copyWith(
                        fontSize: 13,
                        color: x.hata ? r.error : null,
                      ),
                    ),
                  ],
                  if (ne != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            ne,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: kucuk.copyWith(
                              fontSize: 13,
                              color: r.primary,
                            ),
                          ),
                        ),
                        if (plan != null && plan.$2 > 0) ...[
                          const SizedBox(width: 8),
                          Text(
                            tx('{a}/{b} adım', {'a': plan.$1, 'b': plan.$2}),
                            style: kucuk,
                          ),
                        ],
                      ],
                    ),
                    if (plan != null && plan.$2 > 0) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: plan.$1 / plan.$2,
                          minHeight: 5,
                          backgroundColor: r.onSurface.withValues(alpha: .10),
                        ),
                      ),
                    ],
                  ],
                  if (x.izin && onaylar.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      izinMetni(onaylar.first),
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                      style: kucuk.copyWith(
                        fontSize: 13,
                        color: sari,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: bekleyenRenk,
                              foregroundColor: const Color(0xFF231400),
                              textStyle: t.textTheme.labelLarge,
                              minimumSize: const Size(0, 38),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            onPressed: gidiyor || karar == null
                                ? null
                                : () => karar!('izin'),
                            child: SiganYazi(
                              tx('İzin ver'),
                              style: dugmeYazisi,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 38),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            onPressed: gidiyor || karar == null
                                ? null
                                : () => karar!('red'),
                            child: SiganYazi(tx('Reddet'), style: dugmeYazisi),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
