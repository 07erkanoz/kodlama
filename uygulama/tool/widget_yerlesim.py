"""Atölye ana ekran widget'ının parçalarını üretir: python3 tool/widget_yerlesim.py android/app/src/main/res

Widget çalışırken bu parçalardan kurulur (AtolyeWidget.kt, addView): bölümlerin sırası, sayısı ve boyu
ayara göre değişir. onizleme_* dosyaları yalnız başlatıcının widget seçicisindeki örnek görünümlerdir.
Widget'larda yalnız izinli sınıflar kullanılabilir: düz View yok, boşluk için FrameLayout.
"""
import re
import sys
from pathlib import Path

RES = Path(sys.argv[1])
NS = 'xmlns:android="http://schemas.android.com/apk/res/android"'
UST = ('<?xml version="1.0" encoding="utf-8"?>\n'
       "<!-- Üretildi: tool/widget_yerlesim.py, elle düzenlemeyin. Renkler ve boylar AtolyeWidget.kt'de ayarlanır. -->\n")
YAZI, YAZI2, VURGU = "#ECEBFF", "#C4C3DE", "#8B8CF8"
SIMGELER = {
    "wi_masaustu": "M21,2H3C1.9,2 1,2.9 1,4v12c0,1.1 0.9,2 2,2h7v2H8v2h8v-2h-2v-2h7c1.1,0 2,-0.9 2,-2V4C23,2.9 22.1,2 21,2z"
                   "M21,16H3V4h18V16z",
    "wi_terminal": "M20,4H4C2.89,4 2,4.9 2,6v12c0,1.1 0.89,2 2,2h16c1.1,0 2,-0.9 2,-2V6C22,4.9 21.11,4 20,4z"
                   "M20,18H4V8h16V18zM18,17h-6v-2h6V17zM7.5,17l-1.41,-1.41L8.67,13l-2.59,-2.59L7.5,9l4,4L7.5,17z",
    "wi_ayar": "M19.14,12.94c0.04,-0.3 0.06,-0.61 0.06,-0.94c0,-0.32 -0.02,-0.64 -0.07,-0.94l2.03,-1.58c0.18,-0.14 0.23,-0.41 "
               "0.12,-0.61l-1.92,-3.32c-0.12,-0.22 -0.37,-0.29 -0.59,-0.22l-2.39,0.96c-0.5,-0.38 -1.03,-0.7 -1.62,-0.94L14.4,2.81"
               "c-0.04,-0.24 -0.24,-0.41 -0.48,-0.41h-3.84c-0.24,0 -0.43,0.17 -0.47,0.41L9.25,5.35C8.66,5.59 8.12,5.92 7.63,6.29"
               "L5.24,5.33c-0.22,-0.08 -0.47,0 -0.59,0.22L2.74,8.87C2.62,9.08 2.66,9.34 2.86,9.48l2.03,1.58C4.84,11.36 4.8,11.69 "
               "4.8,12s0.02,0.64 0.07,0.94l-2.03,1.58c-0.18,0.14 -0.23,0.41 -0.12,0.61l1.92,3.32c0.12,0.22 0.37,0.29 0.59,0.22"
               "l2.39,-0.96c0.5,0.38 1.03,0.7 1.62,0.94l0.36,2.54c0.05,0.24 0.24,0.41 0.48,0.41h3.84c0.24,0 0.44,-0.17 0.47,-0.41"
               "l0.36,-2.54c0.59,-0.24 1.13,-0.56 1.62,-0.94l2.39,0.96c0.22,0.08 0.47,0 0.59,-0.22l1.92,-3.32c0.12,-0.22 0.07,-0.47 "
               "-0.12,-0.61L19.14,12.94zM12,15.6c-1.98,0 -3.6,-1.62 -3.6,-3.6s1.62,-3.6 3.6,-3.6s3.6,1.62 3.6,3.6S13.98,15.6 12,15.6z",
    "wi_kota": "M5,9.2h3V19H5zM10.6,5h2.8v14h-2.8zM16.2,13H19v6h-2.8z",
    # akış widget'ı
    "wi_kalem": "M3,17.25V21h3.75L17.81,9.94l-3.75,-3.75L3,17.25zM20.71,7.04c0.39,-0.39 0.39,-1.02 0,-1.41l-2.34,-2.34"
                "c-0.39,-0.39 -1.02,-0.39 -1.41,0l-1.83,1.83 3.75,3.75 1.83,-1.83z",
    "wi_dur": "M7,7h10v10H7z",
    "wi_ac": "M19,19H5V5h7V3H5C3.89,3 3,3.9 3,5v14c0,1.1 0.89,2 2,2h14c1.1,0 2,-0.9 2,-2v-7h-2v7zM14,3v2h3.59l-9.83,9.83 "
             "1.41,1.41L19,6.41V10h2V3h-7z",
    "wi_asagi": "M7.41,8.59L12,13.17l4.59,-4.58L18,10l-6,6 -6,-6 1.41,-1.41z",
    "wi_sol": "M15.41,7.41L14,6l-6,6 6,6 1.41,-1.41L10.83,12z",
    "wi_sag": "M10,6L8.59,7.41 13.17,12l-4.58,4.59L10,18l6,-6z",
    "wi_kapat": "M19,6.41L17.59,5 12,10.59 6.41,5 5,6.41 10.59,12 5,17.59 6.41,19 12,13.41 17.59,19 19,17.59 13.41,12z",
    "wi_dosya": "M14,2H6C4.9,2 4.01,2.9 4.01,4L4,20c0,1.1 0.89,2 1.99,2H18c1.1,0 2,-0.9 2,-2V8l-6,-6zM16,18H8v-2h8v2zM16,14H8v-2"
                "h8v2zM13,9V3.5L18.5,9H13z",
    "wi_metin": "M20,2H4C2.9,2 2,2.9 2,4v18l4,-4h14c1.1,0 2,-0.9 2,-2V4C22,2.9 21.1,2 20,2zM20,16H5.17L4,17.17V4h16v12z",
    "wi_sen": "M12,12c2.21,0 4,-1.79 4,-4s-1.79,-4 -4,-4 -4,1.79 -4,4 1.79,4 4,4zM12,14c-2.67,0 -8,1.34 -8,4v2h16v-2"
              "c0,-2.66 -5.33,-4 -8,-4z",
    "wi_hata": "M11,15h2v2h-2zM11,7h2v6h-2zM12,2C6.47,2 2,6.5 2,12s4.47,10 10,10 10,-4.48 10,-10S17.52,2 12,2zM12,20"
               "c-4.42,0 -8,-3.58 -8,-8s3.58,-8 8,-8 8,3.58 8,8 -3.58,8 -8,8z",
    "wi_onay": "M9,16.17L4.83,12l-1.42,1.41L9,19 21,7l-1.41,-1.41z",
    "wi_web": "M12,2C6.48,2 2,6.48 2,12s4.48,10 10,10 10,-4.48 10,-10S17.52,2 12,2zM12,20c-4.41,0 -8,-3.59 -8,-8s3.59,-8 8,-8 "
              "8,3.59 8,8 -3.59,8 -8,8zM8,11h8v2H8z",
    "wi_ajan": "M22,11V3h-7v3H9V3H2v8h7V8h2v10h4v3h7v-8h-7v3h-2V8h2v3z",
}


