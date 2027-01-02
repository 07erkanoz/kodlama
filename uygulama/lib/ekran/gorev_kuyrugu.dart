import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';

/// Görev kuyruğu: görevler sırayla yeni oturumlarda çalışır; telefon kapalıyken
/// de sürer (köprü sunucuda çalışıyorsa). Ajanın kotası doluysa yedek ajana
/// geçer ya da sıfırlanmasını bekler.
class GorevKuyrugu extends StatefulWidget {
  const GorevKuyrugu({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<GorevKuyrugu> createState() => _GorevKuyruguState();
}

class _GorevKuyruguState extends State<GorevKuyrugu> {
  Calisma get c => widget.calisma;
  Map<String, dynamic>? _kuyruk;
  Map<String, dynamic> _firsatlar = const {};
  String? _hata;
  StreamSubscription? _abone;

  @override
  void initState() {
    super.initState();
    _iste('kuyruk_listesi');
    _abone = c.istemci.olaylar.listen((e) {
      if (e['ev'] == 'kuyruk' && e['kuyruk'] is Map && mounted) {
        setState(() => _kuyruk = (e['kuyruk'] as Map).cast<String, dynamic>());
      }
    });
  }

  @override
  void dispose() {
    _abone?.cancel();
    super.dispose();
  }

  Future<void> _iste(String op, [Map<String, dynamic> p = const {}]) async {
    try {
      final r = await c.istemci.iste(op, p);
      if (!mounted) return;
      setState(() {
        _kuyruk = (r['kuyruk'] as Map).cast<String, dynamic>();
        if (r['firsatlar'] is Map) {
          _firsatlar = (r['firsatlar'] as Map).cast<String, dynamic>();
        }
        _hata = null;
      });
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  Future<void> _ekle() async {
    final g = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _GorevPenceresi(calisma: c),
    );
    if (g != null) await _iste('kuyruk_ekle', g);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    if (!c.yetenek('kuyruk')) {
      return Text(
        tx('Köprüyü güncelleyince kullanılabilir.'),
        style: TextStyle(color: r.onSurfaceVariant),
      );
    }
    if (_hata != null) return Text(_hata!, style: TextStyle(color: r.error));
    final k = _kuyruk;
    if (k == null) return const LinearProgressIndicator();
    final gorevler = ((k['gorevler'] as List?) ?? const [])
        .cast<Map>()
        .map((m) => m.cast<String, dynamic>())
        // Başlatılmamış pano kartları yalnız panoda durur.
        .where((g) => g['durum'] != 'yapilacak')
        .toList();
    final duraklat = k['duraklat'] == true;
    final biten = gorevler.any(
      (g) => g['durum'] == 'bitti' || g['durum'] == 'hata',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: ajan, value: f) in _firsatlar.entries)
          if (f is Map)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.hourglass_bottom,
                    size: 18,
                    color: Color(0xFFF59E0B),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tx(
                        '{a}: {p} kotasının %{b}\'i {s} içinde sıfırlanacak; '
                        'kullanılmazsa boşa gider. "Yalnız boşa gidecek '
                        'kotayla" eklenen görevler şimdi çalışır.',
                        {
                          'a': ajanKisaAdi(ajan),
                          'p': f['pencere'],
                          'b': f['bos'],
                          's': sureMetni((f['kalan'] as num? ?? 0).toInt()),
                        },
                      ),
                      style: t.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        if (gorevler.isEmpty)
          Text(
            tx(
              'Kuyruk boş. Görevleri ekleyip telefonu kapatabilirsin; sırayla '
              'çalışırlar, bitince bildirim gelir (bildirim açıksa).',
            ),
            style: TextStyle(color: r.onSurfaceVariant),
          ),
        for (final (i, g) in gorevler.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: _durumSimgesi(g, r),
            title: Text(
              (g['baslik'] as String?) ?? (g['metin'] as String),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              [
                ajanKisaAdi((g['calisan_ajan'] ?? g['ajan']) as String),
                if (g['devredildi'] == true) tx('kota dolu, yedeğe devredildi'),
                if (g['not'] == 'kota')
                  tx('kota dolu, sıfırlanmasını bekliyor'),
                if (g['not'] == 'hasat' && g['durum'] == 'bekliyor')
                  tx('boşa gidecek kotayı bekliyor'),
                if (g['hasat'] == true && g['durum'] != 'bekliyor')
                  tx('kota hasadı'),
                if (g['yedek_ajan'] != null && g['durum'] == 'bekliyor')
                  tx('yedek: {a}', {
                    'a': ajanKisaAdi(g['yedek_ajan'] as String),
                  }),
                if ((g['sonuc'] as String?)?.isNotEmpty == true) g['sonuc'],
              ].join(' · '),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'yukari' => _iste('kuyruk_tasi', {
                  'id': g['id'],
                  'yon': 'yukari',
                }),
                'asagi' => _iste('kuyruk_tasi', {
                  'id': g['id'],
                  'yon': 'asagi',
                }),
                _ => _iste('kuyruk_sil', {'id': g['id']}),
              },
              itemBuilder: (_) => [
                if (i > 0 && g['durum'] == 'bekliyor')
                  PopupMenuItem(value: 'yukari', child: Text(tx('Yukarı al'))),
                if (i < gorevler.length - 1 && g['durum'] == 'bekliyor')
                  PopupMenuItem(value: 'asagi', child: Text(tx('Aşağı al'))),
                PopupMenuItem(
                  value: 'sil',
                  child: Text(
                    g['durum'] == 'calisiyor'
                        ? tx('Durdur ve kaldır')
                        : tx('Kaldır'),
                  ),
                ),
              ],
            ),
          ),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: _ekle,
              icon: const Icon(Icons.add, size: 16),
              label: Text(tx('Görev ekle')),
            ),
            if (gorevler.isNotEmpty)
              TextButton.icon(
                onPressed: () => _iste('kuyruk_ayar', {'duraklat': !duraklat}),
                icon: Icon(duraklat ? Icons.play_arrow : Icons.pause, size: 16),
                label: Text(duraklat ? tx('Sürdür') : tx('Duraklat')),
              ),
            if (biten)
              TextButton(
                onPressed: () => _iste('kuyruk_temizle'),
                child: Text(tx('Bitenleri temizle')),
              ),
          ],
        ),
      ],
    );
  }

  Widget _durumSimgesi(Map<String, dynamic> g, ColorScheme r) =>
      switch (g['durum']) {
        'calisiyor' => const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        'bitti' => const Icon(Icons.check_circle, color: Color(0xFF16A34A)),
        'hata' => Icon(Icons.error_outline, color: r.error),
        _ => Icon(Icons.schedule, color: r.onSurfaceVariant),
      };
}

