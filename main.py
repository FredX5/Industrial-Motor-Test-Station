import tkinter as tk
from tkinter import ttk
import serial
import serial.tools.list_ports
import time
import csv
from datetime import datetime
from collections import deque

from matplotlib.figure import Figure
from matplotlib.backends.backend_tkagg import FigureCanvasTkAgg


# ==========================================
# MOTOR TEST ISTASYONU - PIC16F877
# ==========================================

root = tk.Tk()
root.title("Endüstriyel Motor Test İstasyonu")
root.geometry("1100x820")
root.minsize(850, 700)
root.configure(bg="#0f172a")

ARKA = "#0f172a"
PANEL = "#1e293b"
BEYAZ = "#f8fafc"
GRI = "#94a3b8"
MAVI = "#38bdf8"
YESIL = "#22c55e"
KIRMIZI = "#ef4444"
TURUNCU = "#fb923c"

port = None
tampon = bytearray()

hazir = False
calisiyor = False
kilit = False
yon_kilidi = False
yon = "İleri"

son_veri = 0
son_komut = 0
baslangic = 0

# Otomatik yeniden baglanma
oto_baglan = False      # Kullanici baglanti istedi mi?
son_port = None         # En son baglanilan COM port
son_deneme = 0          # Son yeniden baglanma denemesi zamani
DENEME_ARALIGI = 2.0    # Kac saniyede bir denensin

kayit_dosyasi = None
yazici = None

zamanlar = deque(maxlen=200)
sicakliklar = deque(maxlen=200)
ivmeler = deque(maxlen=200)


# ==========================================
# SERI PORT TARAMA
# ==========================================

def port_tara():

    if port is not None:
        return

    liste = [
        p.device
        for p in serial.tools.list_ports.comports()
    ]

    port_sec["values"] = liste

    if liste:
        port_sec.current(0)

        baglanti_label.config(
            text="COM port bulundu",
            fg=MAVI
        )

    else:
        port_sec.set("")

        baglanti_label.config(
            text="Cihaz bulunamadı",
            fg=TURUNCU
        )


# ==========================================
# KOMUT GONDERME
# ==========================================

def gonder(komut, deger=0):

    if port is None:
        return False

    try:
        paket = bytes([
            komut,
            deger,
            komut ^ deger
        ])

        port.write(paket)
        return True

    except (OSError, serial.SerialException):
        baglanti_kes()
        return False


# ==========================================
# BAGLANTI
# ==========================================

def baglan(port_adi=None):

    global port, hazir, son_veri
    global baslangic, calisiyor, kilit
    global yon_kilidi, yon
    global oto_baglan, son_port

    if port is not None:
        return

    if port_adi is None:
        port_adi = port_sec.get()

    if not port_adi:

        baglanti_label.config(
            text="Önce COM port seçin",
            fg=TURUNCU
        )
        return

    try:

        port = serial.Serial(
            port=port_adi,
            baudrate=9600,
            bytesize=8,
            parity="N",
            stopbits=1,
            timeout=0,
            write_timeout=0.2
        )

        port.reset_input_buffer()

        tampon.clear()
        zamanlar.clear()
        sicakliklar.clear()
        ivmeler.clear()

        hazir = False
        calisiyor = False
        kilit = False
        yon_kilidi = False
        yon = "İleri"

        hiz.set(0)

        son_veri = time.monotonic()
        baslangic = son_veri

        port_sec.config(state="disabled")

        baglanti_label.config(
            text="PIC verisi bekleniyor...",
            fg=TURUNCU
        )

        gonder(0xA0)

        oto_baglan = True
        son_port = port_adi

    except (OSError, serial.SerialException) as hata:

        baglanti_kes()

        baglanti_label.config(
            text=f"Bağlantı hatası: {hata}",
            fg=KIRMIZI
        )


