import 'package:flutter/material.dart';

import '../arayuz/kurulum_parcalari.dart';
import '../dil/dil.dart';

/// Bu cihazdaki Linux'a kurulabilen bir geliştirme aracı; paketleri
/// assets/yerel/arac.sh'tadır. [mb]: inen yaklaşık boyut.
typedef GelistirmeAraci = ({
  String id,
  IconData simge,
  String ad,
  String ne,
  String icerik,
  int mb,
});

List<GelistirmeAraci> get gelistirmeAraclari => [
  (
    id: 'web',
    simge: Icons.language_rounded,
    ad: tx('Web sitesi'),
    ne: tx('Site ve web uygulaması'),
    icerik: 'pnpm, Yarn, TypeScript',
    mb: 22,
  ),
  (
    id: 'python',
    simge: Icons.data_object_rounded,
    ad: 'Python',
    ne: tx('Betik, otomasyon, yapay zekâ'),
    icerik: 'pip, uv, virtualenv',
    mb: 117,
  ),
  (
    id: 'java',
    simge: Icons.coffee_outlined,
    ad: 'Java',
    ne: tx('Java ve Kotlin programları'),
    icerik: 'JDK, Gradle, Maven',
    mb: 545,
  ),
  (
    id: 'go',
    simge: Icons.bolt_outlined,
    ad: 'Go',
    ne: tx('Sunucu ve komut satırı programı'),
    icerik: 'Go',
    mb: 42,
  ),
  (
    id: 'rust',
    simge: Icons.settings_outlined,
    ad: 'Rust',
    ne: tx('Hızlı ve güvenli programlar'),
    icerik: 'Rust, Cargo',
    mb: 158,
  ),
  (
    id: 'c',
    simge: Icons.memory_rounded,
    ad: 'C / C++',
    ne: tx('Sistem programı, derleme'),
    icerik: 'GCC, Make, CMake, GDB',
    mb: 110,
  ),
  (
    id: 'php',
    simge: Icons.dns_outlined,
    ad: 'PHP',
    ne: tx('PHP ile site'),
    icerik: 'PHP, Composer',
    mb: 6,
  ),
  (
    id: 'veri',
    simge: Icons.storage_rounded,
    ad: tx('Veritabanı'),
    ne: tx('Veri saklama ve sorgulama'),
    icerik: tx('SQLite, PostgreSQL, MariaDB istemcisi'),
    mb: 67,
  ),
  (
    id: 'medya',
    simge: Icons.movie_outlined,
    ad: tx('Ses, video, resim'),
    ne: tx('Dönüştürme ve düzenleme'),
    icerik: 'FFmpeg, ImageMagick, Pillow',
    mb: 91,
  ),
  (
    id: 'belge',
    simge: Icons.picture_as_pdf_outlined,
    ad: tx('Belge ve PDF'),
    ne: tx('PDF hazırlama ve okuma'),
    icerik: 'Typst, Poppler',
    mb: 28,
  ),
];

/// "Web sitesi, Python".
String aracAdlari(Iterable<String> ids) => [
  for (final a in gelistirmeAraclari)
    if (ids.contains(a.id)) a.ad,
].join(', ');

int aracBoyu(Iterable<String> ids) => [
  for (final a in gelistirmeAraclari)
    if (ids.contains(a.id)) a.mb,
].fold(0, (a, b) => a + b);

/// Geliştirme araçlarının açıklamalı listesi. Seçilenlerle kapanır,
/// vazgeçilirse null. [kurulu] olanlar seçilemez, "Kuruldu" yazar.
class AracSecimi extends StatefulWidget {
  const AracSecimi({
    super.key,
    required this.secili,
    this.kurulu = const {},
    required this.dugme,
  });
  final Set<String> secili, kurulu;
  final String dugme;

  @override
  State<AracSecimi> createState() => _AracSecimiState();
}

class _AracSecimiState extends State<AracSecimi> {
  late final _secili = {...widget.secili};

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final not = TextStyle(
      fontSize: 14.5,
      height: 1.5,
      color: r.onSurfaceVariant,
    );
    Widget satir(GelistirmeAraci a) {
      final var_ = widget.kurulu.contains(a.id);
      return SecimSatiri(
        simge: Icon(a.simge, color: r.onSurfaceVariant),
        baslik: a.ad,
        alt: '${a.ne}\n${a.icerik} ·\u00a0${a.mb}\u00a0MB',
        secili: var_ ? null : _secili.contains(a.id),
        son: var_ ? TamamYazisi(tx('Kuruldu')) : null,
        dokun: var_
            ? null
            : () => setState(() => _secili.remove(a.id) || _secili.add(a.id)),
      );
    }

    final l = gelistirmeAraclari, orta = (l.length + 1) ~/ 2;
    return Scaffold(
      appBar: AppBar(title: Text(tx('Geliştirme araçları'))),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, k) {
            final olcek = MediaQuery.textScalerOf(context).scale(1);
            final iki = k.maxWidth >= 760 * olcek;
            return Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      iki ? 40 : 20,
                      18,
                      iki ? 40 : 20,
                      12,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              tx(
                                'Ajanların yazdığı projeyi bu cihazda '
                                'çalıştırmak için gerekir. Emin değilsen boş '
                                'bırak, sonra da ekleyebilirsin.',
                              ),
                              style: not,
                            ),
                            const SizedBox(height: 16),
                            kurulumKolonlari(
                              iki,
                              [for (final a in l.take(orta)) satir(a)],
                              [for (final a in l.skip(orta)) satir(a)],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              tx(
                                'Python, Git ve Node.js zaten gelir. Android '
                                've Flutter uygulaması için bilgisayarındaki '
                                'köprüyü kullan. Boyutlar yaklaşıktır.',
                              ),
                              style: not,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    iki ? 40 : 20,
                    10,
                    iki ? 40 : 20,
                    16,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _secili.isEmpty
                              ? tx('Seçilen araç yok')
                              : tx('{n} araç · yaklaşık {b} MB', {
                                  'n': _secili.length,
                                  'b': aracBoyu(_secili),
                                }),
                          style: not,
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        style: buyukDugme(context),
                        onPressed: widget.kurulu.isNotEmpty && _secili.isEmpty
                            ? null
                            : () => Navigator.pop(context, _secili),
                        child: Text(widget.dugme),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
