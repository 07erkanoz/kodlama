import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../dil/dil.dart';
import 'kanit.dart';
import 'kopru_istemci.dart';

/// Masaüstünde (Linux, macOS, Windows) köprüyü uygulama kendisi başlatır:
/// Termux yok, köprü betiği uygulamanın içinde gelir. Windows'ta Python da
/// uygulamayla gelir (`python\python.exe`, websockets/pywinpty/Pillow içinde);
/// köprü konsol penceresi açmadan çalışır ve oturum açılınca kendiliğinden başlar.
///
/// - Betik her başlatmada `~/.atolye/kopru/atolye_kopru.py`'ye yazılır, böylece
///   köprü uygulamayla aynı sürümde olur.
/// - Python'da `websockets` yoksa `~/.atolye/venv` kurulur ve içine yüklenir.
/// - Köprü uygulamadan bağımsız (ayrık) çalışır; uygulama kapanınca kapanmaz.
/// - Çıktısı `~/.atolye/kopru.log`'a yazılır.
class MasaustuKopru {
  static bool get destekleniyor =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  static String? get _home => Platform.isWindows
      ? Platform.environment['USERPROFILE']
      : Platform.environment['HOME'];

  static String get _ev =>
      Platform.environment['ATOLYE_EV'] ?? '$_home/.atolye';

  static Future<void>? _suren;

  /// Son başlatmada bağlanılan köprünün portu. Makinede zaten bir köprü
  /// (systemd servisi ya da başka bir yoldan açılmış) varsa ikinci köprü
  /// açılmaz, o kullanılır; uygulama ayarındaki portu buna çevirir.
  static int? sonPort;

  static String get _servisDosyasi =>
      Platform.environment['ATOLYE_SERVIS'] ??
      '${Platform.environment['HOME']}/.config/systemd/user/atolye-kopru.service';

  /// Telefondan "Atölye'sine bağlan" ile kurulan systemd servisinin portu.
  static int? _servisPortu() {
    if (Platform.isWindows) return null;
    try {
      final f = File(_servisDosyasi);
      if (!f.existsSync()) return null;
      final m = RegExp(r'--port\s+(\d+)').firstMatch(f.readAsStringSync());
      return m == null ? null : int.parse(m.group(1)!);
    } catch (_) {
      return null;
    }
  }

  /// Bu klasörün çalışan köprüsü (köprü 0.28+ portunu kopru.port'a yazar).
  static Future<int?> _kayitliPort() async {
    try {
      final p = int.tryParse(File('$_ev/kopru.port').readAsStringSync().trim());
      if (p != null && await _calisanSurum(p) != null) return p;
    } catch (_) {}
    return null;
  }

  /// [a] sürümü [b]'den yeni mi (0.52.2 > 0.52.0).
  static bool _dahaYeni(String? a, String b) {
    if (a == null) return false;
    List<int> p(String v) =>
        v.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final x = p(a), y = p(b);
    for (var i = 0; i < 3; i++) {
      final m = i < x.length ? x[i] : 0, n = i < y.length ? y[i] : 0;
      if (m != n) return m > n;
    }
    return false;
  }

  /// Çalışan köprüye yeni betiği verir; köprü kendini aynı süreçte yeniden
  /// başlatır (servis durdurulmaz). Bir ajan çalışıyorsa köprü reddeder: o
  /// zaman da true döner (güncelleme sonraya kalır, iş kesilmez). Köprüye
  /// ulaşılamazsa null (eski yol: dosya ve servis).
  static Future<bool?> _kendiniGuncelle(int port, String kaynak) async {
    final anahtar = _anahtar();
    if (anahtar == null) return null;
    final i = KopruIstemci(port: port, token: anahtar);
    try {
      await i.baglan();
      if (i.durum.value != BaglantiDurumu.bagli) return null;
      try {
        await i.iste('kopru_guncelle', {'kopru': kaynak});
      } on KopruHatasi {
        return true; // ajan çalışıyor ya da zaten güncelleniyor: dokunma
      }
      for (var n = 0; n < 60; n++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (await _acik(port) && await _calisanSurum(port) != null) break;
      }
      return true;
    } catch (_) {
      return null;
    } finally {
      await i.kapat();
    }
  }

  static Future<bool> _servisleYenidenBaslat(int port) async {
    try {
      final r = await Process.run('systemctl', [
        '--user',
        'restart',
        'atolye-kopru.service',
      ]);
      if (r.exitCode != 0) return false;
    } catch (_) {
      return false;
    }
    for (var i = 0; i < 60; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (await _acik(port)) return true;
    }
    return false;
  }

  /// Köprü çalışmıyorsa başlatır; köprünün anahtarını döndürür (yoksa null).
  static Future<String?> baslat({required int port}) async {
    if (!destekleniyor) return null;
    await (_suren ??= _baslat(port).whenComplete(() => _suren = null));
    return _anahtar();
  }

