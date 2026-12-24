import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/kota.dart';
import '../model/widget_yoneticisi.dart';
import '../servis/bildirim.dart';

/// Widget seçicideki türler ve başlangıçta ne gösterdikleri (AtolyeWidget.kt
/// ile aynı: verilmeyen ayar oradaki varsayılanı alır).
const _turler = {
  'kucuk': ('Küçük', Icons.crop_square_rounded, Size(160, 170)),
  'buyuk': ('Ayrıntılı', Icons.view_agenda_outlined, Size(340, 300)),
  'kota': ('Kullanım', Icons.donut_large_rounded, Size(230, 150)),
  'dugme': ('Kısayollar', Icons.apps_rounded, Size(340, 72)),
  'akis': ('Akış', Icons.subject_rounded, Size(340, 180)),
};
const _bolumler = {
  'ozet': 'Özet: kaç ajan çalışıyor',
  'onay': 'Onay kartı',
  'liste': 'Sohbetler',
  'kota': 'Kullanım sınırları',
  'dugmeler': 'Düğmeler',
};
const _dugmeler = {
  'konus': ('Konuş', Icons.mic_none),
  'yeni': ('Yeni', Icons.add),
  'ara': ('Ara', Icons.search),
  'masaustu': ('Bilgisayar', Icons.desktop_windows_outlined),
  'terminal': ('Terminal', Icons.terminal),
  'kota': ('Kullanım', Icons.bar_chart),
  'yenile': ('Yenile', Icons.refresh),
};
const _temalar = {
  'koyu': ('Koyu', Color(0xFF14141C)),
  'siyah': ('Siyah', Color(0xFF000000)),
  'gece': ('Gece mavisi', Color(0xFF0F1C33)),
  'acik': ('Açık', Color(0xFFFAFAFC)),
  'sistem': ('Sistem', null),
  'duvar': ('Duvar kâğıdı', null),
};

/// Kayıttaki ad → görünen ad ve önizlemesinin yazı tipi. Android'in kendi
/// yazı tipleri: her telefonda vardır.
const _yaziTipleri = {
  'sistem': ('Sistem', null),
  'dar': ('Dar', 'sans-serif-condensed'),
  'serif': ('Serif', 'serif'),
  'mono': ('Eş aralıklı', 'monospace'),
};
const _vurgular = [
  0xFF8B8CF8,
  0xFF4C9AFF,
  0xFF22B8CF,
  0xFF10B981,
  0xFFF5B83D,
  0xFFF0803C,
  0xFFEF5D6C,
  0xFFE36BC0,
];

/// Yalnız özet widget'larının içeriği genel ayarı izler; ötekiler genelden
/// yalnız görünümü alır (AtolyeWidget.kt, Veri.ayar).
const _turunKendi = [
  'bolumler',
  'haric',
  'baslik',
  'dugmeler',
  'kotaBicim',
  'kotaHepsi',
  'dokun',
];

/// Ana ekran widget'larının ayarları: hepsi birden ya da her biri ayrı.
/// Önizleme widget'ın kendi çizimidir; her değişiklik ana ekrana hemen gider.
class WidgetAyarlari extends StatefulWidget {
  const WidgetAyarlari({super.key, required this.calisma, this.kimlik});
  final Calisma calisma;

  /// Bu widget'ın ayarıyla açılır (ana ekranda "ayarla" denince).
  final int? kimlik;

  @override
  State<WidgetAyarlari> createState() => _WidgetAyarlariState();
}

