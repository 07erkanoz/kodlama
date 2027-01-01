#include "pano.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <ole2.h>
#include <shellapi.h>
#include <wincodec.h>

#include <cstdint>
#include <cstring>
#include <functional>
#include <memory>
#include <string>
#include <thread>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Kanal = flutter::MethodChannel<EncodableValue>;
using Is = std::function<void()>;

constexpr UINT kIsBitti = WM_APP + 42;

HWND g_pencere = nullptr;
HWND g_gorunum = nullptr;
std::unique_ptr<Kanal> g_pano;
std::unique_ptr<Kanal> g_birakma;
IDropTarget* g_hedef = nullptr;

std::string Utf8(const std::wstring& w) {
  if (w.empty()) return "";
  const int boy = static_cast<int>(w.size());
  const int n =
      WideCharToMultiByte(CP_UTF8, 0, w.data(), boy, nullptr, 0, nullptr,
                          nullptr);
  std::string s(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), boy, s.data(), n, nullptr,
                      nullptr);
  return s;
}

// Kanallar yalnız arayüz iş parçacığında kullanılır: iş oraya gönderilir.
void Arayuzde(Is is) {
  auto* p = new Is(std::move(is));
  if (!PostMessageW(g_pencere, kIsBitti, 0, reinterpret_cast<LPARAM>(p))) {
    delete p;
  }
}

