import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Karşı taraf sessizce yok olabilir (bilgisayar uyudu, elektrik gitti, ağ
/// değişti): 15 sn'de bir yoklanır, yanıt gelmezse bağlantı kopmuş sayılır.
WebSocketChannel wsAc(Uri adres) => IOWebSocketChannel.connect(
  adres,
  pingInterval: const Duration(seconds: 15),
);
