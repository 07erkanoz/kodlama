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
    "wi_kota": "M5,9.2h3V19H5zM10.6,5h2.8v14h-2.8zM16.2,13H19v6h-2.8z",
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
    ], y="match_parent", id_="kok")


def baslik(alt="· 2"):
    return kap("horizontal", [
        resim("simge", "ic_bildirim", "16dp", "16dp", VURGU),
        yazi("ad", "Atölye", 14, ek='android:layout_marginStart="6dp" android:textStyle="bold"'),
        yazi("alt_baslik", alt, 11, YAZI2, "0dp", f'{AGIRLIK} android:layout_marginStart="6dp"'),
        resim("nokta", "widget_nokta", "8dp", "8dp", "#5DCAA5"),
        cerceve([resim("yenile_simge", "wi_yenile", "16dp", "16dp", YAZI2, 'android:layout_gravity="center_vertical|end"')],
                "32dp", "match_parent", "yenile"),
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
