import 'dart:typed_data';

import '../dil/dil.dart';

Future<Uint8List> yerelDosyaOku(String yol) =>
    throw UnsupportedError(tx('web\'de yerel dosya okunamaz'));

Stream<List<int>> yerelDosyaAkisi(String yol) =>
    throw UnsupportedError(tx('web\'de yerel dosya okunamaz'));

Future<bool> yerelDosyaMi(String yol) async => true;
