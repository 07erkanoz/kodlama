import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'termux.dart';

export 'tailscale_indir_stub.dart'
    if (dart.library.io) 'tailscale_indir_io.dart';

/// Telefondaki Tailscale uygulaması: Android'de VPN olarak çalışır, Termux'taki
/// köprünün bağlantıları da onun üzerinden gider. Atölye yalnız kurulu mu diye
/// bakar, açar ya da kurdurur; giriş Tailscale'in kendi ekranında yapılır.
class TailscaleUygulama {
  static const paket = 'com.tailscale.ipn';
  static const _kanal = MethodChannel('atolye/termux');

  static bool get destekleniyor => Termux.destekleniyor;

  static Future<bool> kurulu() async {
    if (!destekleniyor) return false;
    try {
      return await _kanal.invokeMethod<bool>('paketKurulu', {'paket': paket}) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Uygulamayı açar; kurulu değilse false.
  static Future<bool> ac() async {
    if (!destekleniyor) return false;
    try {
      return await _kanal.invokeMethod<bool>('paketAc', {'paket': paket}) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Play Store sayfası (Play Store yoksa tarayıcıda).
  static Future<void> magazadaAc() async {
    final market = Uri.parse('market://details?id=$paket');
    final ok = await launchUrl(
      market,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok) {
      await launchUrl(
        Uri.parse('https://play.google.com/store/apps/details?id=$paket'),
        mode: LaunchMode.externalApplication,
      );
    }
  }
}
