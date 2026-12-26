import 'dart:math';

import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../arayuz/tema.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import 'oturum_listesi.dart' show KotaSinirlari;

/// Kullanım: güncel kota pencereleri, son günlerin tur/jeton grafiği ve
/// toplamlar (oturum kayıtlarından; Claude'un maliyeti API karşılığıdır).
class KullanimEkrani extends StatefulWidget {
  const KullanimEkrani({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<KullanimEkrani> createState() => _KullanimEkraniState();
}

/// Verisi olan ajanlar, hep aynı sırayla.
List<String> _ajanlariBul(List<Map<String, dynamic>> gunler) {
  const sira = ['claude', 'codex', 'gemini', 'opencode', 'agy'];
  final var_ = {
    for (final g in gunler)
      for (final e in g.entries)
        if (e.value is Map) e.key,
  };
  if (var_.isEmpty) return const ['claude', 'codex'];
  return [
    ...sira.where(var_.contains),
    ...var_.where((a) => !sira.contains(a)),
  ];
}

/// Ajanın bildirdiği jeton. Bildirmediği tur sıfır harcamış sayılmaz.
String _jetonYazi(num jeton, num bilinmeyen, num tur) => tur == 0
    ? '0'
    : jeton == 0
    ? tx('bilinmiyor')
    : bilinmeyen > 0
    ? '≥ ${_kisaSayi(jeton)}'
    : _kisaSayi(jeton);

class _KullanimEkraniState extends State<KullanimEkrani> {
  late Future<Map<String, dynamic>> _veri = _yukle();
  String _olcu = 'jeton'; // jeton | tur | sure

  Future<Map<String, dynamic>> _yukle() =>
      widget.calisma.istemci.iste('kullanim', {'gun': 30});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tx('Kullanım')),
        actions: [
          IconButton(
            tooltip: tx('Yenile'),
            onPressed: () {
              widget.calisma.kotaYenile();
              setState(() => _veri = _yukle());
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder(
        future: _veri,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('${snap.error}'));
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final d = snap.data!;
          final gunler = [
            for (final g in d['gunler'] as List)
              (g as Map).cast<String, dynamic>(),
          ];
          final ajanlar = _ajanlariBul(gunler);
          final isler = [
            for (final i in (d['isler'] as List?) ?? const [])
              (i as Map).cast<String, dynamic>(),
          ];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.calisma.guncelKotalar.isNotEmpty) ...[
                Text(tx('Kullanım sınırları'), style: t.textTheme.titleSmall),
                const SizedBox(height: 8),
                KotaSinirlari(calisma: widget.calisma),
                const SizedBox(height: 16),
              ],
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tx('Son 14 gün'),
                      style: t.textTheme.titleSmall,
                    ),
                  ),
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                    segments: [
                      ButtonSegment(value: 'jeton', label: Text(tx('Jeton'))),
                      ButtonSegment(value: 'tur', label: Text(tx('Tur'))),
                      ButtonSegment(value: 'sure', label: Text(tx('Süre'))),
                    ],
                    selected: {_olcu},
                    onSelectionChanged: (s) => setState(() => _olcu = s.first),
                  ),
                ],
              ),
              Text(
                tx(
                  'Yalnız Atölye\'nin {m} üzerindeki sohbetleri. Yukarıdaki '
                  'sınırlar hesabının tamamıdır: Claude Desktop, terminal ve '
                  'öteki cihazlardaki kullanım da oraya yazılır.',
                  {'m': widget.calisma.kopruEtiketi},
                ),
                style: t.textTheme.bodySmall?.copyWith(
                  color: r.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              _Grafik(gunler: gunler, ajanlar: ajanlar, olcu: _olcu),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  for (final a in ajanlar)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: Tema.ajanRengi(a),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(ajanAdi(a), style: t.textTheme.labelSmall),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 20),
              if (isler.isNotEmpty) ...[
                _Isler(isler: isler),
                const SizedBox(height: 20),
              ],
              _Toplamlar(gunler: gunler, ajanlar: ajanlar),
            ],
          );
        },
      ),
    );
  }
}

num _deger(Map? a, String olcu) => switch (olcu) {
  'tur' => (a?['tur'] as num?) ?? 0,
  'sure' => ((a?['sure'] as num?) ?? 0) / 60000, // dakika
  _ => (a?['jeton'] as num?) ?? 0,
};

String _kisaSayi(num n) => n >= 1e6
    ? '${(n / 1e6).toStringAsFixed(1)}M'
    : n >= 1e3
    ? tx('{n}B', {'n': (n / 1e3).toStringAsFixed(n >= 1e4 ? 0 : 1)})
    : n.toStringAsFixed(n is int || n >= 10 ? 0 : 1);

/// Günlük yığılmış çubuklar (ajan başına bir renk).
class _Grafik extends StatelessWidget {
  const _Grafik({
    required this.gunler,
    required this.ajanlar,
    required this.olcu,
  });
  final List<String> ajanlar;
  final List<Map<String, dynamic>> gunler;
  final String olcu;

