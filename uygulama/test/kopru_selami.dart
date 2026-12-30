import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Sahte köprülerin "selam"a yanıtı (gerçek köprü gibi anahtarı bildiğini
/// kanıtlar); başka bir iletide null.
String? selamYaniti(Object? ham, [String token = 't']) {
  final m = jsonDecode('$ham') as Map;
  if (m['op'] != 'selam') return null;
  const n = 'abababababababababababababababab';
  final h = Hmac(sha256, utf8.encode(token));
  return jsonEncode({
    'no': m['no'],
    'sonuc': {
      'n': n,
      'kanit': '${h.convert(utf8.encode('kopru|${m['n']}|$n'))}',
    },
  });
}
