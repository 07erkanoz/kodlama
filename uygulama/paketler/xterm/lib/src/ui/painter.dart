import 'dart:ui';
import 'package:flutter/painting.dart';

import 'package:xterm/src/ui/palette_builder.dart';
import 'package:xterm/src/ui/paragraph_cache.dart';
import 'package:xterm/xterm.dart';

/// Encapsulates the logic for painting various terminal elements.
class TerminalPainter {
  TerminalPainter({
    required TerminalTheme theme,
    required TerminalStyle textStyle,
    required TextScaler textScaler,
  })  : _textStyle = textStyle,
        _theme = theme,
        _textScaler = textScaler;

  /// A lookup table from terminal colors to Flutter colors.
  late var _colorPalette = PaletteBuilder(_theme).build();

  /// Size of each character in the terminal.
  late var _cellSize = _measureCharSize();

  /// The cached for cells in the terminal. Should be cleared when the same
  /// cell no longer produces the same visual output. For example, when
  /// [_textStyle] is changed, or when the system font changes.
  final _paragraphCache = ParagraphCache(10240);

  TerminalStyle get textStyle => _textStyle;
  TerminalStyle _textStyle;
  set textStyle(TerminalStyle value) {
    if (value == _textStyle) return;
    _textStyle = value;
    _cellSize = _measureCharSize();
    _styleChanged();
  }

  TextScaler get textScaler => _textScaler;
  TextScaler _textScaler = TextScaler.linear(1.0);
  set textScaler(TextScaler value) {
    if (value == _textScaler) return;
    _textScaler = value;
    _cellSize = _measureCharSize();
    _styleChanged();
  }

  TerminalTheme get theme => _theme;
  TerminalTheme _theme;
  set theme(TerminalTheme value) {
    if (value == _theme) return;
    _theme = value;
    _colorPalette = PaletteBuilder(value).build();
    _styleChanged();
  }

  Size _measureCharSize() {
    const test = 'mmmmmmmmmm';

    final textStyle = _textStyle.toTextStyle();
    final builder = ParagraphBuilder(textStyle.getParagraphStyle());
    builder.pushStyle(
      textStyle.getTextStyle(textScaler: _textScaler),
    );
    builder.addText(test);

    final paragraph = builder.build();
    paragraph.layout(ParagraphConstraints(width: double.infinity));

    final result = Size(
      paragraph.maxIntrinsicWidth / test.length,
      paragraph.height,
    );

    paragraph.dispose();
    return result;
  }

  /// The size of each character in the terminal.
  Size get cellSize => _cellSize;

  /// When the set of font available to the system changes, call this method to
  /// clear cached state related to font rendering.
  void clearFontCache() {
    _cellSize = _measureCharSize();
    _styleChanged();
  }

  /// Paints the cursor based on the current cursor type.
  void paintCursor(
    Canvas canvas,
    Offset offset, {
    required TerminalCursorType cursorType,
    bool hasFocus = true,
  }) {
    final paint = Paint()
      ..color = _theme.cursor
      ..strokeWidth = 1;

    if (!hasFocus) {
      paint.style = PaintingStyle.stroke;
      canvas.drawRect(offset & _cellSize, paint);
      return;
    }

    switch (cursorType) {
      case TerminalCursorType.block:
        paint.style = PaintingStyle.fill;
        canvas.drawRect(offset & _cellSize, paint);
        return;
      case TerminalCursorType.underline:
        return canvas.drawLine(
          Offset(offset.dx, _cellSize.height - 1),
          Offset(offset.dx + _cellSize.width, _cellSize.height - 1),
          paint,
        );
      case TerminalCursorType.verticalBar:
        return canvas.drawLine(
          Offset(offset.dx, 0),
          Offset(offset.dx, _cellSize.height),
          paint,
        );
    }
  }

  @pragma('vm:prefer-inline')
  void paintHighlight(Canvas canvas, Offset offset, int length, Color color) {
    final endOffset =
        offset.translate(length * _cellSize.width, _cellSize.height);

    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;

    canvas.drawRect(
      Rect.fromPoints(offset, endOffset),
      paint,
    );
  }

  /// Atölye: görünüşü etkileyen bir şey (yazı, tema, yazı tipi) değişince
  /// artar; saklanan satırlar o zaman yeniden çizilir.
  int get version => _version;
  var _version = 0;

  void _styleChanged() {
    _version++;
    _paragraphCache.clear();
    _fits.clear();
    _reference = null;
  }