def resim(id_, src, g, y, renk=None, ek=""):
    kimlik = f'android:id="@+id/{id_}" ' if id_ else ""
    tint = f'android:tint="{renk}" ' if renk else ""
    return (f'<ImageView {kimlik}android:layout_width="{g}" android:layout_height="{y}" android:src="@drawable/{src}" '
            f'{tint}{ek} android:importantForAccessibility="no"/>')


def yazi(id_, metin, boy, renk=YAZI, g="wrap_content", ek=""):
    return (f'<TextView android:id="@+id/{id_}" android:layout_width="{g}" android:layout_height="wrap_content" '
            f'android:text="{metin}" android:textSize="{boy}sp" android:textColor="{renk}" android:maxLines="1" '
            f'android:ellipsize="end" android:includeFontPadding="false" {ek}/>')


def kap(yon, icerik, g="match_parent", y="wrap_content", id_=None, ek=""):
    kimlik = f'android:id="@+id/{id_}" ' if id_ else ""
    return (f'<LinearLayout {kimlik}android:layout_width="{g}" android:layout_height="{y}" '
            f'android:orientation="{yon}" {ek}>{"".join(icerik)}</LinearLayout>')


def cerceve(icerik, g="match_parent", y="wrap_content", id_=None, ek=""):
    kimlik = f'android:id="@+id/{id_}" ' if id_ else ""
    return f'<FrameLayout {kimlik}android:layout_width="{g}" android:layout_height="{y}" {ek}>{"".join(icerik)}</FrameLayout>'


