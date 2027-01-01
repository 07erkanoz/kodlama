import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/yol.dart';
import '../model/zaman_yazisi.dart';

/// Zamanlanmış işin düzenleme penceresi; Kaydet'te yeni hali, vazgeçilince null.
Future<Map<String, dynamic>?> zamanlanmisIsDuzenle(
  BuildContext context,
  Calisma c, [
  Map<String, dynamic>? eski,
]) => showDialog<Map<String, dynamic>>(
  context: context,
  builder: (_) => _IsPenceresi(calisma: c, eski: eski),
);

/// Ayarlar › Zamanlanmış işler: köprü belirlenen saatte (seçilen günlerde)
/// yeni bir oturum açar ve istemi gönderir; sonuç sohbete ve bildirime düşer.
class ZamanlanmisIsler extends StatefulWidget {
  const ZamanlanmisIsler({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<ZamanlanmisIsler> createState() => _ZamanlanmisIslerState();
}

class _ZamanlanmisIslerState extends State<ZamanlanmisIsler> {
  Calisma get c => widget.calisma;
  List<Map<String, dynamic>>? _isler;
  String? _hata;

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  Future<void> _yukle() async {
    try {
      final r = await c.istemci.iste('zaman_liste');
      if (!mounted) return;
      setState(() {
        _isler = [
          for (final x in r['isler'] as List)
            (x as Map).cast<String, dynamic>(),
        ];
        _hata = null;
      });
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  Future<void> _kaydet(Map<String, dynamic> is_) async {
    try {
      await c.istemci.iste('zaman_kaydet', {'is': is_});
      await _yukle();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Kaydedilemedi: {e}', {'e': e}))),
        );
      }
    }
  }

  Future<void> _sil(String id) async {
    await c.istemci.iste('zaman_sil', {'id': id});
    await _yukle();
  }

  Future<void> _simdi(String id) async {
    final m = ScaffoldMessenger.of(context);
    try {
      await c.istemci.iste('zaman_calistir', {'id': id});
      m.showSnackBar(
        SnackBar(content: Text(tx('Başlatıldı; oturumlar listesinde.'))),
      );
    } catch (e) {
      m.showSnackBar(
        SnackBar(content: Text(tx('Başlatılamadı: {e}', {'e': e}))),
      );
    }
  }

  Future<void> _duzenle([Map<String, dynamic>? eski]) async {
    final sonuc = await zamanlanmisIsDuzenle(context, c, eski);
    if (sonuc != null) await _kaydet(sonuc);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    if (!c.yetenek('zamanlanmis')) {
      return Text(
        tx('Köprüyü güncelleyince (aşağıda) kullanılabilir.'),
        style: TextStyle(color: r.onSurfaceVariant),
      );
    }
    if (_hata != null) return Text(_hata!, style: TextStyle(color: r.error));
    final isler = _isler;
    if (isler == null) return const LinearProgressIndicator();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isler.isEmpty)
          Text(
            tx(
              'Zamanlanmış iş yok. Ör. her sabah 9\'da sunucuların durumunu özetlet.',
            ),
            style: TextStyle(color: r.onSurfaceVariant),
          ),
        for (final x in isler)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Switch(
              value: x['acik'] != false,
              onChanged: (v) => _kaydet({...x, 'acik': v}),
            ),
            title: Text('${x['ad']}'),
            subtitle: Text(
              '${zamanYazisi(x)}\n${ajanAdi(x['ajan'] as String)}'
              ' · ${(x['sunucu'] as String?) ?? (x['cwd'] as String).yolAdi}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _duzenle(x),
            trailing: PopupMenuButton<String>(
              onSelected: (s) => switch (s) {
                'simdi' => _simdi(x['id'] as String),
                'sil' => _sil(x['id'] as String),
                _ => null,
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'simdi',
                  child: Text(tx('Şimdi çalıştır')),
                ),
                PopupMenuItem(value: 'sil', child: Text(tx('Sil'))),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _duzenle,
            icon: const Icon(Icons.add, size: 16),
            label: Text(tx('İş ekle')),
          ),
        ),
      ],
    );
  }
}

class _IsPenceresi extends StatefulWidget {
  const _IsPenceresi({required this.calisma, this.eski});
  final Calisma calisma;
  final Map<String, dynamic>? eski;