  /// Harfin genişliği hücreninkiyle ve satır çizgisi ana yazı tipininkiyle
  /// aynı mı: öyleyse yanındakilerle tek parça çizilebilir. Yedek yazı
  /// tipinden gelen simgeler hücrelerine ayrı ayrı yerleştirilir.
  final _fits = <int, bool>{};
  (double, double)? _reference;

  bool _fitsCell(int charCode, int flags) {
    final key = charCode << 2 |
        (flags & CellFlags.bold != 0 ? 1 : 0) |
        (flags & CellFlags.italic != 0 ? 2 : 0);
    return _fits[key] ??= () {
      final reference = _reference ??= _measure('m', 0).$2;
      final (width, lines) = _measure(String.fromCharCode(charCode), flags);
      return (width - _cellSize.width).abs() < 0.01 &&
          (lines.$1 - reference.$1).abs() < 0.01 &&
          (lines.$2 - reference.$2).abs() < 0.01;
    }();
  }

  (double, (double, double)) _measure(String text, int flags) {
    final paragraph = _layout(text, const Color(0xFF000000), flags);
    final result = (
      paragraph.maxIntrinsicWidth,
      (paragraph.alphabeticBaseline, paragraph.height),
    );
    paragraph.dispose();
    return result;
  }

  Paragraph _layout(String text, Color color, int flags) {
    final style = _textStyle.toTextStyle(
      color: color,
      bold: flags & CellFlags.bold != 0,
      italic: flags & CellFlags.italic != 0,
      underline: flags & CellFlags.underline != 0,
    ).copyWith(
      // Yan yana harfler birleşip tek simge olmasın ("=>", "fi").
      fontFeatures: const [
        FontFeature.disable('liga'),
        FontFeature.disable('calt'),
        FontFeature.disable('clig'),
      ],
    );
    final builder = ParagraphBuilder(style.getParagraphStyle());
    builder.pushStyle(style.getTextStyle(textScaler: _textScaler));
    builder.addText(text);
    return builder.build()
      ..layout(const ParagraphConstraints(width: double.infinity));
  }

  Color _foregroundOf(int foreground, int background, int flags) {
    final color = flags & CellFlags.inverse == 0
        ? resolveForegroundColor(foreground)
        : resolveBackgroundColor(background);
    return flags & CellFlags.faint == 0 ? color : color.withOpacity(0.5);
  }

  /// Atölye: [line]'ı sol üst köşesi 0,0 olan bir resim olarak çizer. Aynı
  /// görünüşteki ardışık hücreler tek parça çizilir; boş satırda null döner.
  Picture? recordLine(BufferLine line) {
    final data = line.data;
    final length = line.length;
    final cellWidth = _cellSize.width;
    final height = _cellSize.height;
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    var drawn = false;

    // Önce zeminler: bir hücrenin zemini yanındaki harfin taşan ucunu örtmesin.
    final paint = Paint();
    for (var i = 0; i < length;) {
      final background = data[i * 4 + 1];
      final flags = data[i * 4 + 2];
      final inverse = flags & CellFlags.inverse != 0;
      final color = inverse ? data[i * 4] : background;
      var end = i + 1;
      while (end < length &&
          (data[end * 4 + 2] & CellFlags.inverse != 0) == inverse &&
          data[end * 4 + (inverse ? 0 : 1)] == color) {
        end++;
      }
      if (inverse || color & CellColor.typeMask != CellColor.normal) {
        paint.color = inverse
            ? resolveForegroundColor(color)
            : resolveBackgroundColor(color);
        canvas.drawRect(
          Rect.fromLTWH(
            i * cellWidth,
            0,
            (end - i) * cellWidth + (end < length ? 1 : 0),
            height,
          ),
          paint,
        );
        drawn = true;
      }
      i = end;
    }

    final cellData = CellData.empty();
    final text = StringBuffer();
    for (var i = 0; i < length;) {
      final foreground = data[i * 4];
      final background = data[i * 4 + 1];
      final flags = data[i * 4 + 2];
      final content = data[i * 4 + 3];
      final charCode = content & CellContent.codepointMask;
      final wide = content >> CellContent.widthShift == 2;
      final underline = flags & CellFlags.underline != 0;

      // Boş hücre ve altı çizili olmayan boşluk çizilecek bir şey bırakmaz.
      if (charCode == 0 || charCode == 0x20 && !underline) {
        i++;
        continue;
      }
      drawn = true;
      if (content >> CellContent.widthShift != 1 ||
          !_fitsCell(charCode, flags)) {
        line.getCellData(i, cellData);
        paintCellForeground(canvas, Offset(i * cellWidth, 0), cellData);
        i += wide ? 2 : 1;
        continue;
      }

      text.clear();
      var end = i;
      var pending = 0; // sonuna harf gelirse yazılacak boşluklar
      while (end < length &&
          data[end * 4] == foreground &&
          data[end * 4 + 1] == background &&
          data[end * 4 + 2] == flags) {
        final c = data[end * 4 + 3];
        final code = c & CellContent.codepointMask;
        if (code == 0 && underline) break;
        if (code == 0 || code == 0x20) {
          if (underline) {
            text.writeCharCode(0xA0);
          } else {
            pending++;
          }
          end++;
          continue;
        }
        if (c >> CellContent.widthShift != 1 || !_fitsCell(code, flags)) break;
        for (; pending > 0; pending--) {
          text.write(' ');
        }
        text.writeCharCode(code);
        end++;
      }
      final paragraph = _layout(
        text.toString(),
        _foregroundOf(foreground, background, flags),
        flags,
      );
      canvas.drawParagraph(paragraph, Offset(i * cellWidth, 0));
      paragraph.dispose();
      i = end;
    }

    final picture = recorder.endRecording();
    if (drawn) return picture;
    picture.dispose();
    return null;
  }

