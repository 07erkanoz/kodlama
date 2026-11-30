import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Masaüstünde (Linux, macOS) köprüyü uygulama kendisi başlatır: Termux yok,
/// köprü betiği uygulamanın içinde gelir.
///
/// - Betik her başlatmada `~/.atolye/kopru/atolye_kopru.py`'ye yazılır, böylece
///   köprü uygulamayla aynı sürümde olur.
/// - Python'da `websockets` yoksa `~/.atolye/venv` kurulur ve içine yüklenir.
/// - Köprü uygulamadan bağımsız (ayrık) çalışır; uygulama kapanınca kapanmaz.
/// - Çıktısı `~/.atolye/kopru.log`'a yazılır.
class MasaustuKopru {
  static bool get destekleniyor => Platform.isLinux || Platform.isMacOS;

  static String get _ev =>
      Platform.environment['ATOLYE_EV'] ??
      '${Platform.environment['HOME']}/.atolye';

  static Future<void>? _suren;

  /// Köprü çalışmıyorsa başlatır; köprünün anahtarını döndürür (yoksa null).
  static Future<String?> baslat({required int port}) async {
    if (!destekleniyor) return null;
    await (_suren ??= _baslat(port).whenComplete(() => _suren = null));
    return _anahtar();
  }

  static String? _anahtar() {
    try {
      final f = File('$_ev/token');
      return f.existsSync() ? f.readAsStringSync().trim() : null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _acik(int port) async {
    try {
      final s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 600),
      );
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _websocketsVar(String python) async {
    try {
      final r = await Process.run(python, ['-c', 'import websockets']);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// websockets'i bulunan bir Python; yoksa ~/.atolye/venv kurulur.
  static Future<String> _python() async {
    final venv = '$_ev/venv/bin/python';
    if (File(venv).existsSync() && await _websocketsVar(venv)) return venv;
    if (await _websocketsVar('python3')) return 'python3';
    final olustur = await Process.run('python3', ['-m', 'venv', '$_ev/venv']);
    if (olustur.exitCode != 0) {
      throw StateError(
        'Python sanal ortamı kurulamadı (python3 kurulu mu?): ${olustur.stderr}',
      );
    }
    final kur = await Process.run('$_ev/venv/bin/pip', [
      'install',
      '--quiet',
      'websockets',
    ]);
    if (kur.exitCode != 0) {
      throw StateError('websockets kurulamadı: ${kur.stderr}');
    }
    return venv;
  }

  static Future<void> _baslat(int port) async {
    if (await _acik(port)) return;
    final betik = File('$_ev/kopru/atolye_kopru.py');
    await betik.parent.create(recursive: true);
    await betik.writeAsString(
      await rootBundle.loadString('assets/kurulum/atolye_kopru.py'),
    );
    final python = await _python();
    final env = <String, String>{};
    final home = Platform.environment['HOME'];
    // Projeler: ATOLYE_KOK verilmediyse ~/Projeler varsa o, yoksa köprünün varsayılanı.
    if (Platform.environment['ATOLYE_KOK'] == null &&
        home != null &&
        Directory('$home/Projeler').existsSync()) {
      env['ATOLYE_KOK'] = '$home/Projeler';
    }
    await Process.start(
      'sh',
      [
        '-c',
        'exec "\$1" "\$2" --port "\$3" >>"\$4" 2>&1',
        'sh',
        python,
        betik.path,
        '$port',
        '$_ev/kopru.log',
      ],
      environment: env,
      mode: ProcessStartMode.detached,
    );
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (await _acik(port)) return;
    }
    throw StateError(
      'Köprü başlamadı; ayrıntı için $_ev/kopru.log dosyasına bak.',
    );
  }
}
