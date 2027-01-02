#include "masaustu.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <map>
#include <memory>
#include <string>

#include "resource.h"

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr UINT kTepsiIletisi = WM_APP + 41;
constexpr UINT kMenuAc = 1, kMenuYeni = 2, kMenuCik = 3;

HWND g_pencere = nullptr;
bool g_tepsiVar = false;
bool g_tepsideKal = false;
std::wstring g_yaziAc = L"Atölye'yi aç";
std::wstring g_yaziYeni = L"Yeni oturum";
std::wstring g_yaziCik = L"Çık";
std::wstring g_durum = L"LifeOS Atölye";
std::string g_sonOturum;  // son bildirimin oturumu: tıklanınca açılır
std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_bildirim;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_tepsi;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_uygulama;

std::wstring Genis(const std::string& s) {
  if (s.empty()) return L"";
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), w.data(), n);
  return w;
}

std::string Metin(const EncodableMap& m, const char* ad) {
  auto i = m.find(EncodableValue(ad));
  if (i == m.end()) return "";
  if (auto s = std::get_if<std::string>(&i->second)) return *s;
  return "";
}

bool Mantik(const EncodableMap& m, const char* ad) {
  auto i = m.find(EncodableValue(ad));
  if (i == m.end()) return false;
  if (auto b = std::get_if<bool>(&i->second)) return *b;
  return false;
}

void Kopyala(wchar_t* hedef, size_t boy, const std::wstring& s) {
  wcsncpy_s(hedef, boy, s.c_str(), _TRUNCATE);
}

NOTIFYICONDATAW Veri() {
  NOTIFYICONDATAW d = {};
  d.cbSize = sizeof(d);
  d.hWnd = g_pencere;
  d.uID = 1;
  return d;
}

void TepsiEkle() {
  if (g_tepsiVar || g_pencere == nullptr) return;
  NOTIFYICONDATAW d = Veri();
  d.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  d.uCallbackMessage = kTepsiIletisi;
  d.hIcon = LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  Kopyala(d.szTip, ARRAYSIZE(d.szTip), g_durum);
  if (Shell_NotifyIconW(NIM_ADD, &d)) {
    d.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &d);
    g_tepsiVar = true;
  }
}

void TepsiKaldir() {
  if (!g_tepsiVar) return;
  NOTIFYICONDATAW d = Veri();
  Shell_NotifyIconW(NIM_DELETE, &d);
  g_tepsiVar = false;
}

void PencereyiGoster() {
  if (g_pencere == nullptr) return;
  ShowWindow(g_pencere, IsIconic(g_pencere) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(g_pencere);
}

void DartaBildir(const char* yontem, EncodableValue arg) {
  if (g_bildirim) {
    g_bildirim->InvokeMethod(yontem, std::make_unique<EncodableValue>(arg));
  }
}

void BildirimGoster(const EncodableMap& m) {
  TepsiEkle();  // balon bildirimi tepsi simgesine bağlıdır
  if (!g_tepsiVar) return;
  NOTIFYICONDATAW d = Veri();
  d.uFlags = NIF_INFO;
  Kopyala(d.szInfoTitle, ARRAYSIZE(d.szInfoTitle), Genis(Metin(m, "baslik")));
  Kopyala(d.szInfo, ARRAYSIZE(d.szInfo), Genis(Metin(m, "metin")));
  d.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON |
                  (Mantik(m, "onemli") ? 0 : NIIF_NOSOUND);
  d.hBalloonIcon =
      LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  g_sonOturum = Metin(m, "oturum");
  Shell_NotifyIconW(NIM_MODIFY, &d);
  if (!g_tepsideKal) {
    // Tepsi kapalıyken simge yalnız bildirim için durur: ana pencere görünür.
  }
}

void DurumYaz(const std::wstring& yazi) {
  g_durum = yazi;
  if (!g_tepsiVar) return;
  NOTIFYICONDATAW d = Veri();
  d.uFlags = NIF_TIP | NIF_SHOWTIP;
  Kopyala(d.szTip, ARRAYSIZE(d.szTip), yazi);
  Shell_NotifyIconW(NIM_MODIFY, &d);
}

void MenuGoster() {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kMenuAc, g_yaziAc.c_str());
  AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, g_durum.c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuYeni, g_yaziYeni.c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuCik, g_yaziCik.c_str());
  POINT p;
  GetCursorPos(&p);
  SetForegroundWindow(g_pencere);
  UINT secim = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON |
                                        TPM_NONOTIFY,
                              p.x, p.y, 0, g_pencere, nullptr);
  DestroyMenu(menu);
  if (secim == kMenuAc) {
    PencereyiGoster();
  } else if (secim == kMenuYeni) {
    PencereyiGoster();
    DartaBildir("eylem", EncodableValue("yeni"));
  } else if (secim == kMenuCik) {
    TepsiKaldir();
    // Doğrudan çık: pencereyi yok et (Flutter'ın kapanış sorusu atlanır).
    DestroyWindow(g_pencere);
  }
}

}  // namespace

