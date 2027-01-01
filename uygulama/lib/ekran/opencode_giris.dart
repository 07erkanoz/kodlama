import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../servis/tarayici.dart';
import '../arayuz/tarayici_secenekleri.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';

/// OpenCode'a sağlayıcı girişi, terminalsiz: köprü OpenCode'un kendi giriş
/// API'sini kullanır. Cihazla girişte (OpenCode hesabı, GitHub Copilot,
/// ChatGPT…) bağlantı ve kod burada gösterilir; anahtarlı sağlayıcıda anahtar
/// yapıştırılır. Kimlik bilgisi OpenCode'un kendi dosyasına gider; Atölye
/// saklamaz.
Future<void> opencodeGirisi(BuildContext context, Calisma c) async {
  await Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => _OpencodeGirisSayfasi(calisma: c)));
  await c.yenile();
}

class _OpencodeGirisSayfasi extends StatefulWidget {
  const _OpencodeGirisSayfasi({required this.calisma});
  final Calisma calisma;

  @override
  State<_OpencodeGirisSayfasi> createState() => _OpencodeGirisSayfasiState();
}

class _OpencodeGirisSayfasiState extends State<_OpencodeGirisSayfasi> {
  Calisma get c => widget.calisma;
  late Future<List<Map<String, dynamic>>> _liste = _getir();
  String _ara = '';

  Future<List<Map<String, dynamic>>> _getir() async {
    final r = await c.istemci.iste('opencode_entegrasyonlar');
    return ((r['entegrasyonlar'] as List?) ?? const [])
        .cast<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
  }

  void _yenile() => setState(() => _liste = _getir());

