import 'dart:convert';

import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// İki profil aynı köprüye çıkıyorsa adı makineye uyan kalır.
void main() {
  test('t100 kaydı ofise çıkıyorsa ofis kalır, t100 gizlenir', () async {
    SharedPreferences.setMockInitialValues({
      'flutter.kopruProfilleri': jsonEncode([
        {
          'id': 'p1',
          'ad': 't100',
          'sunucu': 't100',
          'port': 8765,
          'token': 'A',
          'makine': 'erkan-ofis',
        },
        {
          'id': 'p2',
          'ad': 'ofis',
          'sunucu': 'ofis',
          'port': 8765,
          'token': 'A',
          'makine': 'erkan-ofis',
        },
        {
          'id': 'p3',
          'ad': 'ev',
          'sunucu': 'ev',
          'port': 8765,
          'token': 'B',
          'makine': 'ev-pc',
        },
      ]),
    });
    final c = Calisma(await Ayarlar.yukle());
    expect(c.makineListesi.map((m) => m.$2), ['Bu cihaz', 'ofis', 'ev']);
    final t100 = c.ayarlar.kopruProfilleri.first;
    expect(c.ayniMakine(t100)?['ad'], 'ofis');
    expect(c.makineAdi('p1'), 't100');
  });

  test('etkin profil yinelenense de görünür, eşi gizlenir', () async {
    SharedPreferences.setMockInitialValues({
      'flutter.kopruProfilleri': jsonEncode([
        {
          'id': 'p1',
          'ad': 't100',
          'sunucu': 't100',
          'port': 8765,
          'token': 'A',
          'makine': 'erkan-ofis',
        },
        {
          'id': 'p2',
          'ad': 'ofis',
          'sunucu': 'ofis',
          'port': 8765,
          'token': 'A',
          'makine': 'erkan-ofis',
        },
      ]),
      'flutter.etkinProfil': 'p1',
    });
    final c = Calisma(await Ayarlar.yukle());
    expect(c.makineListesi.map((m) => m.$2), ['Bu cihaz', 't100']);
  });
}