  /// Atölye: dolu imlecin altındaki harfi zeminin rengiyle çizer.
  void paintCharUnderCursor(Canvas canvas, Offset offset, BufferLine line, int x) {
    if (x >= line.length) return;
    final charCode = line.getCodePoint(x);
    if (charCode == 0 || charCode == 0x20) return;
    final paragraph = _layout(
      String.fromCharCode(charCode),
      _theme.background,
      line.getAttributes(x),
    );
    canvas.drawParagraph(paragraph, offset);
    paragraph.dispose();
  }

  /// Paints the character in the cell represented by [cellData] to [canvas] at
  /// [offset].
  @pragma('vm:prefer-inline')
  void paintCellForeground(Canvas canvas, Offset offset, CellData cellData) {
    final charCode = cellData.content & CellContent.codepointMask;
    if (charCode == 0) return;

    final cacheKey = cellData.getHash() ^ _textScaler.hashCode;
    var paragraph = _paragraphCache.getLayoutFromCache(cacheKey);

    if (paragraph == null) {
      final cellFlags = cellData.flags;

      var color = cellFlags & CellFlags.inverse == 0
          ? resolveForegroundColor(cellData.foreground)
          : resolveBackgroundColor(cellData.background);

      if (cellData.flags & CellFlags.faint != 0) {
        color = color.withOpacity(0.5);
      }

      final style = _textStyle.toTextStyle(
        color: color,
        bold: cellFlags & CellFlags.bold != 0,
        italic: cellFlags & CellFlags.italic != 0,
        underline: cellFlags & CellFlags.underline != 0,
      );

      // Flutter does not draw an underline below a space which is not between
      // other regular characters. As only single characters are drawn, this
      // will never produce an underline below a space in the terminal. As a
      // workaround the regular space CodePoint 0x20 is replaced with
      // the CodePoint 0xA0. This is a non breaking space and a underline can be
      // drawn below it.
      var char = String.fromCharCode(charCode);
      if (cellFlags & CellFlags.underline != 0 && charCode == 0x20) {
        char = String.fromCharCode(0xA0);
      }

      paragraph = _paragraphCache.performAndCacheLayout(
        char,
        style,
        _textScaler,
        cacheKey,
      );
    }

    canvas.drawParagraph(paragraph, offset);
  }

  /// Get the effective foreground color for a cell from information encoded in
  /// [cellColor].
  @pragma('vm:prefer-inline')
  Color resolveForegroundColor(int cellColor) {
    final colorType = cellColor & CellColor.typeMask;
    final colorValue = cellColor & CellColor.valueMask;

    switch (colorType) {
      case CellColor.normal:
        return _theme.foreground;
      case CellColor.named:
      case CellColor.palette:
        return _colorPalette[colorValue];
      case CellColor.rgb:
      default:
        return Color(colorValue | 0xFF000000);
    }
  }

  /// Get the effective background color for a cell from information encoded in
  /// [cellColor].
  @pragma('vm:prefer-inline')
  Color resolveBackgroundColor(int cellColor) {
    final colorType = cellColor & CellColor.typeMask;
    final colorValue = cellColor & CellColor.valueMask;

    switch (colorType) {
      case CellColor.normal:
        return _theme.background;
      case CellColor.named:
      case CellColor.palette:
        return _colorPalette[colorValue];
      case CellColor.rgb:
      default:
        return Color(colorValue | 0xFF000000);
    }
  }
}