  void _mesaj(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _sec(Map<String, dynamic> e) async {
    final yontemler = ((e['yontemler'] as List?) ?? const [])
        .cast<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
    if (yontemler.isEmpty) return;
    final y = yontemler.length == 1
        ? yontemler.first
        : await showModalBottomSheet<Map<String, dynamic>>(
            context: context,
            showDragHandle: true,
            builder: (context) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    child: Text(
                      tx('{ad} · giriş yöntemi', {'ad': e['ad']}),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  for (final y in yontemler)
                    ListTile(
                      leading: Icon(
                        y['tur'] == 'anahtar'
                            ? Icons.key_rounded
                            : Icons.open_in_browser_rounded,
                      ),
                      title: Text(y['etiket'] as String? ?? ''),
                      subtitle: Text(
                        y['tur'] == 'anahtar'
                            ? tx('Sağlayıcının verdiği anahtarı yapıştır')
                            : tx('Tarayıcıda hesabınla giriş yap'),
                      ),
                      onTap: () => Navigator.pop(context, y),
                    ),
                ],
              ),
            ),
          );
    if (y == null || !mounted) return;
    final cevap = await _form(y);
    if (cevap == null || !mounted) return;
    if (y['tur'] == 'anahtar') {
      await _anahtar(e, cevap);
    } else {
      await _cihaz(e, y, cevap);
    }
  }

  /// Yöntemin istediği ek bilgiler (ör. GitHub.com / Enterprise). Gizli ya da
  /// varsayılanı olan alanlar sorulmaz; seçenekli alan listeden seçilir.
  Future<Map<String, dynamic>?> _form(Map<String, dynamic> y) async {
    final cevap = <String, dynamic>{};
    for (final f in ((y['form'] as List?) ?? const []).cast<Map>()) {
      final anahtar = f['key'] as String? ?? '';
      if (anahtar.isEmpty) continue;
      // Yalnız önceki bir cevaba bağlı sorulan alan (OpenCode 1.19: when).
      if (f['when'] case {
        'key': final String k,
        'op': final String op,
        'value': final v,
      }) {
        final esit = '${cevap[k] ?? ''}' == '$v';
        if (op == 'eq' ? !esit : esit) continue;
      }
      final secenekler = ((f['options'] as List?) ?? const []).cast<Map>();
      if (f['hidden'] == true || (secenekler.isEmpty && f['default'] != null)) {
        if (f['default'] != null) cevap[anahtar] = f['default'];
        continue;
      }
      if (secenekler.isNotEmpty) {
        final s = await showDialog<String>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(f['title'] as String? ?? anahtar),
            children: [
              for (final o in secenekler)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, o['value'] as String),
                  child: ListTile(
                    title: Text(o['label'] as String? ?? '${o['value']}'),
                    subtitle: o['description'] == null
                        ? null
                        : Text(o['description'] as String),
                  ),
                ),
            ],
          ),
        );
        if (s == null) return null;
        cevap[anahtar] = s;
      } else {
        final s = await _metinSor(
          f['title'] as String? ?? anahtar,
          ipucu: f['placeholder'] as String?,
        );
        if (s == null) return null;
        if (s.isNotEmpty) cevap[anahtar] = s;
      }
      if (!mounted) return null;
    }
    return cevap;
  }

  Future<String?> _metinSor(
    String baslik, {
    String? ipucu,
    bool gizli = false,
  }) {
    final kutu = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(baslik),
        content: TextField(
          controller: kutu,
          autofocus: true,
          obscureText: gizli,
          decoration: InputDecoration(
            hintText: ipucu,
            suffixIcon: IconButton(
              tooltip: tx('Yapıştır'),
              icon: const Icon(Icons.content_paste_rounded),
              onPressed: () async {
                final p = await Clipboard.getData(Clipboard.kTextPlain);
                if (p?.text != null) kutu.text = p!.text!.trim();
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, kutu.text.trim()),
            child: Text(tx('Tamam')),
          ),
        ],
      ),
    );
  }

  Future<void> _anahtar(
    Map<String, dynamic> e,
    Map<String, dynamic> cevap,
  ) async {
    final anahtar = await _metinSor(
      tx('{ad} anahtarı', {'ad': e['ad']}),
      ipucu: tx('Anahtarı yapıştır'),
      gizli: true,
    );
    if (anahtar == null || anahtar.isEmpty || !mounted) return;
    try {
      await c.istemci.iste('opencode_anahtar', {
        'entegrasyon': e['id'],
        'anahtar': anahtar,
        if (cevap.isNotEmpty) 'cevap': cevap,
      });
      _mesaj(tx('{ad} bağlandı', {'ad': e['ad']}));
      _yenile();
    } catch (h) {
      _mesaj(tx('Kaydedilemedi: {h}', {'h': h}));
    }
  }

  Future<void> _cihaz(
    Map<String, dynamic> e,
    Map<String, dynamic> y,
    Map<String, dynamic> cevap,
  ) async {
    Map<String, dynamic> d;
    try {
      d = await c.istemci.iste('opencode_giris_baslat', {
        'entegrasyon': e['id'],
        'yontem': y['id'],
        if (cevap.isNotEmpty) 'cevap': cevap,
      });
    } catch (h) {
      _mesaj(tx('Giriş başlatılamadı: {h}', {'h': h}));
      return;
    }
    if (!mounted) return;
    final tamam = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CihazGirisi(calisma: c, entegrasyon: e, deneme: d),
    );
    if (tamam == true) {
      _mesaj(tx('{ad} bağlandı', {'ad': e['ad']}));
      _yenile();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tx('OpenCode girişi · {yer}', {'yer': c.kopruEtiketi})),
        actions: [
          IconButton(
            tooltip: tx('Yenile'),
            onPressed: _yenile,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _liste,
        builder: (context, s) {
          if (s.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  tx('Sağlayıcılar alınamadı: {h}', {'h': s.error}),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          if (!s.hasData) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 14),
                  Text(tx('OpenCode açılıyor…')),
                ],
              ),
            );
          }
          final ara = _ara.toLowerCase();
          final liste = [
            for (final e in s.data!)
              if (ara.isEmpty ||
                  (e['ad'] as String).toLowerCase().contains(ara) ||
                  (e['id'] as String).contains(ara))
                e,
          ];
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  tx(
                    'Ücretsiz modeller girişsiz çalışır. Başka sağlayıcıların modelleri için hesabınla gir ya da anahtarını yapıştır.',
                  ),
                  style: t.textTheme.bodySmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: tx('Sağlayıcı ara'),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _ara = v),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: liste.length,
                  itemBuilder: (context, i) {
                    final e = liste[i];
                    final yontemler = ((e['yontemler'] as List?) ?? const [])
                        .cast<Map>();
                    final cihaz = yontemler.any((y) => y['tur'] == 'oauth');
                    return ListTile(
                      title: Text(e['ad'] as String),
                      subtitle: Text(
                        cihaz
                            ? (yontemler.any((y) => y['tur'] == 'anahtar')
                                  ? tx('Hesapla giriş ya da anahtar')
                                  : tx('Hesapla giriş'))
                            : tx('Anahtar'),
                      ),
                      trailing: e['bagli'] == true
                          ? const Icon(
                              Icons.check_circle,
                              color: Color(0xFF16A34A),
                            )
                          : const Icon(Icons.chevron_right),
                      onTap: () => _sec(e),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Cihazla giriş: kod gösterilir (panoya da kopyalanır), tarayıcıda açılır;
/// köprü OpenCode'a "bitti mi" diye sorar. Kodu yapıştırma isteyen yöntemde
/// kutu çıkar.
class _CihazGirisi extends StatefulWidget {
  const _CihazGirisi({
    required this.calisma,
    required this.entegrasyon,
    required this.deneme,
  });
  final Calisma calisma;
  final Map<String, dynamic> entegrasyon;
  final Map<String, dynamic> deneme;

  @override
  State<_CihazGirisi> createState() => _CihazGirisiState();
}

class _CihazGirisiState extends State<_CihazGirisi> {
  Timer? _saat;
  String? _hata;
  bool _gonderiyor = false;

  /// Pencere kapandı ya da kapanıyor: ikinci kez pop edilmesin.
  bool _bitti = false;

  /// Bir durum sorgusu sürüyor: yenisi atılmaz (yanıtlar üst üste binmesin).
  bool _soruluyor = false;

  /// Üst üste başarısız sorgu sayısı; birkaç kez olursa hata gösterilir.
  int _ardisikHata = 0;
  bool _sorguHatasi = false;
  final _kod = TextEditingController();

  Map<String, dynamic> get d => widget.deneme;
  String get _eid => widget.entegrasyon['id'] as String;
  bool get _yapistir => d['mod'] == 'code' || d['yapistir'] == true;

  @override
  void initState() {
    super.initState();
    final kod = d['kod'] as String?;
    if (kod != null) Clipboard.setData(ClipboardData(text: kod));
    _saat = Timer.periodic(const Duration(seconds: 2), (_) => _sor());
  }

  @override
  void dispose() {
    _saat?.cancel();
    _kod.dispose();
    super.dispose();
  }

  Future<void> _sor() async {
    if (_bitti || _soruluyor) return;
    _soruluyor = true;
    try {
      final r = await widget.calisma.istemci.iste('opencode_giris_durum', {
        'entegrasyon': _eid,
        'deneme': d['deneme'],
      });
      if (!mounted || _bitti) return;
      _ardisikHata = 0;
      if (_sorguHatasi) {
        setState(() {
          _sorguHatasi = false;
          _hata = null;
        });
      }
      switch (r['durum']) {
        case 'complete':
          _saat?.cancel();
          _bitti = true;
          girisPenceresiniKapat(context, true);
        case 'failed':
          _saat?.cancel();
          setState(
            () => _hata = r['mesaj'] as String? ?? tx('Giriş başarısız'),
          );
        case 'expired':
          _saat?.cancel();
          setState(() => _hata = tx('Sürenin dolması: girişi yeniden başlat.'));
      }
    } catch (h) {
      // Tek tük hata (kısa kopma) yok sayılır; sürerse kullanıcı görsün.
      if (++_ardisikHata >= 3 && mounted && !_bitti) {
        setState(() {
          _sorguHatasi = true;
          _hata = tx('Giriş durumu alınamadı: {h}', {'h': h});
        });
      }
    } finally {
      _soruluyor = false;
    }
  }

  Future<void> _tamamla() async {
    setState(() => _gonderiyor = true);
    try {
      await widget.calisma.istemci.iste('opencode_giris_tamamla', {
        'entegrasyon': _eid,
        'deneme': d['deneme'],
        'kod': _kod.text.trim(),
      });
      await _sor();
    } catch (h) {
      if (mounted) setState(() => _hata = '$h');
    } finally {
      if (mounted) setState(() => _gonderiyor = false);
    }
  }

  Future<void> _iptal() async {
    if (_bitti) return;
    _bitti = true;
    _saat?.cancel();
    unawaited(
      widget.calisma.istemci
          .iste('opencode_giris_iptal', {
            'entegrasyon': _eid,
            'deneme': d['deneme'],
          })
          .catchError((_) => <String, dynamic>{}),
    );
    if (mounted) Navigator.pop(context, false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final kod = d['kod'] as String?;
    final url = d['url'] as String?;
    return AlertDialog(
      title: Text(tx('{ad} girişi', {'ad': widget.entegrasyon['ad']})),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (kod != null) ...[
              Text(tx('1. Bu kodu kopyaladım; tarayıcıda istenince yapıştır:')),
              const SizedBox(height: 8),
              InkWell(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: kod));
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(tx('Kod kopyalandı'))));
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: t.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      kod,
                      style: t.textTheme.headlineSmall?.copyWith(
                        fontFamily: 'monospace',
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ] else if ((d['talimat'] as String?)?.isNotEmpty == true) ...[
              Text(d['talimat'] as String),
              const SizedBox(height: 14),
            ],
            if (url != null)
              FilledButton.icon(
                onPressed: () => Tarayici.ac(Uri.parse(url)),
                icon: const Icon(Icons.open_in_browser),
                label: Text(
                  kod != null ? tx('2. Tarayıcıda aç') : tx('Tarayıcıda aç'),
                ),
              ),
            if (url != null)
              TarayiciSecenekleri(adres: Uri.parse(url), kodGerek: _yapistir),
            if (_yapistir) ...[
              const SizedBox(height: 14),
              TextField(
                controller: _kod,
                decoration: InputDecoration(
                  labelText: tx('Tarayıcının verdiği kod'),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.tonal(
                onPressed: _gonderiyor ? null : _tamamla,
                child: Text(tx('Tamamla')),
              ),
            ],
            const SizedBox(height: 14),
            if (_hata != null)
              Text(_hata!, style: TextStyle(color: t.colorScheme.error))
            else
              Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(tx('Girişin bekleniyor…'))),
                ],
              ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: _iptal, child: Text(tx('Kapat')))],
    );
  }
}