def baglanti_kes(manuel=False):

    global port, hazir, calisiyor
    global kilit, yon_kilidi
    global oto_baglan

    if manuel:
        oto_baglan = False

    if port is not None:

        try:
            port.write(bytes([0xA0, 0, 0xA0]))
        except OSError:
            pass

        try:
            port.close()
        except OSError:
            pass

    port = None

    hazir = False
    calisiyor = False
    kilit = False
    yon_kilidi = False

    tampon.clear()
    hiz.set(0)

    kayit_durdur()

    port_sec.config(state="readonly")

    baglanti_label.config(
        text=(
            "Bağlantı koptu, yeniden bağlanılıyor..."
            if oto_baglan
            else "BAĞLANTI YOK"
        ),
        fg=KIRMIZI
    )

    durum_label.config(
        text="MOTOR DURUMU BİLİNMİYOR",
        fg=GRI
    )

    sicaklik_label.config(text="---")
    ivme_label.config(text="---")
    pwm_label.config(text="---")
    pot_label.config(text="---")

    gpio_label.config(
        text="Dijital girişler: ---"
    )

    zamanlar.clear()
    sicakliklar.clear()
    ivmeler.clear()


# ==========================================
# MOTOR KONTROL
# ==========================================

def baslat():

    if not hazir:
        return

    if calisiyor or kilit or yon_kilidi:
        return

    if hiz.get() == 0:
        return

    deger = round(hiz.get() * 255 / 100)

    if yon == "İleri":
        gonder(0xA1, deger)
    else:
        gonder(0xA2, deger)


def durdur():

    hiz.set(0)
    gonder(0xA0)


def yon_degistir():

    global yon

    if not hazir or calisiyor or kilit or yon_kilidi:
        return

    if yon == "İleri":
        yon = "Geri"
    else:
        yon = "İleri"

    yon_label.config(
        text=f"Seçilen yön: {yon}"
    )


def acil_stop():

    hiz.set(0)
    gonder(0xA4)


def sifirla():

    hiz.set(0)

    if hazir:
        gonder(0xA5)


# ==========================================
# CSV VERI KAYDI
# ==========================================

def kayit_baslat():

    global kayit_dosyasi, yazici

    if not hazir or kayit_dosyasi is not None:
        return

    isim = datetime.now().strftime(
        "Motor_Test_%Y%m%d_%H%M%S_%f.csv"
    )

    try:

        kayit_dosyasi = open(
            isim,
            "x",
            newline="",
            encoding="utf-8-sig"
        )

        yazici = csv.writer(
            kayit_dosyasi,
            delimiter=";"
        )

        yazici.writerow([
            "Tarih",
            "Sicaklik_C",
            "Ivme_X_g",
            "PWM_Yuzde",
            "Pot_Yuzde",
            "Calisiyor",
            "Yon",
            "Kilit",
            "Durum_Bayti"
        ])

        kayit_label.config(
            text="● KAYIT AKTİF",
            fg=YESIL
        )

    except OSError:

        kayit_durdur()

        kayit_label.config(
            text="Dosya açılamadı",
            fg=KIRMIZI
        )


def kayit_durdur():

    global kayit_dosyasi, yazici

    if kayit_dosyasi is not None:

        try:
            kayit_dosyasi.close()
        except OSError:
            pass

    kayit_dosyasi = None
    yazici = None

    kayit_label.config(
        text="Kayıt kapalı",
        fg=GRI
    )


# ==========================================
# PIC VERI PAKETI ISLEME
# ==========================================