def zemin(id_, alfa, renk="#FFFFFF"):
    """Yuvarlak köşeli zemin: rengi ve opaklığı koddan (düz View'ın zemini eski Android'de boyanamaz)."""
    return resim(id_, "widget_yuvarlak", "match_parent", "match_parent", renk, f'android:scaleType="fitXY" android:alpha="{alfa}"')


AGIRLIK = 'android:layout_weight="1"'
ORTA = 'android:gravity="center_vertical"'


def govde(id_kap, yon):
    return cerceve([
        resim("arka", "widget_arka_20", "match_parent", "match_parent", "#14141C", 'android:scaleType="fitXY"'),
        kap(yon, id_kap[1], y="match_parent", id_=id_kap[0], ek='android:padding="14dp" ' + (ORTA if yon == "horizontal" else "")),
        # Başlığı olmayan görünümlerde ayar düğmesi köşede durur.
        cerceve([resim("ayar_kose_simge", "wi_ayar", "16dp", "16dp", YAZI2, 'android:layout_gravity="center"')],
                "40dp", "40dp", "ayar_kose", 'android:layout_gravity="top|end" android:visibility="gone"'),
    ], y="match_parent", id_="kok")


def baslik(alt="· 2"):
    return kap("horizontal", [
        resim("simge", "ic_bildirim", "16dp", "16dp", VURGU),
        yazi("ad", "Atölye", 14, ek='android:layout_marginStart="6dp" android:textStyle="bold"'),
        yazi("alt_baslik", alt, 11, YAZI2, "0dp", f'{AGIRLIK} android:layout_marginStart="6dp"'),
        resim("nokta", "widget_nokta", "8dp", "8dp", "#5DCAA5"),
        cerceve([resim("yenile_simge", "wi_yenile", "16dp", "16dp", YAZI2, 'android:layout_gravity="center_vertical|end"')],
                "32dp", "match_parent", "yenile"),
        cerceve([resim("ayar_simge", "wi_ayar", "16dp", "16dp", YAZI2, 'android:layout_gravity="center_vertical|end"')],
                "32dp", "match_parent", "ayar"),
    ], y="24dp", ek=ORTA)


def ozet():
    return kap("vertical", [
        kap("horizontal", [
            yazi("sayi", "2", 28, ek='android:textStyle="bold"'),
            yazi("sayi_yazi", "@string/widget_calisiyor", 12, YAZI2, "0dp", f'{AGIRLIK} android:layout_marginStart="7dp"'),
        ], ek='android:baselineAligned="true"'),
        yazi("hap", "", 11, "#FAC775", ek='android:paddingStart="8dp" android:paddingEnd="8dp" android:paddingTop="3dp" '
             'android:paddingBottom="3dp" android:layout_marginTop="6dp" android:background="@drawable/widget_hap" '
             'android:visibility="gone"'),
    ], ek='android:paddingTop="6dp"')


