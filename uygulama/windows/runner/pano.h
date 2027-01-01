#ifndef RUNNER_PANO_H_
#define RUNNER_PANO_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <optional>

// Panodaki resim ve dosyalar ("atolye/pano") ile pencereye bırakılan dosyalar
// ("atolye/paylas"); Linux'taki pano.cc'nin karşılığı. gorunum: Flutter'ın
// kendi penceresi (fare onun üstündedir).
void PanoKur(flutter::BinaryMessenger* ileti, HWND pencere, HWND gorunum);

// Flutter kapanmadan önce çağrılır.
void PanoBirak();

// Arka planda biten işlerin sonucunu arayüz iş parçacığında iletir.
std::optional<LRESULT> PanoIleti(UINT ileti, LPARAM lp);

#endif  // RUNNER_PANO_H_