class _WidgetAyarlariState extends State<WidgetAyarlari>
    with WidgetsBindingObserver {
  List<Map<String, dynamic>>? _widgetlar;
  late int? _secili = widget.kimlik;

  Calisma get c => widget.calisma;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bak();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Başlatıcıdan ("ana ekrana ekle", boyutlandırma) dönünce yeniden bak.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _bak();
  }

  Future<void> _bak() async {
    final w = await Bildirim.widgetListe();
    if (!mounted) return;
    setState(() => _widgetlar = w);
    // Ana ekrandan kaldırılanların ayarı da gider.
    final hepsi = c.ayarlar.widgetAyarlari;
    final duran = {'genel', for (final x in w) '${x['kimlik']}'};
    if (w.isNotEmpty && hepsi.keys.any((k) => !duran.contains(k))) {
      c.ayarlar.widgetAyarlari = {
        for (final e in hepsi.entries)
          if (duran.contains(e.key)) e.key: e.value,
      };
    }
  }

  Map<String, dynamic>? get _widget =>
      _widgetlar?.where((w) => w['kimlik'] == _secili).firstOrNull;
  String get _tur => _widget?['tur'] as String? ?? 'buyuk';
  bool get _ozetTuru => _tur == 'kucuk' || _tur == 'buyuk';
  bool get _dar =>
      _widget != null && ((_widget!['gen'] as num?) ?? 340).toDouble() < 200;

  /// Seçili widget'ın geçerli ayarı (kendi ayarı yoksa genel).
  Map<String, dynamic> get _ayar {
    final hepsi = c.ayarlar.widgetAyarlari;
    final genel = hepsi['genel'] ?? const <String, dynamic>{};
    if (_widget == null) return {...genel};
    return {
      ...hepsi['$_secili'] ??
          {
            for (final e in genel.entries)
              if (_ozetTuru || !_turunKendi.contains(e.key)) e.key: e.value,
          },
    };
  }

  void _yaz(Map<String, dynamic> degisen) {
    final yeni = {..._ayar, ...degisen}..removeWhere((_, v) => v == null);
    setState(
      () => c.ayarlar.widgetAyarlari = {
        ...c.ayarlar.widgetAyarlari,
        _widget == null ? 'genel' : '$_secili': yeni,
      },
    );
    WidgetYoneticisi.ornek?.guncelle();
  }

  void _geneleDon() {
    setState(
      () =>
          c.ayarlar.widgetAyarlari = c.ayarlar.widgetAyarlari
            ..remove('$_secili'),
    );
    WidgetYoneticisi.ornek?.guncelle();
  }

  // --- geçerli değerler (AtolyeWidget.kt'deki varsayılanlar)

  List<String> _dizi(Map a, String ad, List<String> yoksa) =>
      (a[ad] as List?)?.cast<String>() ?? yoksa;

  List<String> _acikBolumler(Map a) => _dizi(a, 'bolumler', [
    for (final b
        in _tur == 'kota'
            ? const ['kota']
            : _tur == 'dugme'
            ? const ['dugmeler']
            : _tur == 'akis'
            ? const <String>[]
            : _dar
            ? const ['ozet', 'dugmeler']
            : const ['onay', 'liste', 'kota', 'dugmeler'])
      if (!_dizi(a, 'haric', const []).contains(b)) b,
  ]);

  List<String> _acikDugmeler(Map a) => _dizi(
    a,
    'dugmeler',
    _tur == 'dugme'
        ? const ['konus', 'yeni', 'masaustu', 'terminal']
        : _dar
        ? const ['konus', 'yeni']
        : const ['konus', 'yeni', 'ara'],
  );

  List<String> _komutlar(Map a) => _dizi(a, 'komutlar', [
    tx('Devam et'),
    tx('Testleri çalıştır'),
    tx('Özetle'),
  ]);

  Future<void> _ekle(String tur) async {
    final ok = await Bildirim.widgetEkle(tur);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tx(
              'Başlatıcın bunu desteklemiyor. Ana ekranda boş bir yere uzun bas › '
              'Widget\'lar › Atölye.',
            ),
          ),
        ),
      );
    }
  }

  /// Widget'ı yerinde başka türe çevirir: kaldırıp yeniden eklemek gerekmez,
  /// "ana ekrana ekle"yi bilmeyen başlatıcıda da çalışır.
  Future<void> _turYap(Map<String, dynamic> w, String tur) async {
    final kimlik = w['kimlik'] as int;
    final eski = w['tur'] as String;
    setState(() => _secili = kimlik);
    if (eski == tur) return;
    await Bildirim.widgetTur(kimlik, tur);
    await WidgetYoneticisi.ayarlariAl(c);
    await _bak();
    WidgetYoneticisi.ornek?.guncelle();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tx('Ana ekran widget\'ı'))),
    body: ListenableBuilder(
      listenable: Listenable.merge([
        c,
        if (WidgetYoneticisi.ornek case final y?) ...[
          y.bildirim.onayDegisti,
          y.akisYenilendi,
        ],
      ]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, k) {
          final ust = [_secici(), _onizleme(k.maxHeight)];
          final ayarlar = _ayarListesi(context);
          // Önizleme ayarlanırken görünür kalsın; alçak ekranda sayfayla kayar.
          return k.maxHeight < 560
              ? ListView(children: [...ust, ...ayarlar])
              : Column(
                  children: [
                    ...ust,
                    Expanded(child: ListView(children: ayarlar)),
                  ],
                );
        },
      ),
    ),
  );

  String _ad(Map<String, dynamic> w) {
    final ayni = _widgetlar!.where((x) => x['tur'] == w['tur']).toList();
    final ad = tx(_turler[w['tur']]?.$1 ?? 'Küçük');
    return ayni.length < 2 ? ad : '$ad ${ayni.indexOf(w) + 1}';
  }

  Widget _secici() {
    final w = _widgetlar ?? const [];
    if (w.isEmpty) return const SizedBox(height: 8);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        spacing: 8,
        children: [
          ChoiceChip(
            label: Text(tx('Hepsi')),
            selected: _widget == null,
            onSelected: (_) => setState(() => _secili = null),
          ),
          for (final x in w)
            ChoiceChip(
              avatar: Icon(_turler[x['tur']]?.$2, size: 18),
              showCheckmark: false,
              label: Text(_ad(x)),
              selected: _widget != null && _secili == x['kimlik'],
              onSelected: (_) => setState(() => _secili = x['kimlik'] as int),
            ),
        ],
      ),
    );
  }

  Widget _onizleme(double yer) {
    final onaylar =
        WidgetYoneticisi.ornek?.bildirim.onaylar ??
        const <String, List<Map<String, dynamic>>>{};
    final json = jsonEncode(
      WidgetYoneticisi.ozet(
        c,
        onaylar,
        secili: {?_widget?['oturum'] as String?},
        akislar: WidgetYoneticisi.ornek?.akis.json(onaylar),
      ),
    );
    final w = _widget;
    final gosterilen = w == null
        ? const [('buyuk', 0, Size(340, 300)), ('kucuk', 0, Size(160, 170))]
        : [
            (
              _tur,
              _secili!,
              Size(
                (w['gen'] as num).toDouble().clamp(60, 900),
                (w['yuk'] as num).toDouble().clamp(40, 900),
              ),
            ),
          ];
    return Container(
      height: (yer * .4).clamp(180, 330),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        // Saydamlığı göstermek için renkli bir "duvar kâğıdı".
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF35507A), Color(0xFF7A5C8E), Color(0xFFD98C5F)],
        ),
      ),
      padding: const EdgeInsets.all(14),
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          spacing: 14,
          children: [
            for (final (tur, kimlik, boy) in gosterilen)
              _Onizleme(json: json, tur: tur, kimlik: kimlik, boy: boy),
          ],
        ),
      ),
    );
  }

  List<Widget> _ayarListesi(BuildContext context) {
    final t = Theme.of(context);
    final a = _ayar;
    final bolumler = _acikBolumler(a);
    final sade = t.textTheme.bodySmall?.copyWith(
      color: t.colorScheme.onSurfaceVariant,
    );
    final kendi =
        _widget != null && c.ayarlar.widgetAyarlari.containsKey('$_secili');
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                (_widgetlar ?? const []).isEmpty
                    ? tx('Ana ekranda henüz Atölye widget\'ı yok.')
                    : _widget == null
                    ? tx(
                        'Kendi ayarı olmayan bütün widget\'lar. Birini ayrı '
                        'ayarlamak için yukarıdan seç.',
                      )
                    : kendi
                    ? tx('Yalnız bu widget.')
                    : tx(
                        'Şimdi ortak ayarı kullanıyor; değiştirirsen yalnız bu '
                        'widget değişir.',
                      ),
                style: sade,
              ),
            ),
            if (kendi)
              TextButton(
                onPressed: _geneleDon,
                child: Text(tx('Ortak ayara dön')),
              ),
          ],
        ),
      ),
      if (_widget case final w?)
        _kart(tx('Tür'), [_turSecimi(w)])
      else ...[
        if (_widgetlar case final l? when !l.any((w) => w['tur'] == 'akis'))
          _akisTanitimi(l, sade),
        _ekleKarti(),
      ],
      if (_tur == 'akis' && _widget != null) ...[
        _kart(tx('Hızlı komutlar'), _komutAyari(a, sade)),
        _kart(tx('Sohbet'), _akisSohbeti(a, sade)),
      ],
      _kart(tx('Görünüm'), _gorunum(a, sade)),
      if (_tur != 'akis') _kart(tx('Bölümler'), _bolumAyari(a, bolumler, sade)),
      if (bolumler.contains('dugmeler'))
        _kart(tx('Düğmeler'), _dugmeAyari(a, sade)),
      if (bolumler.contains('liste'))
        _kart(tx('Sohbetler'), _listeAyari(a, sade)),
      if (bolumler.contains('kota'))
        _kart(tx('Kullanım sınırları'), _kotaAyari(a)),
      _kart(tx('Dokununca'), [
        Text(tx('Boş yerine dokununca ne açılsın?'), style: sade),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final d in {
              'uygulama': _tur == 'akis'
                  ? tx('Gösterdiği sohbet')
                  : tx('Atölye'),
              for (final e in _dugmeler.entries) e.key: tx(e.value.$1),
            }.entries)
              ChoiceChip(
                label: Text(d.value),
                selected: (a['dokun'] ?? 'uygulama') == d.key,
                onSelected: (_) => _yaz({'dokun': d.key}),
              ),
          ],
        ),
      ]),
      if (_widget != null) _ekleKarti(),
      const SizedBox(height: 32),
    ];
  }

  Widget _turSecimi(Map<String, dynamic> w) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final e in _turler.entries)
        ChoiceChip(
          avatar: Icon(e.value.$2, size: 18),
          showCheckmark: false,
          label: Text(tx(e.value.$1)),
          selected: w['tur'] == e.key,
          onSelected: (_) => _turYap(w, e.key),
        ),
    ],
  );

  /// Ana ekranda akış widget'ı yokken: ne olduğu ve tek dokunuşla geçiş.
  Widget _akisTanitimi(List<Map<String, dynamic>> l, TextStyle? sade) => _kart(
    tx('Yeni: Akış widget\'ı'),
    [
      Text(
        tx(
          'Seçtiğin sohbetin son adımlarını canlı gösterir; widget\'tan hızlı '
          'komut gönderirsin.',
        ),
        style: sade,
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final w in l)
            FilledButton.icon(
              onPressed: () => _turYap(w, 'akis'),
              icon: const Icon(Icons.subject_rounded),
              label: Text(tx('{ad} → Akış yap', {'ad': _ad(w)})),
            ),
          if (l.isEmpty)
            FilledButton.icon(
              onPressed: () => _ekle('akis'),
              icon: const Icon(Icons.add),
              label: Text(tx('Akış widget\'ı ekle')),
            ),
        ],
      ),
    ],
  );

  Widget _ekleKarti() => _kart(tx('Ana ekrana ekle'), [
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final e in _turler.entries)
          FilledButton.tonalIcon(
            onPressed: () => _ekle(e.key),
            icon: Icon(e.value.$2),
            label: Text(tx(e.value.$1)),
          ),
      ],
    ),
  ]);

  Widget _kart(String baslik, List<Widget> icerik) => Card(
    margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(baslik, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          ...icerik,
        ],
      ),
    ),
  );

  Widget _surgu(
    String ad,
    String deger,
    num v,
    double enAz,
    double enCok,
    int adim,
    String anahtar,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text(ad)),
          Text(deger, style: Theme.of(context).textTheme.labelLarge),
        ],
      ),
      Slider(
        value: v.toDouble().clamp(enAz, enCok),
        min: enAz,
        max: enCok,
        divisions: adim,
        onChanged: (x) => _yaz({anahtar: x.round()}),
      ),
    ],
  );

  List<Widget> _gorunum(Map<String, dynamic> a, TextStyle? sade) {
    final r = Theme.of(context).colorScheme;
    final tema = a['tema'] ?? 'koyu';
    final vurgu = (a['vurgu'] as int?) ?? 0;
    final saydamlik = (a['saydamlik'] as int?) ?? 28;
    final kose = (a['kose'] as int?) ?? 20;
    final yazi = (a['yazi'] as int?) ?? 100;
    Widget renk(int deger, Widget? icerik, String ad) => Semantics(
      button: true,
      selected: vurgu == deger,
      label: ad,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => _yaz({'vurgu': deger == 0 ? null : deger}),
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: deger == 0 ? r.surfaceContainerHighest : Color(deger),
            border: Border.all(
              width: 3,
              color: vurgu == deger ? r.onSurface : Colors.transparent,
            ),
          ),
          child: icerik,
        ),
      ),
    );
    return [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final e in _temalar.entries)
            ChoiceChip(
              avatar: e.value.$2 == null
                  ? Icon(
                      e.key == 'duvar'
                          ? Icons.wallpaper_outlined
                          : Icons.brightness_auto_outlined,
                      size: 18,
                    )
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        color: e.value.$2,
                        shape: BoxShape.circle,
                        border: Border.all(color: r.outlineVariant),
                      ),
                      child: const SizedBox.square(dimension: 18),
                    ),
              showCheckmark: false,
              label: Text(tx(e.value.$1)),
              selected: tema == e.key,
              onSelected: (_) => _yaz({'tema': e.key}),
            ),
        ],
      ),
      const SizedBox(height: 14),
      Text(tx('Vurgu rengi')),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          renk(
            0,
            const Icon(Icons.auto_awesome, size: 18),
            tx('Temanın rengi'),
          ),
          for (final (i, v) in _vurgular.indexed)
            renk(v, null, tx('Renk {n}', {'n': i + 1})),
        ],
      ),
      const SizedBox(height: 14),
      _surgu(
        tx('Yazı boyu'),
        tx('%{n}', {'n': yazi}),
        yazi,
        60,
        150,
        18,
        'yazi',
      ),
      Text(tx('Yazı tipi')),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final e in _yaziTipleri.entries)
            ChoiceChip(
              label: Text(
                tx(e.value.$1),
                style: TextStyle(fontFamily: e.value.$2),
              ),
              selected: (a['yaziTipi'] ?? 'sistem') == e.key,
              onSelected: (_) =>
                  _yaz({'yaziTipi': e.key == 'sistem' ? null : e.key}),
            ),
        ],
      ),
      const SizedBox(height: 14),
      _surgu(
        tx('Saydamlık'),
        tx('%{n}', {'n': saydamlik}),
        saydamlik,
        0,
        100,
        20,
        'saydamlik',
      ),
      if (saydamlik > 50)
        Text(
          tx(
            'Saydamlık yüksekken yazılar duvar kâğıdına göre zor okunabilir; '
            'koyu duvar kâğıdında koyu, açıkta açık tema daha iyi durur.',
          ),
          style: sade,
        ),
      _surgu(tx('Köşe yuvarlaklığı'), '$kose', kose, 0, 32, 8, 'kose'),
      _anahtar(
        tx('Ayar düğmesi'),
        tx('Widget\'ın üstünde durur; ayarı ana ekrandan açar.'),
        a['ayarDugme'] != false,
        (v) => _yaz({'ayarDugme': v ? null : false}),
      ),
    ];
  }

  /// Açık olanlar kendi sırasıyla, kapalılar altta; tutup sürüklenir.
  Widget _siralanan({
    required List<String> acik,
    required Map<String, (String, IconData?)> hepsi,
    required void Function(List<String>) degisti,
  }) {
    final kapali = [
      for (final k in hepsi.keys)
        if (!acik.contains(k)) k,
    ];
    final liste = [...acik.where(hepsi.containsKey), ...kapali];
    return ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorder: (e, y) {
        final l = [...liste];
        final x = l.removeAt(e);
        l.insert(y > e ? y - 1 : y, x);
        degisti([
          for (final k in l)
            if (acik.contains(k)) k,
        ]);
      },
      children: [
        for (final (i, k) in liste.indexed)
          ListTile(
            key: ValueKey(k),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: acik.contains(k)
                ? ReorderableDragStartListener(
                    index: i,
                    child: const Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(Icons.drag_indicator),
                    ),
                  )
                : const SizedBox(width: 40),
            title: Row(
              children: [
                if (hepsi[k]!.$2 != null) ...[
                  Icon(hepsi[k]!.$2, size: 20),
                  const SizedBox(width: 10),
                ],
                Expanded(child: Text(tx(hepsi[k]!.$1))),
              ],
            ),
            trailing: Switch(
              value: acik.contains(k),
              onChanged: (v) => degisti([
                for (final x in acik)
                  if (x != k) x,
                if (v) k,
              ]),
            ),
          ),
      ],
    );
  }

  Widget _anahtar(String ad, String? alt, bool v, void Function(bool) f) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(ad),
        subtitle: alt == null ? null : Text(alt),
        value: v,
        onChanged: f,
      );

  List<Widget> _bolumAyari(
    Map<String, dynamic> a,
    List<String> acik,
    TextStyle? sade,
  ) => [
    Text(
      tx(
        'Sırasını tutup sürükleyerek değiştir. Yer yetmezse sığmayan gizlenir.',
      ),
      style: sade,
    ),
    _siralanan(
      acik: acik,
      hepsi: {for (final e in _bolumler.entries) e.key: (e.value, null)},
      degisti: (l) {
        if (l.isNotEmpty) _yaz({'bolumler': l, 'haric': null});
      },
    ),
    _anahtar(
      tx('Başlık satırı'),
      tx('Atölye adı, bağlantı durumu ve yenileme.'),
      a['baslik'] as bool? ?? _ozetTuru,
      (v) => _yaz({'baslik': v}),
    ),
  ];

  List<Widget> _dugmeAyari(Map<String, dynamic> a, TextStyle? sade) => [
    _siralanan(
      acik: _acikDugmeler(a),
      hepsi: _dugmeler,
      degisti: (l) {
        if (l.isNotEmpty) _yaz({'dugmeler': l});
      },
    ),
    _anahtar(
      tx('Düğme adları'),
      tx('Yer varsa simgenin yanında yazar.'),
      a['dugmeYazi'] as bool? ?? true,
      (v) => _yaz({'dugmeYazi': v}),
    ),
  ];

  // --- akış widget'ı

  static const _enCokKomut = 8;

  List<Widget> _komutAyari(Map<String, dynamic> a, TextStyle? sade) {
    final l = _komutlar(a);
    return [
      Text(
        tx(
          'Dokununca görünen sohbete hemen gider. İlki küçük boyda da görünür; '
          'sırasını tutup sürükleyerek değiştir.',
        ),
        style: sade,
      ),
      ReorderableListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorder: (e, y) {
          final yeni = [...l];
          final x = yeni.removeAt(e);
          yeni.insert(y > e ? y - 1 : y, x);
          _yaz({'komutlar': yeni});
        },
        children: [
          for (final (i, k) in l.indexed)
            ListTile(
              key: ValueKey(k),
              contentPadding: EdgeInsets.zero,
              leading: ReorderableDragStartListener(
                index: i,
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(Icons.drag_indicator),
                ),
              ),
              title: Text(k, maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () => _komutYaz(l, i),
              trailing: IconButton(
                tooltip: tx('Kaldır'),
                icon: const Icon(Icons.close),
                onPressed: () => _yaz({
                  'komutlar': [...l]..removeAt(i),
                }),
              ),
            ),
        ],
      ),
      if (l.length < _enCokKomut)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => _komutYaz(l, null),
            icon: const Icon(Icons.add),
            label: Text(tx('Komut ekle')),
          ),
        ),
    ];
  }

  Future<void> _komutYaz(List<String> l, int? i) async {
    final yeni = await showDialog<String>(
      context: context,
      builder: (_) => _KomutPenceresi(ilk: i == null ? '' : l[i]),
    );
    if (yeni == null || !mounted) return;
    final baska = [...l];
    if (i != null) baska.removeAt(i);
    if (yeni.isEmpty || baska.contains(yeni)) return;
    _yaz({'komutlar': baska..insert(i ?? baska.length, yeni)});
  }

  List<Widget> _akisSohbeti(Map<String, dynamic> a, TextStyle? sade) => [
    Text(
      tx(
        'Hangi sohbeti göstereceğini widget\'ta adına dokunup seçersin. '
        'Buradakiler o listeyi daraltır.',
      ),
      style: sade,
    ),
    const SizedBox(height: 10),
    ..._projeVeCalisan(a),
  ];

  List<Widget> _listeAyari(Map<String, dynamic> a, TextStyle? sade) => [
    ..._projeVeCalisan(a),
    _anahtar(
      tx('İki satırlı liste'),
      tx('Altta ajan ve proje de yazar.'),
      a['ikiSatir'] == true,
      (v) => _yaz({'ikiSatir': v}),
    ),
    const SizedBox(height: 4),
    Text(tx('En çok kaç sohbet')),
    const SizedBox(height: 8),
    Wrap(
      spacing: 8,
      children: [
        for (final n in const [0, 1, 2, 3, 5, 8])
          ChoiceChip(
            label: Text(n == 0 ? tx('Sığdığı kadar') : '$n'),
            selected: ((a['oturum'] as int?) ?? 0) == n,
            onSelected: (_) => _yaz({'oturum': n}),
          ),
      ],
    ),
  ];

  List<Widget> _projeVeCalisan(Map<String, dynamic> a) {
    final projeler = {
      for (final o in c.oturumlar)
        if (o['asistan'] != true && ((o['goreli'] as String?) ?? '').isNotEmpty)
          o['goreli'] as String,
    }.toList()..sort();
    final proje = a['proje'] as String? ?? '';
    return [
      DropdownButtonFormField<String>(
        key: ValueKey('proje_${_secili}_$proje'),
        initialValue: proje,
        isExpanded: true,
        decoration: InputDecoration(labelText: tx('Hangi proje')),
        items: [
          DropdownMenuItem(value: '', child: Text(tx('Bütün projeler'))),
          for (final p in {...projeler, if (proje.isNotEmpty) proje})
            DropdownMenuItem(
              value: p,
              child: Text(p, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => _yaz({'proje': (v ?? '').isEmpty ? null : v}),
      ),
      _anahtar(
        tx('Yalnız çalışanlar'),
        tx('Çalışan ve onay bekleyen sohbetler.'),
        a['yalnizCalisan'] == true,
        (v) => _yaz({'yalnizCalisan': v}),
      ),
    ];
  }

  List<Widget> _kotaAyari(Map<String, dynamic> a) {
    final ajanlar = kotaSirasi(c.guncelKotalar);
    final secili = _dizi(a, 'kotaAjan', ajanlar);
    final bicim = a['kotaBicim'] ?? (_tur == 'kota' ? 'halka' : 'cubuk');
    return [
      SegmentedButton<String>(
        segments: [
          ButtonSegment(
            value: 'cubuk',
            icon: const Icon(Icons.linear_scale),
            label: Text(tx('Çubuk')),
          ),
          ButtonSegment(
            value: 'halka',
            icon: const Icon(Icons.donut_large_rounded),
            label: Text(tx('Halka')),
          ),
        ],
        selected: {bicim as String},
        onSelectionChanged: (s) => _yaz({'kotaBicim': s.first}),
      ),
      _anahtar(
        tx('Bütün sınırlar'),
        tx('Kapalıyken her ajanın yalnız en dolu sınırı görünür.'),
        a['kotaHepsi'] as bool? ?? _tur == 'kota',
        (v) => _yaz({'kotaHepsi': v}),
      ),
      if (ajanlar.length > 1)
        Wrap(
          spacing: 8,
          children: [
            for (final x in ajanlar)
              FilterChip(
                label: Text(ajanKisaAdi(x)),
                selected: secili.contains(x),
                onSelected: (v) {
                  final yeni = [
                    for (final y in ajanlar)
                      if (y == x ? v : secili.contains(y)) y,
                  ];
                  if (yeni.isEmpty) return;
                  // Hepsi seçiliyse kayıt yok: sonradan eklenen ajan da çıksın.
                  _yaz({
                    'kotaAjan': yeni.length == ajanlar.length ? null : yeni,
                  });
                },
              ),
          ],
        ),
    ];
  }
}

class _KomutPenceresi extends StatefulWidget {
  const _KomutPenceresi({required this.ilk});
  final String ilk;

  @override
  State<_KomutPenceresi> createState() => _KomutPenceresiState();
}

class _KomutPenceresiState extends State<_KomutPenceresi> {
  late final _yazi = TextEditingController(text: widget.ilk);

  @override
  void dispose() {
    _yazi.dispose();
    super.dispose();
  }

  void _tamam() => Navigator.pop(context, _yazi.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tx('Hızlı komut')),
    content: TextField(
      controller: _yazi,
      autofocus: true,
      maxLength: 200,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(hintText: tx('Örneğin: Testleri çalıştır')),
      onSubmitted: (_) => _tamam(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tx('Vazgeç')),
      ),
      FilledButton(onPressed: _tamam, child: Text(tx('Kaydet'))),
    ],
  );
}