def serit_ozet():
    return kap("horizontal", [
        resim("simge", "ic_bildirim", "18dp", "18dp", VURGU),
        resim("nokta", "widget_nokta", "8dp", "8dp", "#5DCAA5", 'android:layout_marginStart="8dp"'),
        yazi("ozet", "@string/widget_calisiyor", 13, g="0dp", ek=f'{AGIRLIK} android:layout_marginStart="8dp"'),
    ], g="0dp", y="match_parent", ek=f"{AGIRLIK} {ORTA}")


def karar(id_, ilk=False):
    return cerceve([zemin(f"{id_}_zemin", "1" if ilk else "0.1"),
                    yazi(f"{id_}_yazi", "", 12, ek='android:layout_gravity="center" android:paddingStart="4dp" android:paddingEnd="4dp"')],
                   "0dp", "match_parent", id_, AGIRLIK + ("" if ilk else ' android:layout_marginStart="6dp"'))


def onay():
    return cerceve([
        zemin("onay_zemin", "0.17", "#EF9F27"),
        kap("vertical", [
            yazi("onay_baslik", "", 12, "#FAC775", "match_parent", 'android:textStyle="bold"'),
            yazi("onay_metin", "", 13, g="match_parent", ek='android:layout_marginTop="3dp"'),
            kap("horizontal", [karar("izin", True), karar("hep"), karar("red")], y="36dp",
                ek='android:layout_marginTop="9dp"'),
        ], y="match_parent", ek='android:padding="10dp"'),
    ], ek='android:layout_marginTop="8dp"')


def satir(ad="Claude · Atölye", durum="12:40", renk="#D97757", iki=False):
    orta = yazi("satir_ad", ad, 13, g="match_parent")
    if iki:
        orta += yazi("satir_alt", "", 11, YAZI2, "match_parent", 'android:layout_marginTop="2dp"')
    return kap("horizontal", [
        resim("satir_nokta", "widget_nokta", "8dp", "8dp", renk),
        kap("vertical", [orta], "0dp", ek=f'{AGIRLIK} android:layout_marginStart="9dp"'),
        yazi("satir_durum", durum, 11, YAZI2, ek='android:layout_marginStart="8dp"'),
    ], id_="satir", ek=ORTA + ' android:paddingTop="6dp" android:paddingBottom="6dp"')


def cubuk(ad="Claude", metin="%62", renk="#D97757", doluluk=None):
    dolu = resim("kota_dolu", "widget_cubuk_dolu", "match_parent", "match_parent", renk, 'android:scaleType="fitXY"')
    if doluluk:  # seçicideki örnekte düzey koddan verilemez
        dolu = kap("horizontal", [
            resim(None, "widget_cubuk_zemin", "0dp", "match_parent", renk, f'android:scaleType="fitXY" android:layout_weight="{doluluk}"'),
            cerceve([], "0dp", "1dp", ek=f'android:layout_weight="{100 - doluluk}"')], y="match_parent")
    return kap("vertical", [
        kap("horizontal", [yazi("kota_ad", ad, 11, YAZI2, "0dp", AGIRLIK), yazi("kota_yazi", metin, 11, YAZI2,
                                                                                 ek='android:layout_marginStart="8dp"')]),
        cerceve([resim("kota_zemin", "widget_cubuk_zemin", "match_parent", "match_parent", "#888780",
                       'android:scaleType="fitXY" android:alpha="0.25"'), dolu],
                y="5dp", ek='android:layout_marginTop="4dp"'),
    ], id_="kota_satir", ek='android:paddingTop="5dp" android:paddingBottom="5dp"')


def halka(src="widget_halka_ornek", ad="Claude", metin="62"):
    return kap("vertical", [
        cerceve([resim("halka", src, "wrap_content", "wrap_content"),
                 yazi("halka_yuzde", metin, 13, ek='android:layout_gravity="center" android:textStyle="bold"')],
                "wrap_content"),
        yazi("halka_ad", ad, 11, YAZI, ek='android:layout_marginTop="4dp"'),
        yazi("halka_alt", "", 10, YAZI2, ek='android:layout_marginTop="1dp"'),
    ], "0dp", "match_parent", "halka_kap", f'{AGIRLIK} android:gravity="center"')