def veri_isle(paket):

    global hazir, calisiyor, kilit
    global son_veri, yon, yon_kilidi

    durum = paket[1]

    sicaklik = paket[2] * 500 / 256
    pot = paket[3] * 100 / 255

    ham_ivme = paket[4]

    if ham_ivme >= 128:
        ham_ivme -= 256

    ivme = ham_ivme / 64
    pwm = paket[5] * 100 / 256

    calisiyor = bool(durum & 0x01)
    geri = bool(durum & 0x02)
    acil_kilit = bool(durum & 0x04)
    sensor_hata = bool(durum & 0x08)

    rb0 = bool(durum & 0x10)
    rb1 = bool(durum & 0x20)

    yon_kilidi = bool(durum & 0x40)

    kilit = acil_kilit or sensor_hata

    if calisiyor:
        yon = "Geri" if geri else "İleri"

    hazir = True
    son_veri = time.monotonic()

    baglanti_label.config(
        text=f"● PIC16F877 BAĞLI | {port.port}",
        fg=YESIL
    )

    sicaklik_label.config(
        text=f"{sicaklik:.1f} °C",
        fg=KIRMIZI if sicaklik >= 60 else TURUNCU
    )

    pwm_label.config(
        text=f"%{pwm:.1f}"
    )

    pot_label.config(
        text=f"%{pot:.1f}"
    )

    if sensor_hata:

        ivme_label.config(
            text="HATA",
            fg=KIRMIZI
        )

    else:

        ivme_label.config(
            text=f"{ivme:.3f} g",
            fg=MAVI
        )

    if rb0:

        mesaj = "ACİL STOP AKTİF"
        renk = KIRMIZI

    elif not rb1:

        mesaj = "FİZİKSEL STOP AKTİF"
        renk = KIRMIZI

    elif sensor_hata:

        mesaj = "MPU6050 BAĞLANTI HATASI"
        renk = KIRMIZI

    elif sicaklik >= 60:

        mesaj = "AŞIRI SICAKLIK"
        renk = KIRMIZI

    elif paket[2] == 0:

        mesaj = "SICAKLIK ÖLÇÜMÜNÜ KONTROL ET"
        renk = KIRMIZI

    elif acil_kilit:

        mesaj = "SİSTEM KİLİTLİ"
        renk = KIRMIZI

    elif yon_kilidi:

        mesaj = "YÖN DEĞİŞİMİ BEKLENİYOR"
        renk = TURUNCU

    elif calisiyor:

        mesaj = "MOTOR ÇALIŞIYOR"
        renk = YESIL

    else:

        mesaj = "MOTOR DURDU"
        renk = MAVI

    durum_label.config(
        text=mesaj,
        fg=renk
    )

    yon_label.config(
        text=f"Seçilen yön: {yon}"
    )

    gpio_label.config(
        text=(
            f"RB0: {int(rb0)}     "
            f"RB1: {int(rb1)}"
        )
    )

    zamanlar.append(
        son_veri - baslangic
    )

    sicakliklar.append(sicaklik)

    ivmeler.append(
        float("nan") if sensor_hata else ivme
    )

    if yazici is not None:

        try:

            yazici.writerow([
                datetime.now().isoformat(
                    timespec="milliseconds"
                ),
                round(sicaklik, 2),
                "" if sensor_hata else round(ivme, 4),
                round(pwm, 2),
                round(pot, 2),
                int(calisiyor),
                yon,
                int(kilit),
                durum
            ])

            kayit_dosyasi.flush()

        except OSError:

            kayit_durdur()

            kayit_label.config(
                text="Kayıt hatası",
                fg=KIRMIZI
            )


# ==========================================
# UART OKUMA
# ==========================================

def veri_oku():

    if port is None:
        return

    try:

        tampon.extend(port.read(512))

        while len(tampon) >= 7:

            if tampon[0] != 0x5A:

                del tampon[0]
                continue

            kontrol = 0

            for bayt in tampon[:7]:
                kontrol ^= bayt

            if kontrol != 0:

                del tampon[0]
                continue

            paket = bytes(tampon[:7])

            del tampon[:7]

            veri_isle(paket)

        gecen = time.monotonic() - son_veri

        if gecen > (0.8 if hazir else 3):

            baglanti_kes()

            baglanti_label.config(
                text="PIC VERİSİ KESİLDİ",
                fg=KIRMIZI
            )

    except (OSError, serial.SerialException):

        baglanti_kes()


# ==========================================
# ANA GUNCELLEME
# ==========================================

def yeniden_baglan():

    mevcut = [
        p.device
        for p in serial.tools.list_ports.comports()
    ]

    if son_port in mevcut:

        baglanti_label.config(
            text=f"{son_port} bulundu, yeniden bağlanılıyor...",
            fg=TURUNCU
        )

        baglan(son_port)

    else:

        baglanti_label.config(
            text=f"{son_port} bekleniyor... Kabloyu kontrol edin",
            fg=TURUNCU
        )


