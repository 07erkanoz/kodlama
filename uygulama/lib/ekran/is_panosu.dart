import 'package:flutter/material.dart';

import '../arayuz/is_satiri.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/is_durumu.dart';

/// İş panosu: bütün makinelerdeki işler tek listede. İzin bekleyenler üstte,
/// sonra çalışanlar (yöneten ve verdiği işler birlikte), en altta bitenler.
class IsPanosu extends StatefulWidget {
  const IsPanosu({super.key, required this.calisma, this.durum});
  final Calisma calisma;

  /// Açık çalışma alanınınki; yoksa pano kendisi izler.
  final IsDurumu? durum;

  @override
  State<IsPanosu> createState() => _IsPanosuState();
}

class _IsPanosuState extends State<IsPanosu> {
  Calisma get c => widget.calisma;
  late final _durum = widget.durum ?? IsDurumu(c);
  String? _makine;

  @override
  void dispose() {
    if (widget.durum == null) _durum.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tx('İş panosu'))),
    body: ListenableBuilder(
      listenable: _durum,
      builder: (context, _) {
        final hepsi = _durum.tablo.isler;
        final makineler = {for (final x in hepsi) x.makine: x.makineAdi};
        final secili = makineler.containsKey(_makine) ? _makine : null;
        final l = [
          for (final x in hepsi)
            if (secili == null || x.makine == secili) x,
        ];
        final bekleyen = l.where((x) => x.hal == IsHali.bekliyor).toList();
        // Yöneten bitmiş görünse de işleri sürüyorsa onlarla birlikte durur.
        final analar = {
          for (final x in l)
            if (x.suruyor) ?x.ana,
        };
        final suren = [
          for (final x in l)
            if (x.suruyor ||
                (analar.contains(x.kimlik) && x.hal != IsHali.bekliyor))
              x,
        ];
        final biten = [
          for (final x in l)
            if (!suren.contains(x) && !bekleyen.contains(x)) x,
        ];
        Widget satir(AjanIsi x, bool alt) => IsSatiri(
          key: ValueKey(x.kimlik),
          calisma: c,
          is_: x,
          icerlek: alt,
          makineGoster: makineler.length > 1 && secili == null,
          dokun: x.ozet == null ? null : () => isiAc(context, c, x),
          ac: (x) => isiAc(context, c, x),
        );
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                8,
                4,
                8,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                if (makineler.length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        ChoiceChip(
                          label: Text(tx('Hepsi')),
                          selected: secili == null,
                          onSelected: (_) => setState(() => _makine = null),
                        ),
                        for (final m in makineler.entries)
                          ChoiceChip(
                            label: Text(m.value),
                            selected: secili == m.key,
                            onSelected: (_) => setState(() => _makine = m.key),
                          ),
                      ],
                    ),
                  ),
                if (l.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 72),
                    child: Text(
                      tx('Şu an çalışan ajan yok'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (bekleyen.isNotEmpty) _Baslik(tx('İzin bekleyenler')),
                for (final x in bekleyen) satir(x, false),
                if (suren.isNotEmpty) _Baslik(tx('Çalışanlar')),
                for (final (x, alt) in isSirasi(suren)) satir(x, alt),
                if (biten.isNotEmpty) _Baslik(tx('Yeni bitenler')),
                for (final (x, alt) in isSirasi(biten)) satir(x, alt),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _Baslik extends StatelessWidget {
  const _Baslik(this.metin);
  final String metin;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 18, 12, 4),
    child: Text(
      metin,
      style: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}
