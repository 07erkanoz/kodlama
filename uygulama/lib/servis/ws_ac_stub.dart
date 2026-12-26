import 'package:web_socket_channel/web_socket_channel.dart';

WebSocketChannel wsAc(Uri adres) => WebSocketChannel.connect(adres);

/// Tarayıcıda hattaki veri görünmez.
DateTime? sonHareket(WebSocketChannel kanal) => null;
