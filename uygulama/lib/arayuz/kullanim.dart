import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../ekran/kullanim_ekrani.dart';
import '../model/calisma.dart';
import '../model/kota.dart';
import 'ortak.dart';

/// Kullanım sınırları, yalnız bağlı köprünün hesapları: sol menünün altındaki
/// özet, oradan (ya da üst çubuktaki halkadan) açılan panel ve kullanım
/// sayfası. Başka makinelerin sınırları burada gösterilmez.

String _ad(String ajan) => ajan == 'claude' ? 'Claude' : ajanAdi(ajan);

Color kotaRengi(ColorScheme r, int yuzde) => yuzde >= 90
    ? r.error
    : yuzde >= 70
    ? const Color(0xFFF59E0B)
    : r.primary;

Color _yaziRengi(ColorScheme r, int yuzde) => yuzde < 70
    ? r.onSurface
    : yuzde < 90 && r.brightness == Brightness.light
    ? const Color(0xFFB45309) // turuncu yazı açık zeminde okunmuyordu
    : kotaRengi(r, yuzde);

Widget _cubuk(ColorScheme r, int yuzde, double boy) => ClipRRect(
  borderRadius: BorderRadius.circular(boy),
  child: LinearProgressIndicator(
    value: yuzde / 100,
    minHeight: boy,
    color: kotaRengi(r, yuzde),
    backgroundColor: r.onSurface.withValues(alpha: .10),
  ),
);

/// "2 sa 6 dk sonra yenilenir"; zamanı bilinmiyorsa ya da geçtiyse null.
String? _yenilenir(Map p) {
  final s = p['sifirlanma'] as num?;
  if (s == null || s <= 0) return null;
  final d = DateTime.fromMillisecondsSinceEpoch(s.toInt() * 1000)
      .difference(DateTime.now());
  if (d.isNegative) return null;
  final z = d.inHours >= 24
      ? tx('{g} g {s} sa', {'g': d.inDays, 's': d.inHours % 24})
      : d.inHours >= 1
      ? tx('{s} sa {d} dk', {'s': d.inHours, 'd': d.inMinutes % 60})
      : tx('{d} dk', {'d': d.inMinutes});
  return tx('{z} sonra yenilenir', {'z': z});
}

