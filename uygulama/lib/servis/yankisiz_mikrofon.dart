import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Linux'ta hoparlörden çıkanın ayıklandığı mikrofon: PipeWire'ın kendi yankı
/// gidericisi (WebRTC'ninki) konuşma boyunca ayrı bir süreçte çalışır.
/// Bilgisayarın ses ayarları değişmez, öteki programlar etkilenmez; Atölye
/// nasıl kapanırsa kapansın süreç de kapanır (standart girdisi biter).
class YankisizMikrofon {
  YankisizMikrofon._(this._sunucu, this._kulak, this._akis);

  final Process _sunucu, _kulak;
  final StreamSubscription<List<int>> _akis;
  bool _kapandi = false;

  static String get _kaynak => 'atolye-mikrofon-$pid';

  @visibleForTesting
  static String ayar(String kaynak) =>
      '''
context.properties = { log.level = 0 }
context.spa-libs = {
  audio.convert.* = audioconvert/libspa-audioconvert
  support.* = support/libspa-support
}
context.modules = [
  { name = libpipewire-module-rt args = {} flags = [ ifexists nofail ] }
  { name = libpipewire-module-protocol-native }
  { name = libpipewire-module-client-node }
  { name = libpipewire-module-adapter }
  { name = libpipewire-module-echo-cancel args = {
      library.name = aec/libspa-aec-webrtc
      monitor.mode = true
      audio.rate = 48000
      audio.channels = 1
      audio.position = [ MONO ]
      capture.props = { node.name = "$kaynak-ham" node.description = "Atölye Yankı" }
      # önceliği en düşük: bilgisayarın varsayılan mikrofonu olmaz
      source.props = { node.name = "$kaynak" node.description = "Atölye Yankı" priority.session = 1 priority.driver = 1 }
      sink.props = { node.name = "$kaynak-hoparlor" }
      aec.args = { webrtc.noise_suppression = true webrtc.gain_control = false }
  } }
]
''';

  /// 16 bit tek kanal [hiz]'da 40 ms'lik parçalar [al]'a gider. Kurulamıyorsa
  /// null; sonradan kendiliğinden kapanırsa [koptu] çağrılır.
  static Future<YankisizMikrofon?> ac(
    int hiz,
    void Function(Uint8List pcm) al, {
    required VoidCallback koptu,
    Map<String, String>? ortam,
    Directory? dizin,
  }) async {
    if (!Platform.isLinux) return null;
    Process? sunucu, kulak;
    try {
      final yer = dizin ?? await getApplicationSupportDirectory();
      final dosya = File('${yer.path}/yankisiz_mikrofon.conf');
      await dosya.writeAsString(ayar(_kaynak), flush: true);
      sunucu = await Process.start('sh', [
        '-c',
        // Atölye kapanınca giderici de biter, giderici çökerse kabuk da.
        r'exec 3<&0; pipewire -c "$0" >/dev/null 2>&1 & s=$!; '
            r'(cat <&3 >/dev/null; kill $s 2>/dev/null) & wait $s',
        dosya.path,
      ], environment: ortam);
      sunucu.stdin.done.ignore();
      unawaited(sunucu.stdout.drain<void>());
      unawaited(sunucu.stderr.drain<void>());
      // Olmayan kaynak istenirse ses sunucusu başkasını verir: önce beklenir.
      if (!await _geldi(ortam)) throw StateError('kaynak açılmadı');
      kulak = await Process.start('parec', [
        '--raw',
        '--device=$_kaynak',
        '--format=s16le',
        '--rate=$hiz',
        '--channels=1',
        '--latency-msec=30',
        '--client-name=Atölye Yankı',
      ], environment: ortam);
      unawaited(kulak.stderr.drain<void>());
      final ilk = Completer<bool>();
      final parca = hiz * 2 * 40 ~/ 1000;
      var birikmis = Uint8List(0);
      YankisizMikrofon? bu;
      final akis = kulak.stdout.listen(
        (d) {
          if (!ilk.isCompleted) ilk.complete(true);
          final hepsi =
              (BytesBuilder(copy: false)
                    ..add(birikmis)
                    ..add(d))
                  .takeBytes();
          var i = 0;
          for (; i + parca <= hepsi.length; i += parca) {
            al(Uint8List.fromList(Uint8List.sublistView(hepsi, i, i + parca)));
          }
          birikmis = hepsi.sublist(i);
        },
        onDone: () {
          if (!ilk.isCompleted) return ilk.complete(false);
          final b = bu;
          if (b == null || b._kapandi) return;
          unawaited(b.kapat());
          koptu();
        },
      );
      if (!await ilk.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => false,
      )) {
        await akis.cancel();
        throw StateError('ses gelmedi');
      }
      final acik = bu = YankisizMikrofon._(sunucu, kulak, akis);
      // Giderici ölünce kayıt başka mikrofona kayabilir: yankısız sanılmasın.
      unawaited(
        sunucu.exitCode.then((_) {
          if (acik._kapandi) return;
          unawaited(acik.kapat());
          koptu();
        }),
      );
      return acik;
    } catch (e) {
      debugPrint('Yankı giderici açılamadı: $e');
      kulak?.kill();
      if (sunucu != null) await _bitir(sunucu);
      return null;
    }
  }

  static Future<bool> _geldi(Map<String, String>? ortam) async {
    final son = DateTime.now().add(const Duration(milliseconds: 1500));
    while (DateTime.now().isBefore(son)) {
      final r = await Process.run(
        'pactl',
        ['list', 'short', 'sources'],
        environment: ortam,
        stdoutEncoding: utf8,
      );
      if ('${r.stdout}'
          .split('\n')
          .any((s) => s.split('\t').elementAtOrNull(1) == _kaynak)) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    return false;
  }

  Future<void> kapat() async {
    if (_kapandi) return;
    _kapandi = true;
    _kulak.kill();
    unawaited(_akis.cancel());
    await _bitir(_sunucu);
  }

  static Future<void> _bitir(Process sunucu) async {
    try {
      await sunucu.stdin.close();
      await sunucu.exitCode.timeout(const Duration(seconds: 1));
    } catch (_) {
      sunucu.kill();
    }
  }
}
