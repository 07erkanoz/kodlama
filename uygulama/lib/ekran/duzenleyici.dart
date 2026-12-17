import 'package:flutter/material.dart';
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';
import 'package:re_highlight/styles/atom-one-light.dart';

import '../arayuz/kod_blogu.dart';
import '../model/calisma.dart';
import '../dil/dil.dart';
import '../model/yol.dart';

/// Uzantıya göre sözdizimi renklendirme kuralı (yoksa düz metin).
Mode? _dil(String yol) {
  final ad = yol.yolAdi.toLowerCase();
  if (ad == 'dockerfile') return kodDili(ad)?.$2;
  // Uzantısız dosya (Makefile, LICENSE): düz metin
  if (!ad.contains('.')) return null;
  return kodDili(ad.split('.').last)?.$2;
}

/// Bir metin dosyasını düzenler ve köprü üzerinden kaydeder. Dosya okunduktan
/// sonra (örneğin ajan tarafından) değiştiyse kaydederken sorar.
class DosyaDuzenleyici extends StatefulWidget {
  const DosyaDuzenleyici({
    super.key,
    required this.calisma,
    required this.yol,
    required this.metin,
    required this.mtime,
  });

  final Calisma calisma;
  final String yol;
  final String metin;
  final double? mtime;

  @override
  State<DosyaDuzenleyici> createState() => _DosyaDuzenleyiciState();
}

class _DosyaDuzenleyiciState extends State<DosyaDuzenleyici> {
  late final _d = CodeLineEditingController.fromText(widget.metin);
  late String _kayitli = widget.metin;
  late double? _mtime = widget.mtime;
  bool _kaydediliyor = false;
  bool _kaydirma = false;

  bool get _degisti => _d.text != _kayitli;

  @override
  void initState() {
    super.initState();
    _d.addListener(_degisim);
  }

  bool _sonDurum = false;
  void _degisim() {
    final d = _degisti;
    if (d != _sonDurum) setState(() => _sonDurum = d);
  }

  @override
  void dispose() {
    _d.removeListener(_degisim);
    _d.dispose();
    super.dispose();
  }

  Future<bool> _kaydet({bool zorla = false}) async {
    if (_kaydediliyor) return false;
    setState(() => _kaydediliyor = true);
    final metin = _d.text;
    try {
      final r = await widget.calisma.istemci.iste('yaz', {
        'yol': widget.yol,
        'metin': metin,
        'once': _mtime,
        'zorla': zorla,
      });
      _kayitli = metin;
      _mtime = (r['mtime'] as num?)?.toDouble();
      _sonDurum = _degisti;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tx('Kaydedildi.')),
            duration: const Duration(seconds: 1),
          ),
        );
      }
      return true;
    } catch (e) {
      if (!mounted) return false;
      if ('$e'.contains('degisti')) {
        final ustune = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tx('Dosya değişti')),
            content: Text(
              tx(
                'Sen düzenlerken dosya başka biri (muhtemelen ajan) tarafından '
                'değiştirildi. Kendi halini üstüne yazarsan o değişiklikler kaybolur.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tx('Vazgeç')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tx('Üstüne yaz')),
              ),
            ],
          ),
        );
        if (ustune == true) {
          setState(() => _kaydediliyor = false);
          return _kaydet(zorla: true);
        }
        return false;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Kaydedilemedi: {e}', {'e': e}))),
      );
      return false;
    } finally {
      if (mounted) setState(() => _kaydediliyor = false);
    }
  }

  Future<void> _cikis() async {
    final secim = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Kaydedilmemiş değişiklikler')),
        content: Text(tx('Çıkmadan önce kaydedilsin mi?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'at'),
            child: Text(tx('Kaydetme')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'kaydet'),
            child: Text(tx('Kaydet')),
          ),
        ],
      ),
    );
    if (!mounted || secim == null) return;
    if (secim == 'kaydet' && !await _kaydet()) return;
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final koyu = t.brightness == Brightness.dark;
    final dil = _dil(widget.yol);
    return PopScope(
      canPop: !_degisti,
      onPopInvokedWithResult: (bitti, _) {
        if (!bitti) _cikis();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            '${_degisti ? '• ' : ''}${widget.yol.yolAdi}',
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            ValueListenableBuilder(
              valueListenable: _d,
              builder: (context, _, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: tx('Geri al'),
                    onPressed: _d.canUndo ? _d.undo : null,
                    icon: const Icon(Icons.undo),
                  ),
                  IconButton(
                    tooltip: tx('Yinele'),
                    onPressed: _d.canRedo ? _d.redo : null,
                    icon: const Icon(Icons.redo),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: _kaydirma
                  ? tx('Satırları kaydırma')
                  : tx('Satırları kaydır'),
              isSelected: _kaydirma,
              onPressed: () => setState(() => _kaydirma = !_kaydirma),
              icon: const Icon(Icons.wrap_text),
            ),
            IconButton(
              tooltip: tx('Kaydet (Ctrl+S)'),
              onPressed: _degisti && !_kaydediliyor ? () => _kaydet() : null,
              icon: _kaydediliyor
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          child: CodeEditor(
            controller: _d,
            autofocus: false,
            // Ctrl+S düzenleyicinin kendi kısayolu: kaydet.
            shortcutOverrideActions: {
              CodeShortcutSaveIntent: CallbackAction<CodeShortcutSaveIntent>(
                onInvoke: (_) => _kaydet(),
              ),
            },
            wordWrap: _kaydirma,
            style: CodeEditorStyle(
              fontSize: 13.5,
              fontFamily: 'monospace',
              fontHeight: 1.5,
              backgroundColor: r.surface,
              textColor: r.onSurface,
              cursorColor: r.primary,
              selectionColor: r.primary.withValues(alpha: .25),
              cursorLineColor: r.onSurface.withValues(alpha: .04),
              codeTheme: CodeHighlightTheme(
                languages: {
                  if (dil != null) 'kod': CodeHighlightThemeMode(mode: dil),
                },
                theme: koyu ? atomOneDarkTheme : atomOneLightTheme,
              ),
            ),
            indicatorBuilder:
                (context, editingController, chunkController, notifier) => Row(
                  children: [
                    DefaultCodeLineNumber(
                      controller: editingController,
                      notifier: notifier,
                    ),
                    DefaultCodeChunkIndicator(
                      width: 16,
                      controller: chunkController,
                      notifier: notifier,
                    ),
                  ],
                ),
          ),
        ),
      ),
    );
  }
}