void Ekle(EncodableList* liste, const std::wstring& yol, bool klasor) {
  WIN32_FILE_ATTRIBUTE_DATA b = {};
  if (!GetFileAttributesExW(yol.c_str(), GetFileExInfoStandard, &b)) return;
  if ((b.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0 && !klasor) return;
  const size_t son = yol.find_last_of(L"\\/");
  const std::wstring ad =
      son == std::wstring::npos ? yol : yol.substr(son + 1);
  const int64_t boyut =
      static_cast<int64_t>((static_cast<uint64_t>(b.nFileSizeHigh) << 32) |
                           b.nFileSizeLow);
  liste->push_back(EncodableValue(EncodableMap{
      {EncodableValue("ad"), EncodableValue(Utf8(ad.empty() ? yol : ad))},
      {EncodableValue("yol"), EncodableValue(Utf8(yol))},
      {EncodableValue("boyut"), EncodableValue(boyut)},
  }));
}

std::vector<std::wstring> Yollar(HDROP h) {
  std::vector<std::wstring> yollar;
  const UINT say = DragQueryFileW(h, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < say; i++) {
    const UINT boy = DragQueryFileW(h, i, nullptr, 0);
    std::wstring yol(boy + 1, L'\0');
    yol.resize(DragQueryFileW(h, i, yol.data(), boy + 1));
    if (!yol.empty()) yollar.push_back(std::move(yol));
  }
  return yollar;
}

// Yapıştırılan resimler geçici klasörde durur; bir günden eskiler silinir.
std::wstring YeniDosya() {
  wchar_t gecici[MAX_PATH + 1];
  const DWORD n = GetTempPathW(MAX_PATH + 1, gecici);
  if (n == 0 || n > MAX_PATH) return L"";
  std::wstring klasor = std::wstring(gecici, n) + L"Atolye";
  CreateDirectoryW(klasor.c_str(), nullptr);
  klasor += L"\\pano";
  CreateDirectoryW(klasor.c_str(), nullptr);
  FILETIME ft;
  GetSystemTimeAsFileTime(&ft);
  const auto sayi = [](const FILETIME& t) {
    return (static_cast<uint64_t>(t.dwHighDateTime) << 32) | t.dwLowDateTime;
  };
  const uint64_t simdi = sayi(ft);
  WIN32_FIND_DATAW b;
  HANDLE ara = FindFirstFileW((klasor + L"\\pano_*").c_str(), &b);
  if (ara != INVALID_HANDLE_VALUE) {
    constexpr uint64_t kGun = 24ULL * 60 * 60 * 10000000;
    do {
      if ((b.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0 &&
          sayi(b.ftLastWriteTime) + kGun < simdi) {
        DeleteFileW((klasor + L"\\" + b.cFileName).c_str());
      }
    } while (FindNextFileW(ara, &b));
    FindClose(ara);
  }
  return klasor + L"\\pano_" + std::to_wstring(simdi / 10000) + L".png";
}

bool Yaz(const std::wstring& yol, const void* veri, size_t boy) {
  if (yol.empty() || boy == 0 || boy > MAXDWORD) return false;
  HANDLE f = CreateFileW(yol.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                         FILE_ATTRIBUTE_NORMAL, nullptr);
  if (f == INVALID_HANDLE_VALUE) return false;
  DWORD yazilan = 0;
  const BOOL tamam =
      WriteFile(f, veri, static_cast<DWORD>(boy), &yazilan, nullptr);
  CloseHandle(f);
  if (tamam && yazilan == boy) return true;
  DeleteFileW(yol.c_str());
  return false;
}

template <class T>
struct Birakici {
  void operator()(T* p) const { p->Release(); }
};
template <class T>
using Com = std::unique_ptr<T, Birakici<T>>;

// Ekran görüntüsü ve kopyalanan resimler: Windows biçimi PNG'ye çevrilir.
// Saydamlık atılır: çoğu program o kanalı boş (bütünüyle saydam) bırakır.
Com<IWICBitmapSource> Resim(IWICImagingFactory* fabrika, HBITMAP h) {
  IWICBitmap* b = nullptr;
  if (FAILED(fabrika->CreateBitmapFromHBITMAP(h, nullptr, WICBitmapIgnoreAlpha,
                                              &b))) {
    return nullptr;
  }
  return Com<IWICBitmapSource>(b);
}

bool PngYaz(IWICImagingFactory* fabrika, IWICBitmapSource* resim,
            const std::wstring& yol) {
  if (yol.empty()) return false;
  IWICStream* akis = nullptr;
  if (FAILED(fabrika->CreateStream(&akis))) return false;
  Com<IWICStream> akisSahibi(akis);
  if (FAILED(akis->InitializeFromFilename(yol.c_str(), GENERIC_WRITE))) {
    return false;
  }
  IWICBitmapEncoder* kodlayici = nullptr;
  if (FAILED(fabrika->CreateEncoder(GUID_ContainerFormatPng, nullptr,
                                    &kodlayici))) {
    return false;
  }
  Com<IWICBitmapEncoder> kodlayiciSahibi(kodlayici);
  if (FAILED(kodlayici->Initialize(akis, WICBitmapEncoderNoCache))) {
    return false;
  }
  IWICBitmapFrameEncode* kare = nullptr;
  if (FAILED(kodlayici->CreateNewFrame(&kare, nullptr))) return false;
  Com<IWICBitmapFrameEncode> kareSahibi(kare);
  return SUCCEEDED(kare->Initialize(nullptr)) &&
         SUCCEEDED(kare->WriteSource(resim, nullptr)) &&
         SUCCEEDED(kare->Commit()) && SUCCEEDED(kodlayici->Commit());
}

// Sırayla: dosya yöneticisinden kopyalanan dosyalar, düz metin (Flutter
// kendisi yapıştırır: boş liste döner), resim. Arayüzün dışında çalışır:
// panonun sahibi yanıt vermese de pencere donmaz.
EncodableList PanoIcerigi() {
  EncodableList liste;
  bool acik = false;
  for (int i = 0; i < 20 && !acik; i++) {  // başka program o an okuyor olabilir
    acik = OpenClipboard(nullptr) != FALSE;
    if (!acik) Sleep(25);
  }
  if (!acik) return liste;
  std::vector<std::wstring> yollar;
  if (HANDLE h = GetClipboardData(CF_HDROP)) {
    yollar = Yollar(static_cast<HDROP>(h));
  }
  if (!yollar.empty()) {
    CloseClipboard();
    for (const auto& y : yollar) Ekle(&liste, y, false);
    return liste;
  }
  if (IsClipboardFormatAvailable(CF_UNICODETEXT)) {
    CloseClipboard();
    return liste;
  }
  const std::wstring yol = YeniDosya();
  bool yazildi = false;
  const UINT png = RegisterClipboardFormatW(L"PNG");
  if (HANDLE h = IsClipboardFormatAvailable(png) ? GetClipboardData(png)
                                                 : nullptr) {
    static const unsigned char kImza[] = {0x89, 'P', 'N', 'G'};
    const void* veri = GlobalLock(h);
    const size_t boy = GlobalSize(h);
    if (veri != nullptr) {
      if (boy > sizeof(kImza) && memcmp(veri, kImza, sizeof(kImza)) == 0) {
        yazildi = Yaz(yol, veri, boy);
      }
      GlobalUnlock(h);
    }
  }
  if (!yazildi) {
    IWICImagingFactory* f = nullptr;
    HANDLE h = GetClipboardData(CF_BITMAP);  // CF_DIB'den kendisi üretir
    if (h != nullptr &&
        SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                   CLSCTX_INPROC_SERVER,
                                   IID_IWICImagingFactory,
                                   reinterpret_cast<void**>(&f)))) {
      Com<IWICImagingFactory> fabrika(f);
      auto resim = Resim(f, static_cast<HBITMAP>(h));
      CloseClipboard();  // resim kopyalandı: çevirirken pano tutulmasın
      if (resim && !PngYaz(f, resim.get(), yol)) DeleteFileW(yol.c_str());
      if (resim) Ekle(&liste, yol, false);
      return liste;
    }
  }
  CloseClipboard();
  if (yazildi) Ekle(&liste, yol, false);
  return liste;
}