  String _yazi(Map? a, num deger) => olcu == 'jeton'
      ? _jetonYazi(
          deger,
          (a?['bilinmeyen'] as num?) ?? 0,
          (a?['tur'] as num?) ?? 0,
        )
      : _kisaSayi(deger);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final bugun = DateTime.now();
    final gunListesi = [
      for (var i = 13; i >= 0; i--)
        DateTime(bugun.year, bugun.month, bugun.day - i),
    ];
    String anahtar(DateTime g) =>
        '${g.year}-${g.month.toString().padLeft(2, '0')}-${g.day.toString().padLeft(2, '0')}';
    final bul = {for (final g in gunler) g['gun'] as String: g};
    final degerler = [
      for (final g in gunListesi)
        [for (final a in ajanlar) _deger(bul[anahtar(g)]?[a] as Map?, olcu)],
    ];
    final enBuyuk = degerler
        .map((x) => x.fold<num>(0, (a, b) => a + b))
        .fold<num>(0, max);
    const yukseklik = 140.0;
    return SizedBox(
      height: yukseklik + 34,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < gunListesi.length; i++)
            Expanded(
              child: Tooltip(
                message:
                    '${gunListesi[i].day}.${gunListesi[i].month} · '
                    '${[for (var j = 0; j < ajanlar.length; j++) '${ajanAdi(ajanlar[j])}: ${_yazi(bul[anahtar(gunListesi[i])]?[ajanlar[j]] as Map?, degerler[i][j])}'].join(' · ')}',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      for (var j = ajanlar.length - 1; j >= 0; j--)
                        Container(
                          height: enBuyuk == 0
                              ? 0
                              : yukseklik * degerler[i][j] / enBuyuk,
                          decoration: BoxDecoration(
                            color: Tema.ajanRengi(ajanlar[j]),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      if (enBuyuk == 0 || degerler[i].every((x) => x == 0))
                        Container(height: 2, color: r.surfaceContainerHighest),
                      const SizedBox(height: 4),
                      Text(
                        '${gunListesi[i].day}',
                        style: t.textTheme.labelSmall?.copyWith(
                          color: r.onSurfaceVariant,
                          fontSize: 10,
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Map<String, String> get _parcalar => {
  'giris': tx('Yeni giriş'),
  'onbellek_okuma': tx('Önbellek'),
  'onbellek_yazma': tx('Önb. yazma'),
  'cikis': tx('Çıkış'),
  'akil': tx('Akıl'),
};

Map<String, String> get _roller => {
  'ana': tx('Ana iş'),
  'inceleme': tx('İnceleme'),
  'yan': tx('Yan oturum'),
  'yanki': 'Yankı',
  'ses': tx('Sesli konuşma'),
};

/// En çok harcayan sohbetler: jeton asıl işe mi, incelemeye mi, sese mi gitti.
class _Isler extends StatefulWidget {
  const _Isler({required this.isler});
  final List<Map<String, dynamic>> isler;

  @override
  State<_Isler> createState() => _IslerState();
}

class _IslerState extends State<_Isler> {
  bool _hepsi = false;
  static const _ilk = 6;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final soluk = t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant);
    final turler = {
      ..._roller,
      'yeniden': tx('Yeniden deneme'),
      'ozet': tx('Konuşma özeti'),
    };
    num sayi(Map m, String a) => (m[a] as num?) ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tx('En çok harcayan işler · 30 gün'),
          style: t.textTheme.titleSmall,
        ),
        for (final i in _hepsi ? widget.isler : widget.isler.take(_ilk))
          () {
            final dagilim = (i['turler'] as Map? ?? const {});
            final parcalar = [
              for (final e in turler.entries)
                if (dagilim[e.key] case final Map x)
                  '${e.value} ${_jetonYazi(sayi(x, 'jeton'), sayi(x, 'bilinmeyen'), 1)}',
            ];
            final baslik = '${i['baslik'] ?? ''}'.trim();
            final maliyet = i['maliyet'] as num?;
            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          i['id'] == ''
                              ? tx('Silinen sohbetler')
                              : baslik.isEmpty
                              ? tx('Adsız sohbet')
                              : baslik,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodyMedium,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        [
                          _jetonYazi(
                            sayi(i, 'jeton'),
                            sayi(i, 'bilinmeyen'),
                            1,
                          ),
                          if (maliyet != null && maliyet > 0)
                            '\$${maliyet.toStringAsFixed(2)}',
                        ].join(' · '),
                        style: t.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      ((i['ajanlar'] as List?) ?? const [])
                          .map((a) => ajanAdi('$a'))
                          .join(', '),
                      ...parcalar,
                      if (sayi(i, 'yeni') > 0)
                        tx('önbellek dışı {n}', {
                          'n': _kisaSayi(sayi(i, 'yeni')),
                        }),
                    ].join(' · '),
                    style: soluk,
                  ),
                ],
              ),
            );
          }(),
        if (widget.isler.length > _ilk)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() => _hepsi = !_hepsi),
              child: Text(_hepsi ? tx('Daha az göster') : tx('Hepsini göster')),
            ),
          ),
      ],
    );
  }
}