  /// Köprüyü uygulamayla gelen sürümle yeniden başlatır.
  static Future<String?> yenidenBaslat({required int port}) async {
    if (!destekleniyor) return null;
    await _suren;
    await (_suren = _baslat(
      port,
      yenile: true,
    ).whenComplete(() => _suren = null));
    return _anahtar();
  }

  static String? _anahtar() {
    try {
      final f = File('$_ev/token');
      if (!f.existsSync()) return null;
      final t = f.readAsStringSync().trim();
      // Köprü bu dosyayı kanıt verebiliyorsa bırakır.
      if (File('$_ev/kanit').existsSync()) Kanit.isaretle(t);
      return t;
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

  /// Windows: uygulamanın yanındaki gömülü Python (kurulumla gelir).
  static String? get _gomuluPython {
    final d = File(Platform.resolvedExecutable).parent.path;
    for (final ad in ['python/python.exe', 'python/pythonw.exe']) {
      final f = File('$d/$ad');
      if (f.existsSync()) return f.path;
    }
    return null;
  }

  /// websockets'i bulunan bir Python; yoksa ~/.atolye/venv kurulur.
  static Future<String> _python() async {
    if (Platform.isWindows) {
      final g = _gomuluPython;
      if (g != null) return g;
      for (final p in ['python', 'py']) {
        if (await _websocketsVar(p)) return p;
      }
      throw StateError(
        tx(
          'Atölye\'nin Python\'u bulunamadı; Atölye\'yi kurulum dosyasıyla yeniden kur.',
        ),
      );
    }
    final venv = '$_ev/venv/bin/python';
    if (File(venv).existsSync() && await _websocketsVar(venv)) return venv;
    if (await _websocketsVar('python3')) return 'python3';
    final olustur = await Process.run('python3', ['-m', 'venv', '$_ev/venv']);
    if (olustur.exitCode != 0) {
      throw StateError(
        tx('Python sanal ortamı kurulamadı (python3 kurulu mu?): {e}', {
          'e': olustur.stderr,
        }),
      );
    }
    final kur = await Process.run('$_ev/venv/bin/pip', [
      'install',
      '--quiet',
      'websockets',
    ]);
    if (kur.exitCode != 0) {
      throw StateError(tx('websockets kurulamadı: {e}', {'e': kur.stderr}));
    }
    return venv;
  }

  /// Çalışan köprünün sürümü (/saglik: "atolye 0.18.0"); okunamazsa null.
  static Future<String?> _calisanSurum(int port) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final istek = await c.get('127.0.0.1', port, '/saglik');
      final yanit = await istek.close().timeout(const Duration(seconds: 3));
      final govde = await yanit
          .transform(const SystemEncoding().decoder)
          .join()
          .timeout(const Duration(seconds: 3));
      final m = RegExp(r'atolye\s+(\S+)').firstMatch(govde);
      return m?.group(1);
    } catch (_) {
      return null;
    } finally {
      c.close(force: true);
    }
  }

