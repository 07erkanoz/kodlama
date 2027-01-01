import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Masaüstünün duvar kâğıdı (Linux, Windows) ya da Android'in verdiği duvar
/// kâğıdı renkleri. Yalnız okunur; bulunamazsa null döner ve mica Atölye'nin
/// kendi renkleriyle çizilir.
abstract final class DuvarKagidi {
  static const _kanal = MethodChannel('atolye/duvar');

  /// Flutter'ın açabildiği resimler (ilk eşleşen değil, en küçük yeterli olan
  /// seçilir: bulanıklaşacağı için büyüğünü açmak boşuna).
  static const _uzantilar = ['.jpg', '.jpeg', '.png', '.webp', '.bmp'];
  static bool _resim(String y) =>
      _uzantilar.any((u) => y.toLowerCase().endsWith(u));

  /// Android 8.1+: sistemin duvar kâğıdından çıkardığı en çok üç renk.
  /// İzin istemez; vermeyen cihazda null.
  static Future<List<int>?> renkler() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final l = await _kanal.invokeListMethod<int>('renkler');
      return l == null || l.isEmpty ? null : l;
    } catch (_) {
      return null;
    }
  }

  static Future<File?> dosya({bool koyu = false}) async {
    if (kIsWeb) return null;
    try {
      if (Platform.isWindows) {
        final ev = Platform.environment['APPDATA'];
        if (ev == null) return null;
        // Uzantısı yok ama jpeg ya da png'dir.
        final f = File('$ev\\Microsoft\\Windows\\Themes\\TranscodedWallpaper');
        return await f.exists() ? f : null;
      }
      if (!Platform.isLinux) return null;
      final ev = Platform.environment;
      final ayar = ev['XDG_CONFIG_HOME'] ?? '${ev['HOME']}/.config';
      final plasma = File('$ayar/plasma-org.kde.plasma.desktop-appletsrc');
      final masaustu = (ev['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase();
      if (masaustu.contains('kde') && await plasma.exists()) {
        final y = plasmaYolu(await plasma.readAsString());
        final f = y == null ? null : await _coz(y, koyu);
        if (f != null) return f;
      }
      return await _gsettings(masaustu, koyu);
    } catch (_) {
      return null;
    }
  }

  /// Plasma'nın ayarında ilk masaüstünün resmi.
  static String? plasmaYolu(String ayar) {
    var resim = false;
    for (final s in ayar.split('\n')) {
      if (s.startsWith('[')) {
        resim = s.contains('[Wallpaper]') && s.contains('[General]');
      } else if (resim && s.startsWith('Image=')) {
        return s.substring(6).trim();
      }
    }
    return null;
  }

  static Future<File?> _gsettings(String masaustu, bool koyu) async {
    final sema = masaustu.contains('cinnamon')
        ? 'org.cinnamon.desktop.background'
        : masaustu.contains('mate')
        ? 'org.mate.background'
        : 'org.gnome.desktop.background';
    final anahtarlar = masaustu.contains('mate')
        ? ['picture-filename']
        : [if (koyu) 'picture-uri-dark', 'picture-uri'];
    for (final a in anahtarlar) {
      final s = await Process.run('gsettings', [
        'get',
        sema,
        a,
      ]).timeout(const Duration(seconds: 3));
      if (s.exitCode != 0) continue;
      final y = '${s.stdout}'.trim().replaceAll(RegExp("^'|'\$"), '');
      final f = y.isEmpty ? null : await _coz(y, koyu);
      if (f != null) return f;
    }
    return null;
  }

  /// Adres ya da yol; Plasma paketi (klasör) ise içindeki resim.
  static Future<File?> _coz(String yer, bool koyu) async {
    final yol = yer.startsWith('file:') ? Uri.parse(yer).toFilePath() : yer;
    if (await FileSystemEntity.isFile(yol)) {
      return _resim(yol) ? File(yol) : null;
    }
    for (final k in [if (koyu) 'images_dark', 'images']) {
      final d = Directory('$yol/contents/$k');
      if (!await d.exists()) continue;
      final l = [
        await for (final x in d.list())
          if (x is File && _resim(x.path)) (x, await x.length()),
      ]..sort((a, b) => a.$2.compareTo(b.$2));
      if (l.isNotEmpty) return l.first.$1;
    }
    return null;
  }
}
