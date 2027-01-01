#ifndef RUNNER_MASAUSTU_H_
#define RUNNER_MASAUSTU_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <optional>

// Windows masaüstü: sistem tepsisi ve bildirimler (Linux'taki masaustu.cc'nin
// karşılığı). Kanallar: "atolye/bildirim", "atolye/tepsi",
// "atolye/uygulama" (kurulu sürüm).
void MasaustuKur(flutter::BinaryMessenger* ileti, HWND pencere);

// Tepsi simgesinin iletilerini karşılar; karşıladıysa sonuç döner.
std::optional<LRESULT> MasaustuIleti(HWND hwnd, UINT ileti, WPARAM wp,
                                     LPARAM lp);

#endif  // RUNNER_MASAUSTU_H_