def dugme(simge="wi_ekle", metin="", buyuk=False, ilk=False, kucuk=False):
    icerik = [resim("dugme_simge", simge, *(("22dp", "22dp") if buyuk else ("17dp", "17dp")), YAZI)]
    if metin is not None:
        icerik.append(yazi("dugme_yazi", metin, 12, ek=f'android:layout_margin{"Top" if buyuk else "Start"}="5dp"'))
    return cerceve([
        zemin("dugme_zemin", "0.09"),
        kap("vertical" if buyuk else "horizontal", icerik, "wrap_content", ek='android:layout_gravity="center" android:gravity="center"'),
    ], "44dp" if kucuk else "0dp", "match_parent", "dugme",
        ("" if kucuk else AGIRLIK) + ("" if ilk else ' android:layout_marginStart="6dp"'))


# --- akış widget'ı

def kare(id_, src, ek=""):
    """Yalnız simgeli kare düğme (36dp; yüksekliği satırı belirler)."""
    return cerceve([zemin(f"{id_}_zemin", "0.12"), resim(f"{id_}_simge", src, "18dp", "18dp", YAZI, 'android:layout_gravity="center"')],
                   "38dp", "match_parent", id_, ek)


def akis_ust(ad="", alt=""):
    """Sohbetin adı (dokununca liste), ne yaptığı, durdurma ve açma."""
    return kap("horizontal", [
        kap("horizontal", [
            resim("satir_nokta", "widget_nokta", "9dp", "9dp", "#D97757"),
            kap("vertical", [yazi("ad", ad, 14, g="wrap_content", ek='android:textStyle="bold"'),
                             yazi("alt_baslik", alt, 11, YAZI2, ek='android:layout_marginTop="1dp"')],
                "wrap_content", ek=f'{AGIRLIK} android:layout_marginStart="8dp"'),
            resim("ok", "wi_asagi", "18dp", "18dp", YAZI2, 'android:layout_marginStart="2dp"'),
            yazi("hap", "", 11, "#FAC775", ek='android:paddingStart="8dp" android:paddingEnd="8dp" android:paddingTop="3dp" '
                 'android:paddingBottom="3dp" android:layout_marginStart="4dp" android:background="@drawable/widget_hap" '
                 'android:visibility="gone"'),
        ], "0dp", "wrap_content", "sec", f"{AGIRLIK} {ORTA}"),
        kare("sol", "wi_sol", 'android:layout_marginStart="6dp" android:visibility="gone"'),
        kare("sag", "wi_sag", 'android:layout_marginStart="6dp" android:visibility="gone"'),
        kare("bir", "wi_dur", 'android:layout_marginStart="6dp" android:visibility="gone"'),
        kare("iki", "wi_ac", 'android:layout_marginStart="6dp"'),
        kare("ayar", "wi_ayar", 'android:layout_marginStart="6dp" android:visibility="gone"'),
    ], y="wrap_content", ek=f'{ORTA} android:minHeight="38dp"')


def akis_satir(canli=False, simge="wi_metin", metin="", ek=""):
    if canli:
        ilk = ('<ProgressBar android:layout_width="14dp" android:layout_height="match_parent" '
               'style="?android:attr/progressBarStyleSmall" android:id="@+id/donen" android:indeterminate="true" '
               f'android:indeterminateTint="{VURGU}" android:indeterminateTintMode="src_in"/>')
    else:
        ilk = resim("satir_nokta", simge, "14dp", "match_parent", YAZI2)
    # Simge yüksekliğini ilk yazı satırından alır: küçük yazıda o da küçülür, satır aralığını açmaz.
    return kap("horizontal", [
        cerceve([ilk], "wrap_content", "match_parent", "simge_yer"),
        yazi("satir_ad", metin, 13, g="0dp", ek=f'{AGIRLIK} android:layout_marginStart="7dp"'),
        yazi("satir_durum", ek, 11, YAZI2, ek='android:layout_marginStart="8dp" android:layout_marginTop="1dp"'),
    ], id_="satir", ek='android:paddingTop="3dp" android:paddingBottom="3dp"')