/// Sol menünün altı: her ajana tek satır, en dolu sınırı.
class KullanimOzeti extends StatelessWidget {
  const KullanimOzeti({super.key, required this.calisma, required this.ac});
  final Calisma calisma;
  final VoidCallback ac;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final k = calisma.guncelKotalar;
    final olcek = MediaQuery.textScalerOf(context);
    final koyu = r.brightness == Brightness.dark;
    return Material(
      color: Colors.white.withValues(alpha: koyu ? .06 : .6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: r.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: ac,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tx('Kullanım'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        letterSpacing: 0,
                        fontWeight: FontWeight.w600,
                        color: r.onSurface,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: r.onSurfaceVariant,
                  ),
                ],
              ),
              for (final a in kotaSirasi(k))
                if (enDoluKota(k, a) case final p?)
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    // Çok büyük yazıda adlar çubuğa yer bırakır.
                    child: LayoutBuilder(
                      builder: (context, yer) => Row(
                        children: [
                          SizedBox(
                            width: math.min(
                              olcek.scale(72),
                              yer.maxWidth * .45,
                            ),
                            child: Text(
                              _ad(a),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                letterSpacing: 0,
                                color: r.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Expanded(child: _cubuk(r, kotaYuzdesi(p), 5)),
                          SizedBox(
                            width: math.min(olcek.scale(40), yer.maxWidth * .3),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerEnd,
                              child: Text(
                                tx('%{n}', {'n': kotaYuzdesi(p)}),
                                style: TextStyle(
                                  fontSize: 12,
                                  letterSpacing: 0,
                                  fontWeight: FontWeight.w600,
                                  color: _yaziRengi(r, kotaYuzdesi(p)),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bütün sınırlar, her ajan kendi kartında.
class KullanimKartlari extends StatelessWidget {
  const KullanimKartlari({super.key, required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: calisma,
    builder: (context, _) {
      final r = Theme.of(context).colorScheme;
      final k = calisma.guncelKotalar;
      final ajanlar = kotaSirasi(k);
      final gri = TextStyle(
        fontSize: 12,
        letterSpacing: 0,
        color: r.onSurfaceVariant,
      );
      // En eski okunan ajan: "güncel" sanılıp yanıltmasın.
      final okundu = ajanlar
          .map((a) => kotaOkundu(k[a]))
          .where((z) => z > 0)
          .fold<num?>(null, (t, z) => t == null || z < t ? z : t);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final a in ajanlar)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              decoration: BoxDecoration(
                color: r.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: r.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      AjanRozeti(ajan: a, boyut: 26),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _ad(a),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            letterSpacing: 0,
                            fontWeight: FontWeight.w600,
                            color: r.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                  for (final p in k[a]!.whereType<Map>()) _sinir(r, gri, p),
                ],
              ),
            ),
          if (calisma.kotaOkunuyor || okundu != null)
            Text(
              calisma.kotaOkunuyor
                  ? tx('Okunuyor…')
                  : tx('Okundu: {z}', {'z': goreliZaman(okundu)}),
              style: gri,
            ),
        ],
      );
    },
  );

  Widget _sinir(ColorScheme r, TextStyle gri, Map p) {
    final n = kotaYuzdesi(p);
    final kalan = _yenilenir(p);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${p['ad']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    letterSpacing: 0,
                    color: r.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                tx('%{n}', {'n': n}),
                style: TextStyle(
                  fontSize: 13.5,
                  letterSpacing: 0,
                  fontWeight: FontWeight.w600,
                  color: _yaziRengi(r, n),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _cubuk(r, n, 6),
          if (kalan != null) ...[
            const SizedBox(height: 4),
            Text(kalan, style: gri),
          ],
        ],
      ),
    );
  }
}

/// Kullanım paneli: dar ekranda alttan, geniş ekranda ortada açılır.
Future<void> kullanimAc(BuildContext context, Calisma c) {
  final genis = MediaQuery.sizeOf(context).width >= 600;
  final panel = _KullanimPaneli(calisma: c, ustBosluk: genis ? 18 : 0);
  if (genis) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: panel,
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => panel,
  );
}

class _KullanimPaneli extends StatelessWidget {
  const _KullanimPaneli({required this.calisma, required this.ustBosluk});
  final Calisma calisma;
  final double ustBosluk;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ListenableBuilder(
      listenable: calisma,
      builder: (context, _) {
        final c = calisma;
        final r = Theme.of(context).colorScheme;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(18, ustBosluk, 18, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx('Kullanım'),
                          style: TextStyle(
                            fontSize: 18,
                            letterSpacing: 0,
                            fontWeight: FontWeight.w700,
                            color: r.onSurface,
                          ),
                        ),
                        Text(
                          tx('Bağlı köprü: {ad}', {
                            'ad': c.makineAdi(c.etkinMakine),
                          }),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            letterSpacing: 0,
                            color: r.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (c.yetenek('kota_oku'))
                    IconButton(
                      tooltip: tx('Yenile'),
                      onPressed: c.kotaOkunuyor ? null : c.kotaYenile,
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              KullanimKartlari(calisma: c),
              if (c.yetenek('kullanim'))
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () {
                      final gezgin = Navigator.of(context)..pop();
                      gezgin.push(
                        MaterialPageRoute(
                          builder: (_) => KullanimEkrani(calisma: c),
                        ),
                      );
                    },
                    icon: const Icon(Icons.bar_chart_rounded, size: 18),
                    label: Text(tx('Kullanım ayrıntıları')),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}