class _GorevPenceresi extends StatefulWidget {
  const _GorevPenceresi({required this.calisma});
  final Calisma calisma;

  @override
  State<_GorevPenceresi> createState() => _GorevPenceresiState();
}

class _GorevPenceresiState extends State<_GorevPenceresi> {
  final _metin = TextEditingController();
  final _baslik = TextEditingController();
  String _ajan = 'claude';
  String? _yedek;
  String _mod = 'otomatik';
  bool _hasat = false;
  late String _hedef = widget.calisma.projeler.isNotEmpty
      ? 'yerel:${widget.calisma.projeler.first['yol']}'
      : 'yerel:${widget.calisma.kok ?? ''}';

  @override
  void dispose() {
    _metin.dispose();
    _baslik.dispose();
    super.dispose();
  }

  List<String> get _kurulu => [
    for (final a in widget.calisma.ajanlar)
      if (ajanHazir(a)) a['ad'] as String,
  ];

  @override
  Widget build(BuildContext context) {
    final c = widget.calisma;
    final kurulu = _kurulu.isEmpty ? const ['claude'] : _kurulu;
    if (!kurulu.contains(_ajan)) _ajan = kurulu.first;
    if (_yedek == _ajan || !kurulu.contains(_yedek)) _yedek = null;
    final hedefler = <(String, String)>[
      for (final p in c.projeler) ('yerel:${p['yol']}', '${p['ad']}'),
      if (c.kok != null) ('yerel:${c.kok}', tx('Projeler klasörü')),
      for (final s in c.sunucular)
        ('uzak:${s['ad']}', tx('{ad} (SSH, ana klasör)', {'ad': s['ad']})),
    ];
    if (!hedefler.any((h) => h.$1 == _hedef)) {
      hedefler.insert(0, (_hedef, _hedef.substring(_hedef.indexOf(':') + 1)));
    }
    return AlertDialog(
      title: Text(tx('Kuyruğa görev ekle')),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _metin,
                minLines: 3,
                maxLines: 8,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: tx('Görev'),
                  helperText: tx('Tek başına anlaşılacak kadar eksiksiz yaz.'),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _baslik,
                decoration: InputDecoration(
                  labelText: tx('Kısa başlık (isteğe bağlı)'),
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _hedef,
                isExpanded: true,
                decoration: InputDecoration(labelText: tx('Nerede')),
                items: [
                  for (final (d, ad) in hedefler)
                    DropdownMenuItem(
                      value: d,
                      child: Text(ad, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => _hedef = v ?? _hedef),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _ajan,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tx('Ajan')),
                      items: [
                        for (final a in kurulu)
                          DropdownMenuItem(
                            value: a,
                            child: Text(
                              ajanKisaAdi(a),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() {
                        _ajan = v ?? _ajan;
                        if (_yedek == _ajan) _yedek = null;
                      }),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String?>(
                      initialValue: _yedek,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: tx('Kota dolarsa'),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: null,
                          child: Text(
                            tx('Bekle'),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        for (final a in kurulu)
                          if (a != _ajan)
                            DropdownMenuItem(
                              value: a,
                              child: Text(
                                tx('{a} yapsın', {'a': ajanKisaAdi(a)}),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                      ],
                      onChanged: (v) => setState(() => _yedek = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _mod,
                decoration: InputDecoration(
                  labelText: tx('Çalışma biçimi'),
                  helperText: tx(
                    'Kimse ekranda değilken onay beklerse görev durur; '
                    'bildirim açıksa haber gelir.',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'otomatik',
                    child: Text(tx('Otomatik')),
                  ),
                  DropdownMenuItem(
                    value: 'duzenle',
                    child: Text(tx('Düzenlemeler serbest')),
                  ),
                  DropdownMenuItem(
                    value: 'sor',
                    child: Text(tx('Her adımda sor')),
                  ),
                  DropdownMenuItem(
                    value: 'serbest',
                    child: Text(tx('Serbest')),
                  ),
                ],
                onChanged: (v) => setState(() => _mod = v ?? _mod),
              ),
              if (c.yetenek('hasat'))
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _hasat,
                  onChanged: (v) => setState(() => _hasat = v),
                  title: Text(tx('Yalnız boşa gidecek kotayla')),
                  subtitle: Text(
                    tx(
                      'Ajanın haftalık kotası bir gün içinde sıfırlanacakken '
                      'boşta kalan kısmı varsa kendiliğinden başlar; yoksa '
                      'bekler. Kotanı başka işlerden yemez.',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Vazgeç')),
        ),
        FilledButton(
          onPressed: () {
            if (_metin.text.trim().isEmpty) return;
            final uzak = _hedef.startsWith('uzak:');
            final deger = _hedef.substring(_hedef.indexOf(':') + 1);
            Navigator.pop(context, {
              'metin': _metin.text.trim(),
              'baslik': _baslik.text.trim(),
              'ajan': _ajan,
              'yedek_ajan': ?_yedek,
              if (_hasat) 'hasat': true,
              'mod': _mod,
              'sunucu': uzak ? deger : null,
              'cwd': uzak ? null : deger,
              'uzak_klasor': uzak ? '~' : null,
            });
          },
          child: Text(tx('Kuyruğa ekle')),
        ),
      ],
    );
  }
}

/// ntfy bildirimleri: uygulama kapalıyken iş bitince, onay gerekince, hata
/// olunca ya da kota %80'i geçince telefona bildirim. ntfy uygulamasında konuya
/// abone olunur. Yalnız kısa bir özet gider; kod ve sohbet gitmez.
class BildirimAyarlari extends StatefulWidget {
  const BildirimAyarlari({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<BildirimAyarlari> createState() => _BildirimAyarlariState();
}

class _BildirimAyarlariState extends State<BildirimAyarlari> {
  Calisma get c => widget.calisma;
  Map<String, dynamic>? _a;
  final _sunucu = TextEditingController();

  @override
  void initState() {
    super.initState();
    _iste('bildirim_ayari');
  }

  @override
  void dispose() {
    _sunucu.dispose();
    super.dispose();
  }

  Future<void> _iste(String op, [Map<String, dynamic> p = const {}]) async {
    try {
      final r = await c.istemci.iste(op, p);
      if (!mounted || r['ayar'] == null) return;
      setState(() => _a = (r['ayar'] as Map).cast<String, dynamic>());
      _sunucu.text = _a?['sunucu'] as String? ?? 'https://ntfy.sh';
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  String get _abonelik {
    final s = (_a?['sunucu'] as String? ?? 'https://ntfy.sh').replaceAll(
      RegExp(r'/+$'),
      '',
    );
    return '$s/${_a?['konu'] ?? ''}';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    if (!c.yetenek('bildirim')) {
      return Text(
        tx('Köprüyü güncelleyince kullanılabilir.'),
        style: TextStyle(color: r.onSurfaceVariant),
      );
    }
    final a = _a;
    if (a == null) return const LinearProgressIndicator();
    final acik = a['acik'] == true;
    final olaylar =
        ((a['olaylar'] as List?) ?? const ['bitti', 'onay', 'hata', 'kota'])
            .cast<String>()
            .toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tx('Bildirim gönder (ntfy)')),
          subtitle: Text(
            tx(
              'Uygulama kapalıyken köprü telefona bildirim yollar. ntfy '
              'uygulamasında aşağıdaki konuya abone ol.',
            ),
          ),
          value: acik,
          onChanged: (v) => _iste('bildirim_ayarla', {
            'acik': v,
            'sunucu': _sunucu.text.trim(),
          }),
        ),
        if (acik) ...[
          TextField(
            controller: _sunucu,
            decoration: InputDecoration(
              labelText: tx('ntfy sunucusu'),
              helperText: tx('Kendi ntfy sunucun varsa onun adresi.'),
            ),
            onSubmitted: (v) => _iste('bildirim_ayarla', {'sunucu': v.trim()}),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  _abonelik,
                  style: monospace.copyWith(fontSize: 12),
                ),
              ),
              IconButton(
                tooltip: tx('Kopyala'),
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: _abonelik)),
              ),
              IconButton(
                tooltip: tx('ntfy\'de aç'),
                icon: const Icon(Icons.open_in_new, size: 18),
                onPressed: () => launchUrl(
                  Uri.parse(_abonelik),
                  mode: LaunchMode.externalApplication,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            children: [
              for (final (k, ad) in [
                ('bitti', tx('İş bitti')),
                ('onay', tx('Onay bekliyor')),
                ('hata', tx('Hata')),
                ('kota', tx('Kota %80')),
              ])
                FilterChip(
                  label: Text(ad),
                  selected: olaylar.contains(k),
                  onSelected: (v) => _iste('bildirim_ayarla', {
                    'olaylar': [
                      for (final x in const ['bitti', 'onay', 'hata', 'kota'])
                        if (x == k ? v : olaylar.contains(x)) x,
                    ],
                  }),
                ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tx('Yalnız uygulama kapalıyken')),
            value: a['yalniz_kapaliyken'] != false,
            onChanged: (v) =>
                _iste('bildirim_ayarla', {'yalniz_kapaliyken': v}),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () async {
                final m = ScaffoldMessenger.of(context);
                try {
                  await c.istemci.iste('bildirim_dene');
                  m.showSnackBar(
                    SnackBar(content: Text(tx('Deneme bildirimi gönderildi'))),
                  );
                } catch (e) {
                  m.showSnackBar(SnackBar(content: Text('$e')));
                }
              },
              icon: const Icon(Icons.notifications_active_outlined, size: 18),
              label: Text(tx('Deneme bildirimi gönder')),
            ),
          ),
        ],
      ],
    );
  }
}

/// "18 saat", "2 saat 10 dk", "25 dk".
String sureMetni(int sn) {
  if (sn >= 3 * 3600) return tx('{s} saat', {'s': (sn / 3600).round()});
  if (sn >= 3600) {
    return tx('{s} saat {d} dk', {'s': sn ~/ 3600, 'd': (sn % 3600) ~/ 60});
  }
  return tx('{d} dk', {'d': sn < 60 ? 1 : sn ~/ 60});
}
