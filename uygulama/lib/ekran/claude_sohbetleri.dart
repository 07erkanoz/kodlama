import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/yol.dart';

/// Köprünün makinesindeki Claude sohbetleri (Claude Desktop'un Code sekmesi,
/// Claude Code): seçilen Atölye'de kaldığı yerden sürer. Masaüstü uygulaması
/// kapansa ya da ekranına ulaşılamasa da yarım iş telefondan devam eder.
Future<void> claudeSohbetleriniAc(BuildContext context, Calisma c) async {
  final secilen = await showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ClaudeSohbetleri(calisma: c),
  );
  if (secilen == null || !context.mounted) return;
  try {
    final r = await c.istemci.iste('claude_oturumu_al', {
      'sid': secilen['sid'],
    });
    await c.yenile();
    await c.sec((r['oturum'] as Map).cast<String, dynamic>());
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Sohbet alınamadı: {e}', {'e': e}))),
      );
    }
  }
}

class _ClaudeSohbetleri extends StatefulWidget {
  const _ClaudeSohbetleri({required this.calisma});
  final Calisma calisma;

  @override
  State<_ClaudeSohbetleri> createState() => _ClaudeSohbetleriState();
}

class _ClaudeSohbetleriState extends State<_ClaudeSohbetleri> {
  List<Map<String, dynamic>>? _liste;
  String? _hata;
  List<Map<String, dynamic>> _uygulamalar = const [];
  String? _isleyen;

  @override
  void initState() {
    super.initState();
    _yukle();
    _uygulamalariYukle();
  }

  Future<void> _uygulamalariYukle() async {
    if (!widget.calisma.yetenek('masaustu_ajanlari')) return;
    try {
      final r = await widget.calisma.istemci.iste('masaustu_ajanlari');
      if (!mounted) return;
      setState(() {
        _uygulamalar = [
          for (final u in (r['uygulamalar'] as List? ?? const []))
            (u as Map).cast<String, dynamic>(),
        ];
      });
    } catch (_) {}
  }

  Future<void> _uygulama(
    Map<String, dynamic> u, {
    required bool yeniden,
  }) async {
    if (yeniden) {
      final evet = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tx('{ad} yeniden başlatılsın mı?', {'ad': u['ad']})),
          content: Text(
            tx(
              'Uygulama kapatılıp yeniden açılır. İçinde çalışan işler '
              'durur; sohbetler kaybolmaz.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tx('Vazgeç')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tx('Yeniden başlat')),
            ),
          ],
        ),
      );
      if (evet != true) return;
    }
    setState(() => _isleyen = u['kimlik'] as String);
    try {
      await widget.calisma.istemci.iste('masaustu_ajani_ac', {
        'kimlik': u['kimlik'],
        'yeniden': yeniden,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('{ad} açıldı.', {'ad': u['ad']}))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _isleyen = null);
      await _uygulamalariYukle();
    }
  }

  Future<void> _yukle() async {
    try {
      final r = await widget.calisma.istemci.iste('claude_oturumlari');
      if (!mounted) return;
      setState(() {
        _liste = [
          for (final o in (r['oturumlar'] as List? ?? const []))
            (o as Map).cast<String, dynamic>(),
        ];
      });
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final liste = _liste;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(
                tx('Bilgisayardaki Claude sohbetleri'),
                style: t.textTheme.titleMedium,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                tx(
                  '{m} üzerindeki Claude Desktop ve Claude Code sohbetleri. '
                  'Seçtiğin sohbet Atölye\'de kaldığı yerden sürer; Claude '
                  'konuşmanın tamamını bilir. Kopya olarak açılır, masaüstündeki '
                  'sohbet olduğu gibi kalır.',
                  {'m': widget.calisma.kopruEtiketi},
                ),
                style: t.textTheme.bodySmall?.copyWith(
                  color: r.onSurfaceVariant,
                ),
              ),
            ),
            for (final u in _uygulamalar)
              ListTile(
                dense: true,
                leading: Icon(
                  u['calisiyor'] == true
                      ? Icons.check_circle
                      : Icons.power_settings_new,
                  color: u['calisiyor'] == true
                      ? const Color(0xFF22C55E)
                      : r.onSurfaceVariant,
                ),
                title: Text(u['ad'] as String? ?? ''),
                subtitle: Text(
                  u['calisiyor'] != true
                      ? tx('Kapalı')
                      : Dil.ingilizce
                      ? 'Open' // tx('Açık') açık temadır
                      : 'Açık',
                ),
                trailing: _isleyen == u['kimlik']
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : u['calisiyor'] == true
                    ? TextButton(
                        onPressed: _isleyen != null
                            ? null
                            : () => _uygulama(u, yeniden: true),
                        child: Text(tx('Yeniden başlat')),
                      )
                    : FilledButton.tonal(
                        onPressed: _isleyen != null
                            ? null
                            : () => _uygulama(u, yeniden: false),
                        child: Text(tx('Aç')),
                      ),
              ),
            if (_uygulamalar.isNotEmpty) Divider(color: r.outlineVariant),
            if (_hata != null)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(_hata!, style: TextStyle(color: r.error)),
              )
            else if (liste == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (liste.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(tx('Bu makinede Claude sohbeti bulunamadı.')),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: liste.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: r.outlineVariant),
                  itemBuilder: (_, i) {
                    final o = liste[i];
                    final masaustu = o['nereden'] == 'claude-desktop';
                    return ListTile(
                      leading: Icon(
                        masaustu
                            ? Icons.desktop_windows_outlined
                            : Icons.terminal,
                        color: r.onSurfaceVariant,
                      ),
                      title: Text(
                        o['baslik'] as String? ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          (o['cwd'] as String? ?? '').yolAdi,
                          goreliZaman(o['guncelleme'] as num?),
                          if (o['atolyede'] == true) tx('Atölye\'de var'),
                          if ((o['son'] as String?)?.isNotEmpty == true)
                            o['son'] as String,
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.pop(context, o),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