def akis_sohbet():
    """Listedeki sohbet; geniş görünümde seçili olan zeminlidir."""
    return cerceve([
        zemin("secili", "0.16"),
        kap("horizontal", [
            resim("satir_nokta", "widget_nokta", "9dp", "9dp", "#D97757"),
            kap("vertical", [yazi("satir_ad", "", 13, g="match_parent"),
                             yazi("satir_alt", "", 11, YAZI2, "match_parent", 'android:layout_marginTop="1dp"')],
                "0dp", ek=f'{AGIRLIK} android:layout_marginStart="9dp"'),
            yazi("satir_durum", "", 11, YAZI2, ek='android:layout_marginStart="8dp"'),
        ], y="match_parent", ek=f'{ORTA} android:paddingStart="8dp" android:paddingEnd="8dp"'),
    ], y="0dp", id_="satir", ek=AGIRLIK)


def hap_dugme(id_="hizli", metin="", ek=""):
    # İkinci zemin dolu düğme içindir. Görünmezken de gerekli: FrameLayout eni yazıya göreyken zemini
    # ancak birden çok match_parent çocuk varsa yazının enine getirir.
    return cerceve([zemin(f"{id_}_zemin", "0.12"),
                    resim(f"{id_}_dolu", "widget_yuvarlak", "match_parent", "match_parent", VURGU, 'android:scaleType="fitXY" android:visibility="invisible"'),
                    yazi(f"{id_}_yazi", metin, 12, ek='android:layout_gravity="center" android:paddingStart="12dp" '
                         'android:paddingEnd="12dp"')], "wrap_content", "match_parent", id_, ek)


def akis_yaz(metin=""):
    """"Komut yaz": widget'a yazılamaz, dokununca yazma penceresi açılır."""
    return kap("horizontal", [
        cerceve([zemin("yaz_zemin", "0.12"),
                 kap("horizontal", [resim("yaz_simge", "wi_kalem", "15dp", "15dp", YAZI2),
                                    yazi("yaz_yazi", metin, 13, YAZI2, "0dp", f'{AGIRLIK} android:layout_marginStart="7dp"')],
                     y="match_parent", ek=f'{ORTA} android:paddingStart="12dp" android:paddingEnd="8dp"')],
                "0dp", "match_parent", "yaz", AGIRLIK),
        kare("mik", "wi_mikrofon", 'android:layout_marginStart="6dp"'),
        hap_dugme("hizli", "", 'android:layout_marginStart="6dp" android:visibility="gone"'),
    ], y="38dp", ek='android:layout_marginTop="8dp"')


def akis_iki():
    """Geniş ekran: solda sohbetler, sağda akış."""
    yan = lambda id_, agirlik: kap("vertical", [], "0dp", "match_parent", id_, f'android:layout_weight="{agirlik}"')
    return cerceve([
        resim("arka", "widget_arka_20", "match_parent", "match_parent", "#14141C", 'android:scaleType="fitXY"'),
        kap("horizontal", [
            yan("yan", 32),
            cerceve([resim("cizgi", "widget_cubuk_zemin", "1dp", "match_parent", "#FFFFFF",
                           'android:layout_gravity="center" android:scaleType="fitXY" android:alpha="0.18"')], "21dp", "match_parent"),
            yan("govde", 68)],
            y="match_parent", ek='android:padding="14dp"'),
    ], y="match_parent", id_="kok")


def yaz(ad, xml):
    i = xml.index(" ", xml.index("<"))
    (RES / f"layout/{ad}.xml").write_text(UST + f"{xml[:i]} {NS}{xml[i:]}\n", encoding="utf-8")