/// Widget'ın Android'deki kendi çizimi.
class _Onizleme extends StatefulWidget {
  const _Onizleme({
    required this.json,
    required this.tur,
    required this.kimlik,
    required this.boy,
  });
  final String json, tur;
  final int kimlik;
  final Size boy;

  @override
  State<_Onizleme> createState() => _OnizlemeState();
}

class _OnizlemeState extends State<_Onizleme> {
  Uint8List? _resim;
  bool _suruyor = false, _yine = false;

  @override
  void initState() {
    super.initState();
    unawaited(_ciz());
  }

  @override
  void didUpdateWidget(_Onizleme e) {
    super.didUpdateWidget(e);
    if (e.json != widget.json ||
        e.kimlik != widget.kimlik ||
        e.tur != widget.tur ||
        e.boy != widget.boy) {
      unawaited(_ciz());
    }
  }

  /// Sürgü çekilirken birikmesin: süren çizim bitince yalnız sonuncusu çizilir.
  Future<void> _ciz() async {
    if (_suruyor) {
      _yine = true;
      return;
    }
    _suruyor = true;
    do {
      _yine = false;
      final r = await Bildirim.widgetOnizle(
        json: widget.json,
        kimlik: widget.kimlik,
        tur: widget.tur,
        gen: widget.boy.width,
        yuk: widget.boy.height,
      );
      if (!mounted) return;
      if (r != null) setState(() => _resim = r);
    } while (_yine);
    _suruyor = false;
  }

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: widget.boy,
    child: _resim == null
        ? null
        : Image.memory(_resim!, gaplessPlayback: true, fit: BoxFit.contain),
  );
}