void MasaustuKur(flutter::BinaryMessenger* ileti, HWND pencere) {
  g_pencere = pencere;
  const auto& codec = flutter::StandardMethodCodec::GetInstance();
  g_bildirim = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      ileti, "atolye/bildirim", &codec);
  g_bildirim->SetMethodCallHandler([](const auto& call, auto sonuc) {
    const auto* arg = std::get_if<EncodableMap>(call.arguments());
    const std::string& ad = call.method_name();
    if (ad == "goster" && arg) {
      BildirimGoster(*arg);
      sonuc->Success();
    } else if (ad == "iptal") {
      sonuc->Success();
    } else if (ad == "izinVar" || ad == "izinIste") {
      sonuc->Success(EncodableValue(true));
    } else if (ad == "servis" && arg) {
      std::string baslik = Metin(*arg, "baslik"), govde = Metin(*arg, "metin");
      std::wstring yazi = L"LifeOS Atölye";
      if (Mantik(*arg, "calisiyor") && !baslik.empty()) {
        yazi = Genis(govde.empty() ? baslik : baslik + " \xC2\xB7 " + govde);
      }
      DurumYaz(yazi);
      sonuc->Success();
    } else {
      sonuc->NotImplemented();
    }
  });
  g_tepsi = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      ileti, "atolye/tepsi", &codec);
  g_tepsi->SetMethodCallHandler([](const auto& call, auto sonuc) {
    const std::string& ad = call.method_name();
    if (ad == "gizle") {
      if (g_pencere) ShowWindow(g_pencere, SW_HIDE);
    } else if (ad == "dil") {
      if (const auto* m = std::get_if<EncodableMap>(call.arguments())) {
        if (auto s = Metin(*m, "ac"); !s.empty()) g_yaziAc = Genis(s);
        if (auto s = Metin(*m, "yeni"); !s.empty()) g_yaziYeni = Genis(s);
        if (auto s = Metin(*m, "cik"); !s.empty()) g_yaziCik = Genis(s);
      }
    } else if (ad == "kur") {
      const auto* b = std::get_if<bool>(call.arguments());
      g_tepsideKal = b && *b;
      if (g_tepsideKal) {
        TepsiEkle();
      } else {
        TepsiKaldir();
      }
    }
    sonuc->Success();
  });
  g_uygulama = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      ileti, "atolye/uygulama", &codec);
  g_uygulama->SetMethodCallHandler([](const auto& call, auto sonuc) {
    if (call.method_name() != "surum") {
      sonuc->NotImplemented();
      return;
    }
    // Derlemede --build-number ile verilen numara (CMakeLists.txt).
    sonuc->Success(EncodableValue(EncodableMap{
        {EncodableValue("kod"), EncodableValue(FLUTTER_VERSION_BUILD)},
        {EncodableValue("ad"), EncodableValue(FLUTTER_VERSION)},
    }));
  });
}

std::optional<LRESULT> MasaustuIleti(HWND hwnd, UINT ileti, WPARAM wp,
                                     LPARAM lp) {
  if (ileti == WM_DESTROY) {
    TepsiKaldir();
    return std::nullopt;
  }
  if (ileti != kTepsiIletisi) return std::nullopt;
  switch (LOWORD(lp)) {
    case WM_LBUTTONUP:
    case NIN_SELECT:
    case NIN_KEYSELECT:
      PencereyiGoster();
      break;
    case WM_CONTEXTMENU:
    case WM_RBUTTONUP:
      MenuGoster();
      break;
    case NIN_BALLOONUSERCLICK:
      PencereyiGoster();
      DartaBildir("acildi", EncodableValue(g_sonOturum));
      break;
  }
  return 0;
}