  @override
  State<_IsPenceresi> createState() => _IsPenceresiState();
}

class _IsPenceresiState extends State<_IsPenceresi> {
  late final _ad = TextEditingController(text: widget.eski?['ad'] as String?);
  late final _metin = TextEditingController(
    text: widget.eski?['metin'] as String?,
  );
  late String _saat = widget.eski?['saat'] as String? ?? '09:00';
  late Set<int> _gunler = {
    ...((widget.eski?['gunler'] as List?)?.cast<int>() ?? [0, 1, 2, 3, 4]),
  };
  late final _kontrol = TextEditingController(
    text: widget.eski?['kontrol'] as String?,
  );
  late final _aralik = TextEditingController(
    text: '${widget.eski?['aralik'] ?? 60}',
  );

  /// 'gunler' (belirli saatte), 'bir' (bir kez) ya da 'aralik'.
  late String _tekrar = widget.eski?['aralik'] != null
      ? 'aralik'
      : widget.eski?['tarih'] != null
      ? 'bir'
      : 'gunler';
  late DateTime _tarih =
      DateTime.tryParse('${widget.eski?['tarih'] ?? ''}') ??
      DateTime.now().add(const Duration(days: 1));
  late String _ajan = widget.eski?['ajan'] as String? ?? 'claude';
  late String _mod = widget.eski?['mod'] as String? ?? 'otomatik';

  /// Hedef: `yerel:YOL` ya da `uzak:SUNUCU`.
  late String _hedef = widget.eski?['sunucu'] != null
      ? 'uzak:${widget.eski!['sunucu']}'
      : 'yerel:${widget.eski?['cwd'] ?? widget.calisma.kok ?? ''}';

  @override
  void dispose() {
    _ad.dispose();
    _metin.dispose();
    _kontrol.dispose();
    _aralik.dispose();
    super.dispose();
  }