BOSLUK = cerceve([], "1dp", "0dp", ek=AGIRLIK)
SATIR_KABI = lambda ic, y: kap("horizontal", ic, y=y, id_="parcalar", ek='android:layout_marginTop="8dp"')
parcalar = {
    "w_dikey": govde(("govde", []), "vertical"),
    "w_yatay": govde(("govde", []), "horizontal"),
    "w_baslik": baslik(""),
    "w_ozet": ozet(),
    "w_serit_ozet": serit_ozet(),
    "w_onay": onay(),
    "w_liste": kap("vertical", [], id_="parcalar", ek='android:layout_marginTop="5dp"'),
    "w_satir": satir("", ""),
    "w_satir_iki": satir("", "", iki=True),
    "w_not": yazi("not", "", 12, YAZI2, "match_parent", 'android:paddingTop="10dp"').replace('maxLines="1"', 'maxLines="2"'),
    "w_kota": cubuk("", ""),
    "w_halkalar": kap("horizontal", [], y="92dp", id_="parcalar", ek='android:layout_marginTop="8dp"'),
    "w_halkalar_dolu": kap("horizontal", [], y="0dp", id_="parcalar", ek=f'{AGIRLIK} android:layout_marginTop="4dp"'),
    "w_halka": halka(ad="", metin=""),
    "w_halka_serit": kap("horizontal", [], g="0dp", y="match_parent", id_="parcalar", ek=f"{AGIRLIK} {ORTA}"),
    "w_kota_serit": kap("horizontal", [
        resim("halka", "widget_halka_ornek", "30dp", "30dp"),
        kap("vertical", [yazi("halka_ad", "", 11, YAZI2), yazi("halka_yuzde", "", 13, ek='android:textStyle="bold"')],
            "wrap_content", ek='android:layout_marginStart="7dp"')], "0dp", "match_parent", "halka_kap", f"{AGIRLIK} {ORTA}"),
    "w_dugmeler": SATIR_KABI([], "38dp"),
    "w_dugmeler_dolu": kap("horizontal", [], y="0dp", id_="parcalar", ek=AGIRLIK),
    "w_dugmeler_tam": kap("horizontal", [], y="match_parent", id_="parcalar"),
    "w_dugmeler_serit": kap("horizontal", [], "wrap_content", "match_parent", "parcalar"),
    "w_dugme": dugme(), "w_dugme_ilk": dugme(ilk=True),
    "w_dugme_buyuk": dugme(buyuk=True), "w_dugme_buyuk_ilk": dugme(buyuk=True, ilk=True),
    "w_dugme_kucuk": dugme(metin=None, kucuk=True),
    "w_bosluk": BOSLUK,
    "w_akis_iki": akis_iki(),
    "w_akis_ust": akis_ust(),
    "w_akis_satirlar": kap("vertical", [], y="0dp", id_="parcalar", ek=f'{AGIRLIK} android:gravity="bottom" android:layout_marginTop="6dp"'),
    "w_akis_sohbetler": kap("vertical", [], y="0dp", id_="parcalar", ek=f'{AGIRLIK} android:layout_marginTop="4dp"'),
    "w_akis_satir": akis_satir(), "w_akis_satir_canli": akis_satir(True),
    "w_akis_sohbet": akis_sohbet(),
    "w_akis_yaz": akis_yaz(),
    "w_akis_haplar": SATIR_KABI([], "36dp"),
    "w_hap_ilk": hap_dugme(), "w_hap": hap_dugme(ek='android:layout_marginStart="6dp"'),
    "onizleme_kucuk": govde(("govde", [baslik(""), ozet(), BOSLUK, SATIR_KABI(
        [dugme("wi_mikrofon", None, ilk=True), dugme("wi_ekle", None)], "38dp")]), "vertical"),
    "onizleme_buyuk": govde(("govde", [
        baslik(""), satir("Claude · Atölye", "@string/widget_calisiyor"), satir("Codex · Web", "10:24", "#10A37F"),
        satir("Gemini · API", "09:12", "#8E75F0"), BOSLUK, cubuk(doluluk=62), cubuk("Codex", "%31", "#10A37F", 31),
        SATIR_KABI([dugme("wi_mikrofon", "@string/widget_konus", ilk=True), dugme("wi_ekle", "@string/widget_yeni"),
                    dugme("wi_ara", "@string/widget_ara")], "38dp")]), "vertical"),
    "onizleme_kota": govde(("govde", [kap("horizontal", [halka(), halka("widget_halka_ornek2", "Codex", "31")],
                                          y="match_parent")]), "vertical"),
    "onizleme_dugme": govde(("govde", [kap("horizontal", [
        dugme("wi_mikrofon", "@string/widget_konus", True, True), dugme("wi_ekle", "@string/widget_yeni", True),
        dugme("wi_masaustu", "@string/widget_masaustu", True), dugme("wi_terminal", "Terminal", True)],
        y="match_parent")]), "vertical"),
    "onizleme_akis": govde(("govde", [
        akis_ust("Atölye", "@string/widget_calisiyor"), BOSLUK,
        akis_satir(simge="wi_kalem", metin="main.dart", ek="+61 −12"), akis_satir(simge="wi_terminal", metin="flutter test"),
        akis_yaz("@string/widget_komut_yaz")]), "vertical"),
}
for ad, xml in parcalar.items():
    # Örnek görünümler koddan doldurulmaz; aynı parça yinelendiği için kimlikleri de olmaz (lint: DuplicateIds).
    yaz(ad, re.sub(r'android:id="[^"]*" ', "", xml) if ad.startswith("onizleme_") else xml)