  /// Eski köprüyü kapatır: uygulama güncellendiyse ya da kullanıcı "Güncelle" dediyse.
  /// Oturumlar köprünün kaydında durur, yeni köprü kaldığı yerden sürdürür.
  static Future<void> _durdur(int port) async {
    try {
      if (Platform.isWindows) {
        for (final pid in await _windowsPortPidleri(port)) {
          await Process.run('taskkill', ['/PID', '$pid', '/T', '/F']);
        }
      } else {
        await Process.run('pkill', ['-f', 'atolye_kopru.py --port $port']);
      }
    } catch (_) {}
    for (var i = 0; i < 40 && await _acik(port); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  /// Windows: 127.0.0.1:[port]'u dinleyen süreçler (netstat -ano).
  static Future<Set<int>> _windowsPortPidleri(int port) async {
    final r = await Process.run('netstat', ['-ano', '-p', 'TCP']);
    final out = <int>{};
    for (final satir in '${r.stdout}'.split('\n')) {
      final p = satir.trim().split(RegExp(r'\s+'));
      if (p.length >= 5 &&
          p[1].endsWith(':$port') &&
          p[3].toUpperCase() == 'LISTENING') {
        final pid = int.tryParse(p[4]);
        if (pid != null && pid > 0) out.add(pid);
      }
    }
    return out;
  }

  /// Windows: oturum açılınca köprü kendiliğinden başlasın (HKCU\...\Run).
  /// Konsolsuz pythonw ile; çıktı kopru.log'a.
  static Future<void> _windowsOtomatikBaslat(
    String python,
    String betik,
    int port,
  ) async {
    final pyw = python.toLowerCase().endsWith('python.exe')
        ? '${python.substring(0, python.length - 'python.exe'.length)}pythonw.exe'
        : python;
    final komut =
        '"${File(pyw).existsSync() ? pyw : python}" -X utf8 "$betik" --port $port --gunluk="$_ev/kopru.log"';
    try {
      await Process.run('reg', [
        'add',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
        '/v',
        'AtolyeKopru',
        '/t',
        'REG_SZ',
        '/d',
        komut,
        '/f',
      ]);
    } catch (_) {}
  }

  static Future<void> _baslat(int istenen, {bool yenile = false}) async {
    final kaynak = await rootBundle.loadString(
      'assets/kurulum/atolye_kopru.py',
    );
    final paketteki = RegExp(
      r'^SURUM = "([^"]+)"',
      multiLine: true,
    ).firstMatch(kaynak)?.group(1);
    // Bu makinede tek köprü: önce kayıtlı çalışan köprü, sonra systemd servisi.
    final servis = _servisPortu();
    final kayitli = await _kayitliPort();
    // Servis varsa o asıl köprüdür (telefon da ona bağlanır).
    final port = servis ?? kayitli ?? istenen;
    if (servis != null && port == servis) {
      // Servisi uygulama değil systemd yönetir: güncellemede betik yazılır,
      // servis yeniden başlatılır.
      // Servisin yanında açılmış başka köprüler kapatılır: aynı klasörü
      // paylaşırlar ve servis kilidi alamaz.
      for (final p in {?kayitli, istenen}) {
        if (p != port && await _acik(p)) await _durdur(p);
      }
      final calisan = await _calisanSurum(port);
      // Yalnız uygulamayla gelen köprü daha yeniyse (eski bir uygulama, örn.
      // eski LifeOS paketi, köprüyü geri almasın). Çalışan köprüye önce
      // kendini güncellemesi söylenir: bir ajan çalışıyorsa reddeder, iş
      // kesilmez (sonraki açılışta yeniden denenir).
      if (!yenile && calisan != null && !_dahaYeni(paketteki, calisan)) {
        sonPort = port;
        return;
      }
      if (!yenile && calisan != null) {
        final sonuc = await _kendiniGuncelle(port, kaynak);
        if (sonuc != null) {
          sonPort = port;
          return;
        }
      }
      if (yenile || calisan == null) {
        final betik = File('$_ev/kopru/atolye_kopru.py');
        await betik.parent.create(recursive: true);
        await betik.writeAsString(kaynak);
        if (!await _servisleYenidenBaslat(port)) {
          throw StateError(
            tx(
              'Köprü servisi yeniden başlatılamadı; "systemctl --user status atolye-kopru" ile bak.',
            ),
          );
        }
      }
      sonPort = port;
      return;
    }
    sonPort = port;
    if (await _acik(port)) {
      // Uygulama güncellenmiş ama önceki sürümün köprüsü hâlâ çalışıyor olabilir:
      // sürümü farklıysa kapatılır, uygulamayla gelen sürüm başlatılır.
      final calisan = await _calisanSurum(port);
      // Yalnız daha yeni sürüm kurulur; çalışan köprü önce kendini günceller
      // (ajan çalışıyorsa reddeder, iş kesilmez).
      if (!yenile && (calisan == null || !_dahaYeni(paketteki, calisan))) {
        return;
      }
      if (!yenile && await _kendiniGuncelle(port, kaynak) != null) return;
      await _durdur(port);
      if (await _acik(port)) {
        throw StateError(
          tx(
            'Eski köprü ({v}) kapatılamadı; portu kullanan süreci kapatıp yeniden dene.',
            {'v': calisan},
          ),
        );
      }
    }
    final betik = File('$_ev/kopru/atolye_kopru.py');
    await betik.parent.create(recursive: true);
    await betik.writeAsString(kaynak);
    final python = await _python();
    final env = <String, String>{};
    final home = _home;
    // Projeler: ATOLYE_KOK verilmediyse ~/Projeler varsa o, yoksa köprünün varsayılanı.
    if (Platform.environment['ATOLYE_KOK'] == null &&
        home != null &&
        Directory('$home/Projeler').existsSync()) {
      env['ATOLYE_KOK'] = '$home/Projeler';
    }
    if (Platform.isWindows) {
      await _windowsOtomatikBaslat(python, betik.path, port);
      await Process.start(
        python,
        [
          '-X',
          'utf8',
          betik.path,
          '--port',
          '$port',
          '--gunluk=$_ev/kopru.log',
        ],
        environment: {...env, 'PYTHONUTF8': '1'},
        mode: ProcessStartMode.detached,
      );
    } else {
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
    }
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (await _acik(port)) return;
    }
    throw StateError(
      tx('Köprü başlamadı; ayrıntı için {yol} dosyasına bak.', {
        'yol': '$_ev/kopru.log',
      }),
    );
  }
}
