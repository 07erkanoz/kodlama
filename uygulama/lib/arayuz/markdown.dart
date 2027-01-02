// Folio'nun yapay zekâ yanıt çizicisinden (lib/ui/ai/ai_markdown.dart) uyarlandı.
// Ekler: satır içi koddaki dosya yolları ve bağlantılar [Markdown.onLink] ile açılır.
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md;

import '../dil/dil.dart';
import '../model/yol.dart';
import 'kod_blogu.dart';
import 'mesaj_kopyala.dart';

/// An AI program's answer as it wrote it, Markdown drawn: headings,
/// paragraphs, bold and italic, lists, tables, quotes and code. Selectable
/// as one text. Links are shown, not followed. What is named in [links]
/// (a citation as it is written) is drawn as a link wherever it stands and
/// tells where it was pressed; a fenced block whose language [block] takes
/// (```belge) is drawn by it.
class Markdown extends StatefulWidget {
  const Markdown(
    this.text, {
    super.key,
    this.size = 13.5,
    this.links = const {},
    this.block,
    this.onLink,
    this.mesaj = false,
    this.renk,
  });

  final String text;
  final double size;
  final Map<String, void Function(Offset at)> links;
  final Widget? Function(String language, String text)? block;

  /// Bir bağlantıya ya da dosya yoluna benzeyen satır içi koda basıldı.
  final void Function(String target)? onLink;

  /// Sohbet mesajı: masaüstünde sağ tık menüsünde "Mesajı kopyala" da çıkar.
  final bool mesaj;

  /// Yazının rengi; null: temanın yazı rengi.
  final Color? renk;

  @override
  State<Markdown> createState() => _MarkdownState();
}

/// En üst düzeyde çizilmiş bir blok.
class _Cizili {
  _Cizili(this.node, this.taps, this.widgets);
  final md.Node node;
  final List<TapGestureRecognizer> taps;
  final List<Widget> widgets;
}

class _MarkdownState extends State<Markdown> {
  static final _varsayilanMenu = ekliSecimMenusu(const []);

  /// Çizilmekte olan bloğun dokunma tanıyıcıları (bloğuyla yaşar, bırakılır).
  var _taps = <TapGestureRecognizer>[];

  /// Çizilmiş en üst bloklar: yanıt akarken yalnız değişen (çoğunlukla son)
  /// blok yeniden kurulur, öncekilerin aynı widget'ı kalır.
  var _cizili = <_Cizili>[];
  Object? _kosul;

  String get text => widget.text;
  List<md.Node>? _nodes;
  String? _nodesFor;
  double get size => widget.size;

  static void _birak(Iterable<_Cizili> bloklar) {
    for (final b in bloklar) {
      for (final t in b.taps) {
        t.dispose();
      }
    }
  }

  @override
  void dispose() {
    _birak(_cizili);
    super.dispose();
  }

  List<_Cizili> _ciz(List<md.Node> nodes, TextStyle base, ColorScheme scheme) {
    final kosul = (
      scheme,
      size,
      widget.renk,
      widget.onLink,
      widget.block,
      widget.links.isEmpty ? null : widget.links,
    );
    final eski = _kosul == kosul && widget.links.isEmpty
        ? _cizili
        : const <_Cizili>[];
    final yeni = <_Cizili>[
      for (final (i, n) in nodes.indexed)
        if (i < eski.length && _ayni(eski[i].node, n))
          eski[i]
        else
          _Cizili(n, _taps = [], _block(n, base, scheme, 0)),
    ];
    final kalan = Set<_Cizili>.identity()..addAll(yeni);
    _birak(_cizili.where((b) => !kalan.contains(b)));
    _kosul = kosul;
    return _cizili = yeni;
  }

  static bool _ayni(md.Node a, md.Node b) {
    if (identical(a, b)) return true;
    if (a is md.Text) return b is md.Text && a.text == b.text;
    if (a is! md.Element || b is! md.Element || a.tag != b.tag) return false;
    final (x, y) = (a.children, b.children);
    if (x?.length != y?.length || !mapEquals(a.attributes, b.attributes)) {
      return false;
    }
    for (var i = 0; i < (x?.length ?? 0); i++) {
      if (!_ayni(x![i], y![i])) return false;
    }
    return true;
  }