  Future<void> _saatSec() async {
    final p = _saat.split(':');
    final s = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1])),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (s != null) {
      setState(
        () => _saat =
            '${s.hour.toString().padLeft(2, '0')}:${s.minute.toString().padLeft(2, '0')}',
      );
    }
  }

  Future<void> _tarihSec() async {
    final b = DateTime.now(), son = b.add(const Duration(days: 730));
    final s = await showDatePicker(
      context: context,
      initialDate: _tarih.isBefore(b) ? b : _tarih,
      firstDate: b,
      lastDate: _tarih.isAfter(son) ? _tarih : son,
    );
    if (s != null) setState(() => _tarih = s);
  }

  /// Aralıkla çalışacaksa dakikası; geçersizse null.
  int? get _dakika {
    final n = int.tryParse(_aralik.text.trim());
    return n != null && n >= 10 ? n : null;
  }

  String get _gun =>
      '${_tarih.year}-${'${_tarih.month}'.padLeft(2, '0')}-${'${_tarih.day}'.padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final c = widget.calisma;
    // Bir kez, aralıkla ve kontrol: köprü 0.76+.
    final yeni = c.yetenek('izleme');
    final hedefler = <(String, String)>[
      if (c.kok != null) ('yerel:${c.kok}', tx('Projeler klasörü')),
      for (final p in c.projeler) ('yerel:${p['yol']}', '${p['ad']}'),
      for (final s in c.sunucular)
        ('uzak:${s['ad']}', tx('{ad} (SSH, ana klasör)', {'ad': s['ad']})),
    ];
    if (!hedefler.any((h) => h.$1 == _hedef)) {
      hedefler.insert(0, (_hedef, _hedef.substring(_hedef.indexOf(':') + 1)));
    }
    final gunAdlari = gunKisaAdlari;
    return AlertDialog(
      title: Text(
        widget.eski == null ? tx('Zamanlanmış iş') : tx('İşi düzenle'),
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _ad,
                decoration: InputDecoration(labelText: tx('Ad')),
              ),
              const SizedBox(height: 8),
              if (yeni) ...[
                DropdownButtonFormField<String>(
                  initialValue: _tekrar,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tx('Ne zaman')),
                  items: [
                    for (final (d, ad) in [
                      ('gunler', tx('Seçilen günlerde')),
                      ('bir', tx('Bir kez')),
                      ('aralik', tx('Belirli aralıkla')),
                    ])
                      DropdownMenuItem(
                        value: d,
                        child: Text(ad, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => _tekrar = v ?? _tekrar),
                ),
                const SizedBox(height: 8),
              ],
              if (_tekrar == 'aralik') ...[
                TextField(
                  controller: _aralik,
                  onChanged: (_) => setState(() {}),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: tx('Kaç dakikada bir'),
                    helperMaxLines: 3,
                    helperText: tx('En az 10 dakika'),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (_tekrar == 'bir') ...[
                OutlinedButton.icon(
                  onPressed: _tarihSec,
                  icon: const Icon(Icons.event_rounded, size: 18),
                  label: Text(kisaTarih(_tarih)),
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  if (_tekrar != 'aralik') ...[
                    OutlinedButton.icon(
                      onPressed: _saatSec,
                      icon: const Icon(Icons.schedule, size: 18),
                      label: Text(_saat),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _ajan,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tx('Ajan')),
                      items: [
                        for (final a in [
                          'claude',
                          'codex',
                          'agy',
                          'opencode',
                          if (widget.calisma.yetenek('gemini_ajan') ||
                              _ajan == 'gemini')
                            'gemini',
                          if (_ajan == 'kendi' ||
                              kendiModelVar(widget.calisma.ajanlar))
                            'kendi',
                        ])
                          DropdownMenuItem(
                            value: a,
                            child: Text(
                              ajanAdi(a),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => _ajan = v ?? _ajan),
                    ),
                  ),
                ],
              ),
              if (_tekrar != 'bir') ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  children: [
                    for (var g = 0; g < 7; g++)
                      FilterChip(
                        label: Text(gunAdlari[g]),
                        selected: _gunler.contains(g),
                        onSelected: (v) => setState(() {
                          _gunler = {..._gunler};
                          v ? _gunler.add(g) : _gunler.remove(g);
                        }),
                      ),
                  ],
                ),
              ],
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
              DropdownButtonFormField<String>(
                initialValue: _mod,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tx('Çalışma biçimi'),
                  helperMaxLines: 3,
                  helperText: tx(
                    'Kimse ekranda değilken onay beklerse iş durur.',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'otomatik',
                    child: Text(
                      tx('Otomatik'),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'sor',
                    child: Text(
                      tx('Her adımda sor'),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'duzenle',
                    child: Text(
                      tx('Düzenlemeler serbest'),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'serbest',
                    child: Text(tx('Serbest'), overflow: TextOverflow.ellipsis),
                  ),
                ],
                onChanged: (v) => setState(() => _mod = v ?? _mod),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _metin,
                minLines: 3,
                maxLines: 8,
                decoration: InputDecoration(labelText: tx('İstem')),
              ),
              if (yeni) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _kontrol,
                  style: monospace,
                  decoration: InputDecoration(
                    labelText: tx('Yalnız sorun olursa (isteğe bağlı)'),
                    hintText: 'curl -fsS https://site.com',
                    helperText: tx(
                      'Önce bu komut çalışır; hata vermezse ajan çalışmaz.',
                    ),
                    helperMaxLines: 3,
                  ),
                ),
              ],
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
          onPressed: yeni && _tekrar == 'aralik' && _dakika == null
              ? null
              : () {
                  final uzak = _hedef.startsWith('uzak:');
                  final deger = _hedef.substring(_hedef.indexOf(':') + 1);
                  Navigator.pop(context, {
                    if (widget.eski != null) ...widget.eski!,
                    'ad': _ad.text.trim(),
                    'saat': _saat,
                    'gunler': (_gunler.toList()..sort()),
                    'ajan': _ajan,
                    'mod': _mod,
                    'metin': _metin.text.trim(),
                    if (yeni) ...{
                      'tarih': _tekrar == 'bir' ? _gun : null,
                      'aralik': _tekrar == 'aralik' ? _dakika : null,
                      'kontrol': _kontrol.text.trim(),
                    },
                    'sunucu': uzak ? deger : null,
                    'cwd': uzak ? null : deger,
                    // Sohbetten kurulan iş o sohbetin klasöründe çalışır.
                    'uzak_klasor': !uzak
                        ? null
                        : widget.eski?['sunucu'] == deger
                        ? widget.eski!['uzak_klasor'] ?? '~'
                        : '~',
                  });
                },
          child: Text(tx('Kaydet')),
        ),
      ],
    );
  }
}