for ad, yol in SIMGELER.items():
    (RES / f"drawable/{ad}.xml").write_text(
        f'<?xml version="1.0" encoding="utf-8"?>\n<vector {NS}\n    android:width="24dp" android:height="24dp" '
        f'android:viewportWidth="24" android:viewportHeight="24">\n    <path android:fillColor="#FFFFFFFF" '
        f'android:fillType="evenOdd" android:pathData="{yol}"/>\n</vector>\n', encoding="utf-8")
sekil = lambda yaricap: (f'<shape {NS} android:shape="rectangle">\n    <solid android:color="#FFFFFFFF"/>\n'
                         f'    <corners android:radius="{yaricap}dp"/>\n</shape>\n')
(RES / "drawable/widget_hap.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n' + sekil(9).replace("#FFFFFFFF", "#38EF9F27"), encoding="utf-8")
for ad, r in (("widget_yuvarlak", 12), ("widget_cubuk_zemin", 3)):
    (RES / f"drawable/{ad}.xml").write_text('<?xml version="1.0" encoding="utf-8"?>\n' + sekil(r), encoding="utf-8")
(RES / "drawable/widget_cubuk_dolu.xml").write_text(
    f'<?xml version="1.0" encoding="utf-8"?>\n<!-- Doluluk: setImageLevel (0-10000). -->\n<clip {NS} '
    'android:clipOrientation="horizontal" android:gravity="start"\n    android:drawable="@drawable/widget_cubuk_zemin"/>\n',
    encoding="utf-8")
for ad, renk, yay in (("widget_halka_ornek", "#FFD97757", "M20,4 A16,16 0 1 1 9,31.6"),
                      ("widget_halka_ornek2", "#FF10A37F", "M20,4 A16,16 0 0 1 34.5,26.8")):
    (RES / f"drawable/{ad}.xml").write_text(
        f'<?xml version="1.0" encoding="utf-8"?>\n<vector {NS}\n    android:width="56dp" android:height="56dp" '
        'android:viewportWidth="40" android:viewportHeight="40">\n    <path android:strokeColor="#40888780" '
        'android:strokeWidth="4" android:pathData="M20,4 A16,16 0 1 1 19.99,4 Z"/>\n    <path '
        f'android:strokeColor="{renk}" android:strokeWidth="4" android:strokeLineCap="round" android:pathData="{yay}"/>\n'
        '</vector>\n', encoding="utf-8")
for eski in ("widget_kucuk", "widget_serit", "widget_buyuk"):
    (RES / f"layout/{eski}.xml").unlink(missing_ok=True)
print(len(parcalar), "yerleşim")
