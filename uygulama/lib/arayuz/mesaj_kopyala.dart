import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Fareyle kullanılan masaüstü uygulaması: yazı fareyle seçilir, işler sağ
/// tık menüsündedir (web'de sağ tık tarayıcınındır).
bool get masaustuUygulamasi =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };

/// Seçilebilir yazının sağ tık menüsüne (Kopyala, Tümünü seç) [ek] işler ekler.
SelectableRegionContextMenuBuilder ekliSecimMenusu(
  List<({String ad, VoidCallback yap})> ek,
) =>
    (context, secim) => AdaptiveTextSelectionToolbar.buttonItems(
      anchors: secim.contextMenuAnchors,
      buttonItems: [
        ...secim.contextMenuButtonItems,
        for (final e in ek)
          ContextMenuButtonItem(
            label: e.ad,
            onPressed: () {
              secim.hideToolbar();
              e.yap();
            },
          ),
      ],
    );

/// Metni panoya kopyalayan küçük düğme; kopyalayınca kısa süre onay gösterir.
class KopyalaDugmesi extends StatefulWidget {
  const KopyalaDugmesi({
    super.key,
    required this.metin,
    required this.ipucu,
    required this.kopyalandi,
  });

  /// Kopyalanacak metin; null dönerse kopyalanmaz (alınamadı).
  final FutureOr<String?> Function() metin;
  final String ipucu;
  final String kopyalandi;

  @override
  State<KopyalaDugmesi> createState() => _KopyalaDugmesiState();
}

class _KopyalaDugmesiState extends State<KopyalaDugmesi> {
  bool _kopyalandi = false;
  Timer? _sayac;

  @override
  void dispose() {
    _sayac?.cancel();
    super.dispose();
  }

  Future<void> _kopyala() async {
    final metin = await widget.metin();
    if (metin == null) return;
    await Clipboard.setData(ClipboardData(text: metin));
    unawaited(HapticFeedback.selectionClick());
    if (!mounted) return;
    setState(() => _kopyalandi = true);
    _sayac?.cancel();
    _sayac = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _kopyalandi = false);
    });
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: _kopyalandi ? widget.kopyalandi : widget.ipucu,
    visualDensity: VisualDensity.compact,
    iconSize: 17,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    // dokunma alanı korunur, simge metnin hizasında durur
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: _kopyala,
    icon: Icon(_kopyalandi ? Icons.check_rounded : Icons.copy_rounded),
  );
}