  /// [text] with what [Markdown.links] names made links.
  InlineSpan _linked(String text, TextStyle style) {
    final links = widget.links;
    if (links.isEmpty || text.length < 3) return TextSpan(text: text);
    final found = <(int, String)>[];
    for (final key in links.keys) {
      if (key.length < 3) continue;
      var from = 0;
      while (true) {
        final at = text.indexOf(key, from);
        if (at < 0) break;
        found.add((at, key));
        from = at + key.length;
      }
    }
    if (found.isEmpty) return TextSpan(text: text);
    // The earliest first, the longest of those that begin together.
    found.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : b.$2.length.compareTo(a.$2.length);
    });
    final color = Theme.of(context).colorScheme.primary;
    final spans = <InlineSpan>[];
    var done = 0;
    for (final (at, key) in found) {
      if (at < done) continue;
      if (at > done) spans.add(TextSpan(text: text.substring(done, at)));
      final tap = TapGestureRecognizer()
        ..onTapUp = (d) => links[key]?.call(d.globalPosition);
      _taps.add(tap);
      spans.add(
        TextSpan(
          text: key,
          recognizer: tap,
          mouseCursor: SystemMouseCursors.click,
          style: TextStyle(
            color: color,
            decoration: TextDecoration.underline,
            decorationColor: color.withValues(alpha: .45),
          ),
        ),
      );
      done = at + key.length;
    }
    if (done < text.length) spans.add(TextSpan(text: text.substring(done)));
    return TextSpan(children: spans);
  }

  @override
  Widget build(BuildContext context) {
    // Sohbet her olayda yeniden çizilir; metin aynıysa yeniden ayrıştırma.
    if (_nodesFor != text) {
      _nodes = md.Document(
        extensionSet: md.ExtensionSet.gitHubFlavored,
        encodeHtml: false,
      ).parseLines(text.replaceAll('\r\n', '\n').split('\n'));
      _nodesFor = text;
    }
    final nodes = _nodes!;
    final scheme = Theme.of(context).colorScheme;
    final base = TextStyle(
      fontSize: size,
      height: 1.65,
      color: widget.renk ?? scheme.onSurface,
    );
    return SelectionArea(
      contextMenuBuilder: widget.mesaj && masaustuUygulamasi
          ? ekliSecimMenusu([
              (
                ad: tx('Mesajı kopyala'),
                yap: () => Clipboard.setData(ClipboardData(text: text)),
              ),
            ])
          : _varsayilanMenu,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final b in _ciz(nodes, base, scheme)) ...b.widgets],
      ),
    );
  }

  List<Widget> _block(
    md.Node node,
    TextStyle base,
    ColorScheme scheme,
    int depth,
  ) {
    if (node is md.Text) {
      return [_para(Text.rich(TextSpan(text: node.text, style: base)))];
    }
    if (node is! md.Element) return const [];
    final e = node;
    switch (e.tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final step = {'h1': 6.0, 'h2': 4.0, 'h3': 2.0}[e.tag] ?? 1.0;
        return [
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 6),
            child: Text.rich(
              _inline(
                e.children,
                base.copyWith(
                  fontSize: size + step,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
            ),
          ),
        ];
      case 'p':
        return [_para(Text.rich(_inline(e.children, base)))];
      case 'ul' || 'ol':
        final ordered = e.tag == 'ol';
        final start = int.tryParse(e.attributes['start'] ?? '') ?? 1;
        var i = 0;
        return [
          Padding(
            padding: EdgeInsets.only(left: depth == 0 ? 2 : 14, bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in e.children ?? const <md.Node>[])
                  if (item is md.Element && item.tag == 'li')
                    _item(
                      ordered ? '${start + i++}.' : '•',
                      item,
                      base,
                      scheme,
                      depth,
                    ),
              ],
            ),
          ),
        ];
      case 'blockquote':
        return [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: scheme.outlineVariant, width: 3),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final c in e.children ?? const <md.Node>[])
                  ..._block(
                    c,
                    base.copyWith(color: scheme.onSurfaceVariant),
                    scheme,
                    depth,
                  ),
              ],
            ),
          ),
        ];
      case 'pre':
        final code = e.children?.whereType<md.Element>().firstOrNull;
        final language = (code?.attributes['class'] ?? '').replaceFirst(
          'language-',
          '',
        );
        if (widget.block?.call(language, _unescape(e.textContent).trimRight())
            case final drawn?) {
          return [drawn];
        }
        return [
          KodBlogu(
            metin: _unescape(e.textContent).trimRight(),
            dil: language,
            boyut: size,
          ),
        ];
      case 'hr':
        return [Divider(color: scheme.outlineVariant)];
      case 'table':
        return [_table(e, base, scheme)];
      default:
        return [_para(Text.rich(_inline(e.children, base)))];
    }
  }

  Widget _para(Widget child) =>
      Padding(padding: const EdgeInsets.only(bottom: 12), child: child);

  Widget _item(
    String mark,
    md.Element item,
    TextStyle base,
    ColorScheme scheme,
    int depth,
  ) {
    final children = item.children ?? const <md.Node>[];
    final inline = <md.Node>[];
    final blocks = <Widget>[];
    bool? task;
    for (final c in children) {
      if (c is md.Element &&
          c.tag == 'input' &&
          c.attributes['type'] == 'checkbox') {
        task = c.attributes.containsKey('checked');
        continue;
      }
      if (c is md.Element &&
          const {
            'ul',
            'ol',
            'p',
            'pre',
            'blockquote',
            'table',
          }.contains(c.tag)) {
        if (c.tag == 'p') {
          blocks.add(Text.rich(_inline(c.children, base)));
        } else {
          blocks.addAll(_block(c, base, scheme, depth + 1));
        }
      } else {
        inline.add(c);
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: task != null ? 24 : (mark.length > 2 ? 26 : 16),
            child: task != null
                ? Padding(
                    padding: EdgeInsets.only(top: (base.fontSize ?? 14) * .3),
                    child: Icon(
                      task
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded,
                      size: (base.fontSize ?? 14) + 3,
                      color: task ? scheme.primary : scheme.outline,
                    ),
                  )
                : Text(mark, style: base),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (inline.isNotEmpty)
                  Text.rich(
                    _inline(
                      inline,
                      task == true
                          ? base.copyWith(
                              color: scheme.onSurfaceVariant,
                              decoration: TextDecoration.lineThrough,
                            )
                          : base,
                    ),
                  ),
                ...blocks,
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _table(md.Element table, TextStyle base, ColorScheme scheme) {
    final rows = <(bool, List<md.Element>)>[];
    for (final part in table.children ?? const <md.Node>[]) {
      if (part is! md.Element) continue;
      for (final row in part.children ?? const <md.Node>[]) {
        if (row is! md.Element || row.tag != 'tr') continue;
        rows.add((
          part.tag == 'thead',
          [
            for (final cell in row.children ?? const <md.Node>[])
              if (cell is md.Element) cell,
          ],
        ));
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    final columns = rows
        .map((r) => r.$2.length)
        .reduce((a, b) => a > b ? a : b);
    var stripe = 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder(
              horizontalInside: BorderSide(color: scheme.outlineVariant),
              verticalInside: BorderSide(
                color: scheme.outlineVariant.withValues(
                  alpha: scheme.outlineVariant.a * .5,
                ),
              ),
            ),
            children: [
              for (final (head, cells) in rows)
                TableRow(
                  decoration: head
                      ? BoxDecoration(color: scheme.surfaceContainerHigh)
                      : (stripe++).isOdd
                      ? BoxDecoration(color: scheme.surfaceContainerLow)
                      : null,
                  children: [
                    for (var i = 0; i < columns; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 320),
                          child: Text.rich(
                            i < cells.length
                                ? _inline(
                                    cells[i].children,
                                    head
                                        ? base.copyWith(
                                            fontWeight: FontWeight.w700,
                                          )
                                        : base,
                                  )
                                : const TextSpan(),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  TextSpan _inline(List<md.Node>? nodes, TextStyle style) => TextSpan(
    style: style,
    children: [for (final n in nodes ?? const <md.Node>[]) _span(n, style)],
  );

  InlineSpan _span(md.Node node, TextStyle style) {
    if (node is md.Text) return _paths(_unescape(node.text), style);
    if (node is! md.Element) return const TextSpan();
    final e = node;
    switch (e.tag) {
      case 'strong':
        return _inline(e.children, style.copyWith(fontWeight: FontWeight.w700));
      case 'em':
        return _inline(e.children, style.copyWith(fontStyle: FontStyle.italic));
      case 'del':
        return _inline(
          e.children,
          style.copyWith(decoration: TextDecoration.lineThrough),
        );
      case 'code':
        final code = _unescape(e.textContent);
        final mono = style.copyWith(
          fontFamily: 'monospace',
          fontSize: size - 1,
        );
        if (widget.onLink != null && _looksLikePath(code)) {
          return _tappable(code, code, mono);
        }
        return TextSpan(text: code, style: mono);
      case 'br':
        return const TextSpan(text: '\n');
      case 'img':
        final src = e.attributes['src'];
        final alt = e.attributes['alt'];
        if (src == null || src.isEmpty) return const TextSpan();
        final label = alt?.isNotEmpty == true ? alt! : src.yolAdi;
        final color = Theme.of(context).colorScheme.primary;
        final uri = Uri.tryParse(src);
        if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
          return WidgetSpan(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: GestureDetector(
                onTap: widget.onLink == null ? null : () => widget.onLink!(src),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: Image.network(
                      src,
                      semanticLabel: label,
                      fit: BoxFit.contain,
                      errorBuilder: (context, _, _) => Text(
                        '🖼 $label',
                        style: style.copyWith(color: color),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        return TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Icon(Icons.image_outlined, size: size + 1, color: color),
              ),
            ),
            widget.onLink != null
                ? _tappable(label, src, style)
                : TextSpan(text: label, style: style),
          ],
        );
      case 'a':
        final href = e.attributes['href'];
        if (widget.onLink != null && href != null) {
          return _tappable(_unescape(e.textContent), href, style);
        }
        return _inline(
          e.children,
          style.copyWith(decoration: TextDecoration.underline),
        );
      default:
        return _inline(e.children, style);
    }
  }

  /// Düz metinde geçen dosya yolları ve adresler: `/…/index.html`,
  /// `~/proje/a.png`, `docs/mock.html`, `http://127.0.0.1:8790`.
  static final _inlinePath = RegExp(
    r'(?:https?://[^\s<>()\[\]]+[^\s<>()\[\].,;:!?\x27"])'
    r'|(?:(?:~|\.{1,2})?/[\w.~-]+(?:/[\w.~-]+)*\.[A-Za-z0-9]{1,6})'
    r'|(?:\b[\w-]+(?:/[\w.-]+)*\.(?:html?|png|jpe?g|gif|webp|svg|pdf|md|mp4|mp3|docx|xlsx|pptx|csv)\b)',
  );

  /// [text] içindeki yolları dokunulabilir yapar; geri kalanı [_linked]'e.
  InlineSpan _paths(String text, TextStyle style) {
    if (widget.onLink == null || text.length < 4) return _linked(text, style);
    final spans = <InlineSpan>[];
    var done = 0;
    for (final m in _inlinePath.allMatches(text)) {
      if (m.start > done) {
        spans.add(_linked(text.substring(done, m.start), style));
      }
      spans.add(_tappable(m[0]!, m[0]!, style));
      done = m.end;
    }
    if (done == 0) return _linked(text, style);
    if (done < text.length) spans.add(_linked(text.substring(done), style));
    return TextSpan(children: spans);
  }

  static final _pathLike = RegExp(r'^[~./\w-][\w ./~-]*\.[A-Za-z0-9]{1,6}$');

  static bool _looksLikePath(String s) =>
      s.length < 240 && !s.contains('\n') && _pathLike.hasMatch(s);

  InlineSpan _tappable(String text, String target, TextStyle style) {
    final color = Theme.of(context).colorScheme.primary;
    final tap = TapGestureRecognizer()
      ..onTapUp = (_) => widget.onLink?.call(target);
    _taps.add(tap);
    return TextSpan(
      text: text,
      recognizer: tap,
      mouseCursor: SystemMouseCursors.click,
      style: style.copyWith(
        color: color,
        decoration: TextDecoration.underline,
        decorationColor: color.withValues(alpha: .45),
      ),
    );
  }

  static String _unescape(String text) => text
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
}
