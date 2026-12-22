import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../model/calisma.dart';
import '../model/terminal_oturumu.dart';
import '../servis/kopru_istemci.dart';
import '../dil/dil.dart';
import 'canli_masaustu.dart' show makineSec;

/// Terminali açılabilen makineler (kimlik, ad), etkin olan başta. Telefonun
/// kendi köprüsü yalnız etkinse sayılır: seçim sorusu boşuna çıkmasın.
List<(String, String)> terminalMakineleri(Calisma c) => [
  if (c.baglanti == BaglantiDurumu.bagli && c.yetenek('terminal'))
    (c.etkinMakine, c.kopruEtiketi),
  for (final m in c.arkaMakineler.values)
    if (m.id != 'yerel' &&
        m.baglanti == BaglantiDurumu.bagli &&
        m.yetenekler.contains('terminal'))
      (m.id, m.ad),
];

/// Tek dokunuş: bir makine varsa terminali doğrudan açılır, birkaçsa sorulur.
/// Sayfadan çıkınca kabuk kapanmaz; yeniden açılınca kaldığı yerden sürer.
Future<void> makineTerminaliniAc(BuildContext context, Calisma c) async {
  final m = await makineSec(
    context,
    terminalMakineleri(c),
    Icons.terminal_rounded,
  );
  if (m == null || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => TerminalSayfasi(
        calisma: c,
        cwd: '',
        oturum: c.makineTerminali(m.$1),
        baslik: 'Terminal · ${m.$2}',
      ),
    ),
  );
}

/// Proje klasöründe gerçek bir kabuk. Telefon klavyesinde olmayan tuşlar
/// (Esc, Tab, Ctrl+C, oklar…) alttaki çubuktadır.
class TerminalSayfasi extends StatefulWidget {
  const TerminalSayfasi({
    super.key,
    required this.calisma,
    required this.cwd,
    this.oturum,
    this.baslik,
    this.ipucu,
  });

  final Calisma calisma;
  final String cwd;

  /// Hazır terminal (sunucu ya da ajanın açtığı); yoksa [cwd]'de kabuk.
  final TerminalOturumu? oturum;
  final String? baslik;

  /// Üstte gösterilen kısa yönerge (ör. "Enter'a bas, parolanı gir").
  final String? ipucu;

  @override
  State<TerminalSayfasi> createState() => _TerminalSayfasiState();
}

class _TerminalSayfasiState extends State<TerminalSayfasi> {
  late final TerminalOturumu t =
      widget.oturum ?? widget.calisma.terminal(widget.cwd);
  final _odak = FocusNode();

  @override
  void initState() {
    super.initState();
    t.baslat();
  }

  @override
  void dispose() {
    _odak.dispose();
    super.dispose();
  }

  static const _tema = TerminalTheme(
    cursor: Color(0xFFE5E7EB),
    selection: Color(0x664F46E5),
    foreground: Color(0xFFE5E7EB),
    background: Color(0xFF0F1117),
    black: Color(0xFF1F2937),
    red: Color(0xFFF87171),
    green: Color(0xFF4ADE80),
    yellow: Color(0xFFFACC15),
    blue: Color(0xFF60A5FA),
    magenta: Color(0xFFC084FC),
    cyan: Color(0xFF22D3EE),
    white: Color(0xFFE5E7EB),
    brightBlack: Color(0xFF6B7280),
    brightRed: Color(0xFFFCA5A5),
    brightGreen: Color(0xFF86EFAC),
    brightYellow: Color(0xFFFDE68A),
    brightBlue: Color(0xFF93C5FD),
    brightMagenta: Color(0xFFD8B4FE),
    brightCyan: Color(0xFF67E8F9),
    brightWhite: Color(0xFFFFFFFF),
    searchHitBackground: Color(0xFFFACC15),
    searchHitBackgroundCurrent: Color(0xFFF97316),
    searchHitForeground: Color(0xFF000000),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _tema.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.baslik ?? 'Terminal'),
            if (t.sunucu != null || widget.cwd.isNotEmpty)
              Text(
                t.sunucu != null
                    ? '${t.sunucu}:${t.klasor ?? '~'}'
                    : widget.cwd,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
        actions: [
          ListenableBuilder(
            listenable: t,
            builder: (context, _) => t.canli
                ? IconButton(
                    tooltip: tx('Kabuğu kapat'),
                    onPressed: () async {
                      await t.kapat();
                      if (context.mounted) Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.power_settings_new),
                  )
                : IconButton(
                    tooltip: tx('Yeni kabuk'),
                    onPressed: t.baslat,
                    icon: const Icon(Icons.refresh),
                  ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (widget.ipucu != null)
              Container(
                width: double.infinity,
                color: const Color(0xFF1E293B),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  widget.ipucu!,
                  style: const TextStyle(
                    color: Color(0xFFFDE68A),
                    fontSize: 13,
                  ),
                ),
              ),
            ListenableBuilder(
              listenable: t,
              builder: (context, _) => t.hata == null
                  ? const SizedBox.shrink()
                  : MaterialBanner(
                      content: Text(
                        tx('Terminal açılamadı: {e}', {'e': t.hata}),
                      ),
                      actions: [
                        TextButton(
                          onPressed: t.baslat,
                          child: Text(tx('Yeniden dene')),
                        ),
                      ],
                    ),
            ),
            Expanded(
              child: TerminalView(
                t.terminal,
                theme: _tema,
                focusNode: _odak,
                autofocus: true,
                deleteDetection: true,
                keyboardType: TextInputType.visiblePassword,
                padding: const EdgeInsets.all(6),
                textStyle: const TerminalStyle(fontSize: 13),
              ),
            ),
            _TusCubugu(t: t, odak: _odak),
          ],
        ),
      ),
    );
  }
}

class _TusCubugu extends StatelessWidget {
  const _TusCubugu({required this.t, required this.odak});
  final TerminalOturumu t;
  final FocusNode odak;

  @override
  Widget build(BuildContext context) {
    const tuslar = [
      ('Esc', '\x1b'),
      ('Tab', '\t'),
      ('Ctrl+C', '\x03'),
      ('Ctrl+D', '\x04'),
      ('Ctrl+Z', '\x1a'),
      ('Ctrl+L', '\x0c'),
      ('↑', '\x1b[A'),
      ('↓', '\x1b[B'),
      ('←', '\x1b[D'),
      ('→', '\x1b[C'),
      ('|', '|'),
      ('~', '~'),
      ('/', '/'),
      ('-', '-'),
    ];
    return Container(
      height: 42,
      color: const Color(0xFF181B24),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        children: [
          // Telefonda terminale uzun basıp yapıştırmak yok: panodaki metin
          // olduğu gibi kabuğa yazılır (anahtar, kod, adres…).
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF0F1117),
                backgroundColor: const Color(0xFF93C5FD),
                minimumSize: const Size(44, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () async {
                final pano = await Clipboard.getData(Clipboard.kTextPlain);
                final metin = pano?.text;
                if (metin != null && metin.isNotEmpty) t.yaz(metin);
                odak.requestFocus();
              },
              icon: const Icon(Icons.content_paste_rounded, size: 15),
              label: Text(tx('Yapıştır'), style: const TextStyle(fontSize: 13)),
            ),
          ),
          for (final (ad, veri) in tuslar)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFE5E7EB),
                  backgroundColor: const Color(0xFF262A36),
                  minimumSize: const Size(44, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: () {
                  t.yaz(veri);
                  odak.requestFocus();
                },
                child: Text(ad, style: const TextStyle(fontSize: 13)),
              ),
            ),
        ],
      ),
    );
  }
}