class _Toplamlar extends StatelessWidget {
  const _Toplamlar({required this.gunler, required this.ajanlar});
  final List<String> ajanlar;
  final List<Map<String, dynamic>> gunler;

  Map<String, num> _topla(String ajan, int gun) {
    final sinir = DateTime.now().subtract(Duration(days: gun));
    final out = <String, num>{
      'tur': 0,
      'jeton': 0,
      'sure': 0,
      'maliyet': 0,
      'bilinmeyen': 0,
      for (final k in _parcalar.keys) k: 0,
    };
    for (final g in gunler) {
      final tarih = DateTime.tryParse(g['gun'] as String? ?? '');
      if (tarih == null || tarih.isBefore(sinir)) continue;
      final a = g[ajan] as Map?;
      if (a == null) continue;
      for (final k in out.keys.toList()) {
        out[k] = out[k]! + ((a[k] as num?) ?? 0);
      }
      // rol başına jeton: rol_ana, rol_inceleme, rol_yan, rol_yanki
      for (final e in ((a['roller'] as Map?) ?? const {}).entries) {
        final k = 'rol_${e.key}';
        out[k] = (out[k] ?? 0) + ((e.value as num?) ?? 0);
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final baslik = t.textTheme.labelSmall?.copyWith(
      color: r.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );
    Widget hucre(String s, {TextStyle? stil}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Text(s, style: stil ?? t.textTheme.bodySmall),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tx('Toplamlar'), style: t.textTheme.titleSmall),
        const SizedBox(height: 8),
        Table(
          columnWidths: const {0: FlexColumnWidth(1.6)},
          border: TableBorder(
            horizontalInside: BorderSide(color: r.outlineVariant),
          ),
          children: [
            TableRow(
              children: [
                hucre('', stil: baslik),
                hucre(tx('Tur'), stil: baslik),
                hucre(tx('Jeton'), stil: baslik),
                hucre(tx('Süre'), stil: baslik),
                hucre(tx('Maliyet'), stil: baslik),
              ],
            ),
            for (final gun in [7, 30])
              for (final a in ajanlar)
                () {
                  final x = _topla(a, gun);
                  final dk = (x['sure']! / 60000).round();
                  return TableRow(
                    children: [
                      hucre(
                        tx('{ajan} · {n} gün', {'ajan': ajanAdi(a), 'n': gun}),
                      ),
                      hucre('${x['tur']}'),
                      hucre(
                        _jetonYazi(x['jeton']!, x['bilinmeyen']!, x['tur']!),
                      ),
                      hucre(
                        dk >= 60
                            ? tx('{sa} sa {dk} dk', {
                                'sa': dk ~/ 60,
                                'dk': dk % 60,
                              })
                            : tx('{dk} dk', {'dk': dk}),
                      ),
                      hucre(
                        x['maliyet']! > 0
                            ? '\$${x['maliyet']!.toStringAsFixed(2)}'
                            : '—',
                      ),
                    ],
                  );
                }(),
          ],
        ),
        const SizedBox(height: 16),
        Text(tx('Jetonun dağılımı · 30 gün'), style: t.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          tx(
            'Önbellekten okunan giriş çok ucuzdur ve toplamı şişirir; ajanları '
            'karşılaştırırken yeni giriş ve çıkışa bak. Boş hücre: sağlayıcı '
            'bildirmiyor ya da bu sürümden önceki turlar.',
          ),
          style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        Table(
          columnWidths: const {0: FlexColumnWidth(1.3)},
          border: TableBorder(
            horizontalInside: BorderSide(color: r.outlineVariant),
          ),
          children: [
            TableRow(
              children: [
                hucre('', stil: baslik),
                for (final ad in _parcalar.values) hucre(ad, stil: baslik),
              ],
            ),
            for (final a in ajanlar)
              () {
                final x = _topla(a, 30);
                return TableRow(
                  children: [
                    hucre(ajanAdi(a)),
                    for (final k in _parcalar.keys)
                      hucre(x[k]! > 0 ? _kisaSayi(x[k]!) : '—'),
                  ],
                );
              }(),
          ],
        ),
        const SizedBox(height: 10),
        for (final a in ajanlar)
          () {
            final x = _topla(a, 30);
            final roller = [
              for (final e in _roller.entries)
                if ((x['rol_${e.key}'] ?? 0) > 0)
                  '${e.value} ${_kisaSayi(x['rol_${e.key}']!)}',
            ];
            if (roller.length < 2) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${ajanAdi(a)}: ${roller.join(' · ')}',
                style: t.textTheme.bodySmall,
              ),
            );
          }(),
        const SizedBox(height: 8),
        Text(
          tx(
            'Claude\'un maliyeti API fiyatıyla karşılığıdır; abonelikte ayrıca ödenmez. '
            'Öteki ajanlar maliyet bildirmez. "≥": bazı turların jetonu bildirilmedi, '
            'gerçek sayı daha yüksek. Silinen sohbetler ve Gemini\'nin sesi köprü '
            '0.69\'dan itibaren sayılır.',
          ),
          style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
        ),
      ],
    );
  }
}