void Uzerinde(bool v) {
  static bool onceki = false;
  if (onceki == v || !g_birakma) return;
  onceki = v;
  g_birakma->InvokeMethod("uzerinde", std::make_unique<EncodableValue>(v));
}

class BirakmaHedefi : public IDropTarget {
 public:
  virtual ~BirakmaHedefi() = default;

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID kimlik,
                                           void** nesne) override {
    if (kimlik == IID_IUnknown || kimlik == IID_IDropTarget) {
      *nesne = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *nesne = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(InterlockedIncrement(&sayac_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const LONG n = InterlockedDecrement(&sayac_);
    if (n == 0) delete this;
    return static_cast<ULONG>(n);
  }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* veri, DWORD, POINTL,
                                      DWORD* etki) override {
    FORMATETC b = Bicim();
    alinir_ = veri != nullptr && veri->QueryGetData(&b) == S_OK;
    Uzerinde(alinir_);
    return EtkiYaz(etki);
  }

  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD* etki) override {
    return EtkiYaz(etki);
  }

  HRESULT STDMETHODCALLTYPE DragLeave() override {
    Uzerinde(false);
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE Drop(IDataObject* veri, DWORD, POINTL,
                                 DWORD* etki) override {
    Uzerinde(false);
    FORMATETC b = Bicim();
    STGMEDIUM ortam = {};
    if (!alinir_ || veri == nullptr || FAILED(veri->GetData(&b, &ortam))) {
      if (etki != nullptr) *etki = DROPEFFECT_NONE;
      return S_OK;
    }
    std::vector<std::wstring> yollar = Yollar(static_cast<HDROP>(ortam.hGlobal));
    ReleaseStgMedium(&ortam);
    EtkiYaz(etki);
    if (yollar.empty() || !g_birakma) return S_OK;
    // Dosyalar yavaş bir ağ diskinde olabilir: arayüz beklemez. Hedef şimdi
    // belirlenir; bakarken başka klasöre geçilebilir.
    static int32_t sira = 0;
    const int32_t no = ++sira;
    g_birakma->InvokeMethod("birakiliyor",
                            std::make_unique<EncodableValue>(no));
    std::thread([yollar = std::move(yollar), no] {
      EncodableList liste;
      for (const auto& y : yollar) Ekle(&liste, y, true);
      Arayuzde([liste = std::move(liste), no] {
        if (!g_birakma) return;
        g_birakma->InvokeMethod(
            "birakildi", std::make_unique<EncodableValue>(EncodableMap{
                             {EncodableValue("no"), EncodableValue(no)},
                             {EncodableValue("dosyalar"),
                              EncodableValue(liste)},
                         }));
      });
    }).detach();
    return S_OK;
  }

 private:
  static FORMATETC Bicim() {
    return {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  }

  // Yalnız kopyalanır: taşıma seçilse kaynak dosyayı silerdi.
  HRESULT EtkiYaz(DWORD* etki) const {
    if (etki != nullptr) {
      *etki = alinir_ ? (*etki & DROPEFFECT_COPY) : DROPEFFECT_NONE;
    }
    return S_OK;
  }

  LONG sayac_ = 1;
  bool alinir_ = false;
};

}  // namespace

void PanoKur(flutter::BinaryMessenger* ileti, HWND pencere, HWND gorunum) {
  g_pencere = pencere;
  g_gorunum = gorunum;
  const auto& codec = flutter::StandardMethodCodec::GetInstance();
  g_pano = std::make_unique<Kanal>(ileti, "atolye/pano", &codec);
  g_pano->SetMethodCallHandler([](const auto& cagri, auto sonuc) {
    if (cagri.method_name() != "icerik") {
      sonuc->NotImplemented();
      return;
    }
    std::shared_ptr<flutter::MethodResult<EncodableValue>> s =
        std::move(sonuc);
    std::thread([s] {
      const bool com = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
      EncodableList liste = PanoIcerigi();
      if (com) CoUninitialize();
      Arayuzde([s, liste = std::move(liste)] {
        s->Success(EncodableValue(liste));
      });
    }).detach();
  });
  g_birakma = std::make_unique<Kanal>(ileti, "atolye/paylas", &codec);
  OleInitialize(nullptr);
  g_hedef = new BirakmaHedefi();
  RegisterDragDrop(g_gorunum, g_hedef);
}

void PanoBirak() {
  if (g_hedef != nullptr) {
    RevokeDragDrop(g_gorunum);
    g_hedef->Release();
    g_hedef = nullptr;
    OleUninitialize();
  }
  g_birakma = nullptr;
  g_pano = nullptr;
}

std::optional<LRESULT> PanoIleti(UINT ileti, LPARAM lp) {
  if (ileti != kIsBitti) return std::nullopt;
  std::unique_ptr<Is> is(reinterpret_cast<Is*>(lp));
  if (is && g_pano) (*is)();
  return 0;
}
