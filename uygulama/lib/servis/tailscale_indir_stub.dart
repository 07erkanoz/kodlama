import 'package:flutter/foundation.dart';

import '../dil/dil.dart';

/// Web'de Tailscale indirilemez.
class TailscaleIndirici {
  final ilerleme = ValueNotifier<double?>(null);
  final durum = ValueNotifier<String>('');
  Future<String> indir() async => throw UnsupportedError(tx('yalnız Android'));
}