def guncelle():

    global son_komut, son_deneme

    simdi = time.monotonic()

    if (
        port is None
        and oto_baglan
        and simdi - son_deneme >= DENEME_ARALIGI
    ):
        son_deneme = simdi
        yeniden_baglan()

    if port is not None:

        veri_oku()

        simdi = time.monotonic()

        if hazir and simdi - son_komut >= 0.1:

            deger = round(
                hiz.get() * 255 / 100
            )

            gonder(0xA3, deger)

            son_komut = simdi

    izin = (
        hazir
        and not kilit
        and not calisiyor
        and not yon_kilidi
    )

    baslat_buton.config(
        state="normal"
        if izin and hiz.get() > 0
        else "disabled"
    )

    yon_buton.config(
        state="normal" if izin else "disabled"
    )

    root.after(25, guncelle)


# ==========================================
# ARAYUZ
# ==========================================

tk.Label(
    root,
    text="ENDÜSTRİYEL MOTOR TEST İSTASYONU",
    font=("Segoe UI", 21, "bold"),
    fg=BEYAZ,
    bg=ARKA
).pack(pady=(12, 3))

tk.Label(
    root,
    text="PIC16F877   |   UART 9600   |   MOTOR CONTROL",
    font=("Segoe UI", 10),
    fg=GRI,
    bg=ARKA
).pack()

ust = tk.Frame(root, bg=ARKA)
ust.pack(pady=10)

port_sec = ttk.Combobox(
    ust,
    width=12,
    state="readonly"
)

port_sec.grid(row=0, column=0, padx=8)


def buton(panel, yazi, renk, komut, sutun):

    b = tk.Button(
        panel,
        text=yazi,
        command=komut,
        bg=renk,
        fg="white",
        font=("Segoe UI", 10, "bold"),
        relief="flat",
        cursor="hand2",
        padx=16,
        pady=8
    )

    b.grid(
        row=0,
        column=sutun,
        padx=5
    )

    return b


buton(ust, "TARA", "#475569", port_tara, 1)
buton(ust, "BAĞLAN", "#2563eb", baglan, 2)
buton(
    ust,
    "BAĞLANTIYI KES",
    "#475569",
    lambda: baglanti_kes(manuel=True),
    3
)

baglanti_label = tk.Label(
    root,
    text="BAĞLANTI YOK",
    font=("Segoe UI", 11, "bold"),
    bg=ARKA,
    fg=KIRMIZI,
    wraplength=850
)
baglanti_label.pack()

durum_label = tk.Label(
    root,
    text="CİHAZ BEKLENİYOR",
    font=("Segoe UI", 17, "bold"),
    bg=ARKA,
    fg=GRI
)
durum_label.pack(pady=5)


# ==========================================
# SENSOR KARTLARI
# ==========================================

kartlar = tk.Frame(root, bg=ARKA)
kartlar.pack(pady=5)


def kart(baslik, renk, sutun):

    kutu = tk.Frame(
        kartlar,
        bg=PANEL,
        padx=12,
        pady=10
    )

    kutu.grid(
        row=0,
        column=sutun,
        padx=6
    )

    tk.Label(
        kutu,
        text=baslik,
        font=("Segoe UI", 10),
        fg=GRI,
        bg=PANEL
    ).pack()

    deger = tk.Label(
        kutu,
        text="---",
        font=("Segoe UI", 18, "bold"),
        fg=renk,
        bg=PANEL,
        width=10
    )

    deger.pack()

    return deger


sicaklik_label = kart("SICAKLIK", TURUNCU, 0)
ivme_label = kart("X İVMESİ", MAVI, 1)
pwm_label = kart("PWM ÇIKIŞI", YESIL, 2)
pot_label = kart("POTANSİYOMETRE", "#c084fc", 3)


# ==========================================
# MOTOR KONTROL PANELI
# ==========================================

hiz = tk.Scale(
    root,
    from_=0,
    to=100,
    orient="horizontal",
    length=600,
    label="Motor hız komutu (%)",
    bg=ARKA,
    fg=BEYAZ,
    troughcolor="#334155",
    highlightthickness=0,
    activebackground=MAVI
)

hiz.set(0)
hiz.pack(pady=3)

