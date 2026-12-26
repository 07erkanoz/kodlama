import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

final _hatlar = Expando<_Hat>();

/// Hat bu kadar sessiz kalınca yoklanır, bir bu kadar daha yanıtsızsa kapatılır
/// (testler kısaltır).
Duration hatYoklama = const Duration(seconds: 15);

/// Karşı taraf sessizce yok olabilir (bilgisayar uyudu, elektrik gitti, ağ
/// değişti): 15 sn'de bir yoklanır, yanıt gelmezse bağlantı kopmuş sayılır.
/// Veri akarken yoklanmaz: yanıt, yavaş hatta inen büyük verinin arkasında
/// kalır ve çalışan bağlantı 30 saniyede kesilirdi.
WebSocketChannel wsAc(Uri adres) {
  final hat = _Hat();
  // WebSocket.connect'in kendi istemcisi gibi HttpOverrides'tan etkilenmez.
  final istemci = HttpOverrides.runWithHttpOverrides(HttpClient.new, _Duz())
    ..connectionFactory = (uri, _, _) async {
      final g = await Socket.startConnect(uri.host, uri.port);
      return ConnectionTask.fromSocket(
        g.socket.then((s) => _SayanSoket(s, hat)),
        g.cancel,
      );
    };
  final kanal = IOWebSocketChannel(
    WebSocket.connect('$adres', customClient: istemci).then((ws) {
      istemci.close(); // hat ayrıldı; istemciye gerek kalmadı
      hat.ws = ws..pingInterval = hatYoklama;
      return ws;
    }),
  );
  _hatlar[kanal] = hat;
  return kanal;
}

/// Hatta en son ne zaman veri geçti.
DateTime? sonHareket(WebSocketChannel kanal) => _hatlar[kanal]?.son;

class _Duz extends HttpOverrides {}

class _Hat {
  WebSocket? ws;
  DateTime son = DateTime.now();
  DateTime _kurulan = DateTime.now();

  void hareket() {
    son = DateTime.now();
    if (son.difference(_kurulan) < hatYoklama ~/ 15) return;
    _kurulan = son;
    // Yeniden atamak bekleyen yoklamayı ve kapatma sayacını baştan kurar.
    ws?.pingInterval = hatYoklama;
  }
}

/// Gelen ve giden baytları hatta bildiren soket.
class _SayanSoket extends StreamView<Uint8List> implements Socket {
  _SayanSoket(this._s, this._hat)
    : super(
        _s.map((b) {
          _hat.hareket();
          return b;
        }),
      );
  final Socket _s;
  final _Hat _hat;

  /// Büyük ileti parça parça yazılır ki gönderirken de ilerleme görünsün.
  Stream<List<int>> _parcala(Stream<List<int>> akis) async* {
    const boy = 32 * 1024;
    await for (final b in akis) {
      for (var i = 0; i < b.length; i += boy) {
        yield b.length <= boy
            ? b
            : b.sublist(i, i + boy < b.length ? i + boy : b.length);
        // Küçük yazılar (yoklamanın kendisi) sayılmaz: ölü hatta da yazılır.
        if (b.length > boy) _hat.hareket();
      }
    }
  }

  @override
  Future<dynamic> addStream(Stream<List<int>> stream) =>
      _s.addStream(_parcala(stream));

  @override
  Encoding get encoding => _s.encoding;
  @override
  set encoding(Encoding e) => _s.encoding = e;
  @override
  void add(List<int> data) => _s.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _s.addError(error, stackTrace);
  @override
  void write(Object? object) => _s.write(object);
  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _s.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _s.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _s.writeln(object);
  @override
  Future<dynamic> flush() => _s.flush();
  @override
  Future<dynamic> close() => _s.close();
  @override
  Future<dynamic> get done => _s.done;
  @override
  void destroy() => _s.destroy();
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _s.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _s.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _s.setRawOption(option);
  @override
  int get port => _s.port;
  @override
  int get remotePort => _s.remotePort;
  @override
  InternetAddress get address => _s.address;
  @override
  InternetAddress get remoteAddress => _s.remoteAddress;
}