yon_label = tk.Label(
    root,
    text="Seçilen yön: İleri",
    font=("Segoe UI", 11),
    bg=ARKA,
    fg=BEYAZ
)
yon_label.pack()

kontrol = tk.Frame(root, bg=ARKA)
kontrol.pack(pady=7)

baslat_buton = buton(
    kontrol, "BAŞLAT", "#16a34a", baslat, 0
)

buton(
    kontrol, "DURDUR", "#475569", durdur, 1
)

yon_buton = buton(
    kontrol, "YÖN DEĞİŞTİR", "#2563eb", yon_degistir, 2
)

buton(
    kontrol, "SIFIRLA", "#7c3aed", sifirla, 3
)

buton(
    kontrol, "ACİL STOP", "#dc2626", acil_stop, 4
)

gpio_label = tk.Label(
    root,
    text="Dijital girişler: ---",
    font=("Segoe UI", 10),
    bg=ARKA,
    fg=GRI
)
gpio_label.pack()


# ==========================================
# CSV KONTROL PANELI
# ==========================================

kayit_panel = tk.Frame(root, bg=ARKA)
kayit_panel.pack(side="bottom", pady=8)

buton(
    kayit_panel,
    "KAYDI BAŞLAT",
    "#0f766e",
    kayit_baslat,
    0
)

buton(
    kayit_panel,
    "KAYDI DURDUR",
    "#475569",
    kayit_durdur,
    1
)

kayit_label = tk.Label(
    kayit_panel,
    text="Kayıt kapalı",
    font=("Segoe UI", 10),
    bg=ARKA,
    fg=GRI
)

kayit_label.grid(
    row=0,
    column=2,
    padx=15
)


# ==========================================
# CANLI GRAFIKLER
# ==========================================

fig = Figure(
    figsize=(10, 2.6),
    dpi=90,
    facecolor=ARKA
)

grafik1 = fig.add_subplot(121)
grafik2 = fig.add_subplot(122)

for grafik in (grafik1, grafik2):

    grafik.set_facecolor(PANEL)

    grafik.tick_params(
        colors=GRI,
        labelsize=8
    )

    grafik.grid(
        True,
        color="#334155",
        alpha=0.7
    )

    grafik.set_xlabel(
        "Zaman (s)",
        color=GRI
    )

    for kenar in grafik.spines.values():
        kenar.set_color("#334155")

grafik1.set_title(
    "Motor Sıcaklığı (°C)",
    color=TURUNCU
)

grafik2.set_title(
    "X Ekseni İvmesi (g)",
    color=MAVI
)

grafik1.set_ylim(0, 100)
grafik2.set_ylim(-2, 2)

grafik1.set_xlim(0, 20)
grafik2.set_xlim(0, 20)

grafik1.axhline(
    60,
    color=KIRMIZI,
    linestyle="--",
    linewidth=1
)

cizgi1, = grafik1.plot(
    [], [],
    color=TURUNCU,
    linewidth=2
)

cizgi2, = grafik2.plot(
    [], [],
    color=MAVI,
    linewidth=2
)

fig.subplots_adjust(
    left=0.07,
    right=0.97,
    bottom=0.23,
    top=0.82,
    wspace=0.25
)

canvas = FigureCanvasTkAgg(
    fig,
    master=root
)

canvas.get_tk_widget().pack(
    fill="both",
    expand=True,
    padx=15
)


def grafik_guncelle():

    cizgi1.set_data(
        list(zamanlar),
        list(sicakliklar)
    )

    cizgi2.set_data(
        list(zamanlar),
        list(ivmeler)
    )

    if zamanlar:

        son = max(20, zamanlar[-1])

        grafik1.set_xlim(son - 20, son)
        grafik2.set_xlim(son - 20, son)

    else:

        grafik1.set_xlim(0, 20)
        grafik2.set_xlim(0, 20)

    canvas.draw_idle()

    root.after(250, grafik_guncelle)


# ==========================================
# PROGRAM KAPATMA
# ==========================================

def kapat():

    baglanti_kes(manuel=True)
    root.destroy()


root.protocol(
    "WM_DELETE_WINDOW",
    kapat
)

port_tara()
guncelle()
grafik_guncelle()

root.mainloop()