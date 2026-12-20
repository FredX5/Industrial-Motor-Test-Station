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

BOLUCU_ORANI = (10.0 + 2.2) / 2.2  # 5.545x (10k + 2.2k)

port = None
tampon = bytearray()

hazir = False
calisiyor = False
kilit = False
yon = "İleri"
aktif_pwm = 0
son_hiz_komutu = None

son_veri = 0
baslangic = 0

# Otomatik yeniden baglanma
oto_baglan = False
son_port = None
son_deneme = 0
DENEME_ARALIGI = 2.0

kayit_dosyasi = None
yazici = None

zamanlar = deque(maxlen=200)
sicakliklar = deque(maxlen=200)
voltajlar = deque(maxlen=200)


# ==========================================
# SERI PORT TARAMA
# ==========================================

def port_tara():
    if port is not None:
        return

    liste = [p.device for p in serial.tools.list_ports.comports()]
    port_sec["values"] = liste

    if liste:
        port_sec.current(0)
        baglanti_label.config(text="COM port bulundu", fg=MAVI)
    else:
        port_sec.set("")
        baglanti_label.config(text="Cihaz bulunamadı", fg=TURUNCU)


# ==========================================
# KOMUT GONDERME (PIC ASCII PROTOKOLU)
# ==========================================

def gonder(komut_char):
    if port is None:
        return False

    try:
        port.write(komut_char.encode("ascii"))
        return True
    except (OSError, serial.SerialException):
        baglanti_kes()
        return False


def hiz_kademesi_bul(yuzde):
    if yuzde <= 0:
        return None, 0
    elif yuzde <= 55:
        return "3", 40
    elif yuzde <= 85:
        return "4", 70
    else:
        return "5", 98


# ==========================================
# BAGLANTI
# ==========================================

def baglan(port_adi=None):
    global port, hazir, son_veri, baslangic
    global calisiyor, kilit, yon, aktif_pwm, son_hiz_komutu
    global oto_baglan, son_port

    if port is not None:
        return

    if port_adi is None:
        port_adi = port_sec.get()

    if not port_adi:
        baglanti_label.config(text="Önce COM port seçin", fg=TURUNCU)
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
        voltajlar.clear()

        hazir = False
        calisiyor = False
        kilit = False
        yon = "İleri"
        aktif_pwm = 0
        son_hiz_komutu = None

        hiz.set(0)
        son_veri = time.monotonic()
        baslangic = son_veri

        port_sec.config(state="disabled")
        baglanti_label.config(text="PIC verisi bekleniyor...", fg=TURUNCU)

        gonder("0")

        oto_baglan = True
        son_port = port_adi

    except (OSError, serial.SerialException) as hata:
        baglanti_kes()
        baglanti_label.config(text=f"Bağlantı hatası: {hata}", fg=KIRMIZI)


def baglanti_kes(manuel=False):
    global port, hazir, calisiyor, kilit, aktif_pwm, son_hiz_komutu
    global oto_baglan

    if manuel:
        oto_baglan = False

    if port is not None:
        try:
            port.write(b"0")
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
    aktif_pwm = 0
    son_hiz_komutu = None

    tampon.clear()
    hiz.set(0)
    kayit_durdur()

    port_sec.config(state="readonly")
    baglanti_label.config(
        text="Bağlantı koptu, yeniden bağlanılıyor..." if oto_baglan else "BAĞLANTI YOK",
        fg=KIRMIZI
    )
    durum_label.config(text="MOTOR DURUMU BİLİNMİYOR", fg=GRI)
    sicaklik_label.config(text="---")
    voltaj_label.config(text="---")
    pwm_label.config(text="---")
    pot_label.config(text="---")
    ham_label.config(text="Ham Veri: ---")

    zamanlar.clear()
    sicakliklar.clear()
    voltajlar.clear()


# ==========================================
# MOTOR KONTROL
# ==========================================

def baslat():
    global calisiyor, aktif_pwm, son_hiz_komutu

    if not hazir or calisiyor or kilit:
        return

    cmd, pwm_yuzde = hiz_kademesi_bul(hiz.get())
    if cmd is None:
        return

    if gonder(cmd):
        yon_cmd = "1" if yon == "İleri" else "2"
        if gonder(yon_cmd):
            calisiyor = True
            aktif_pwm = pwm_yuzde
            son_hiz_komutu = cmd
            pwm_label.config(text=f"%{aktif_pwm}")


def durdur():
    global calisiyor, aktif_pwm, son_hiz_komutu

    hiz.set(0)
    calisiyor = False
    aktif_pwm = 0
    son_hiz_komutu = None
    gonder("0")
    pwm_label.config(text="%0")


def yon_degistir():
    global yon

    if not hazir or calisiyor or kilit:
        return

    yon = "Geri" if yon == "İleri" else "İleri"
    yon_label.config(text=f"Seçilen yön: {yon}")


def acil_stop():
    global calisiyor, aktif_pwm, son_hiz_komutu

    hiz.set(0)
    calisiyor = False
    aktif_pwm = 0
    son_hiz_komutu = None
    gonder("0")
    pwm_label.config(text="%0")


def sifirla():
    global calisiyor, aktif_pwm, son_hiz_komutu

    hiz.set(0)
    calisiyor = False
    aktif_pwm = 0
    son_hiz_komutu = None
    if hazir:
        gonder("R")
        pwm_label.config(text="%0")


# ==========================================
# CSV VERI KAYDI
# ==========================================

def kayit_baslat():
    global kayit_dosyasi, yazici

    if not hazir or kayit_dosyasi is not None:
        return

    isim = datetime.now().strftime("Motor_Test_%Y%m%d_%H%M%S_%f.csv")

    try:
        kayit_dosyasi = open(isim, "x", newline="", encoding="utf-8-sig")
        yazici = csv.writer(kayit_dosyasi, delimiter=";")
        yazici.writerow([
            "Tarih",
            "Sicaklik_C",
            "Voltaj_V",
            "PWM_Yuzde",
            "Pot_Yuzde",
            "Calisiyor",
            "Yon",
            "Kilit",
            "Durum_Kodu"
        ])
        kayit_label.config(text="● KAYIT AKTİF", fg=YESIL)
    except OSError:
        kayit_durdur()
        kayit_label.config(text="Dosya açılamadı", fg=KIRMIZI)


def kayit_durdur():
    global kayit_dosyasi, yazici

    if kayit_dosyasi is not None:
        try:
            kayit_dosyasi.close()
        except OSError:
            pass

    kayit_dosyasi = None
    yazici = None
    kayit_label.config(text="Kayıt kapalı", fg=GRI)


# ==========================================
# PIC VERI PAKETI ISLEME (P=XX,V=XXXX,S=X)
# ==========================================

def satir_isle(satir):
    global hazir, calisiyor, kilit, son_veri, aktif_pwm, son_hiz_komutu

    if not satir.startswith("P="):
        return

    try:
        parcalar = dict(p.split("=") for p in satir.split(","))
        pot_ham = int(parcalar["P"], 16)
        ads_ham = int(parcalar["V"], 16)
        durum = int(parcalar["S"], 16)
    except Exception:
        return

    pot_yuzde = (pot_ham / 255.0) * 100.0
    sicaklik = 20.0 + (pot_ham / 255.0) * 80.0

    acil_kilit = bool(durum & 0x01)
    i2c_hata = bool(durum & 0x04)

    if i2c_hata:
        voltaj = float("nan")
    else:
        if ads_ham >= 32768:
            ads_ham -= 65536
        a0_v = (ads_ham / 32768.0) * 4.096
        voltaj = a0_v * BOLUCU_ORANI

    kilit = acil_kilit
    if kilit:
        calisiyor = False
        aktif_pwm = 0
        son_hiz_komutu = None

    hazir = True
    son_veri = time.monotonic()

    baglanti_label.config(text=f"● PIC16F877 BAĞLI | {port.port}", fg=YESIL)

    sicaklik_label.config(
        text=f"{sicaklik:.1f} °C",
        fg=KIRMIZI if sicaklik >= 60 else TURUNCU
    )

    if i2c_hata:
        voltaj_label.config(text="I2C HATA", fg=KIRMIZI)
    else:
        voltaj_label.config(text=f"{voltaj:.2f} V", fg=MAVI)

    pwm_label.config(text=f"%{aktif_pwm}")
    pot_label.config(text=f"%{pot_yuzde:.1f}")

    if acil_kilit:
        mesaj, renk = "ACİL STOP KİLİTLİ! (Sıfırla'ya basın)", KIRMIZI
    elif i2c_hata:
        mesaj, renk = "ADS1115 I2C BAĞLANTI HATASI", KIRMIZI
    elif sicaklik >= 60:
        mesaj, renk = "UYARI: YÜKSEK SICAKLIK", TURUNCU
    elif calisiyor:
        mesaj, renk = f"MOTOR ÇALIŞIYOR ({yon})", YESIL
    else:
        mesaj, renk = "MOTOR DURDU (Hazır)", MAVI

    durum_label.config(text=mesaj, fg=renk)
    yon_label.config(text=f"Seçilen yön: {yon}")
    ham_label.config(text=f"Ham Veri: {satir}")

    zamanlar.append(son_veri - baslangic)
    sicakliklar.append(sicaklik)
    voltajlar.append(voltaj)

    if yazici is not None:
        try:
            yazici.writerow([
                datetime.now().isoformat(timespec="milliseconds"),
                round(sicaklik, 2),
                "" if i2c_hata else round(voltaj, 2),
                aktif_pwm,
                round(pot_yuzde, 2),
                int(calisiyor),
                yon,
                int(kilit),
                durum
            ])
            kayit_dosyasi.flush()
        except OSError:
            kayit_durdur()
            kayit_label.config(text="Kayıt hatası", fg=KIRMIZI)


# ==========================================
# UART OKUMA
# ==========================================

def veri_oku():
    if port is None:
        return

    try:
        gelen = port.read(512)
        if gelen:
            tampon.extend(gelen)

        while b"\n" in tampon:
            idx = tampon.index(b"\n")
            satir = tampon[:idx].decode("ascii", errors="ignore").strip()
            del tampon[:idx + 1]
            if satir:
                satir_isle(satir)

        gecen = time.monotonic() - son_veri
        if gecen > (2.5 if hazir else 4.0):
            baglanti_kes()
            baglanti_label.config(text="PIC VERİSİ KESİLDİ", fg=KIRMIZI)

    except (OSError, serial.SerialException):
        baglanti_kes()


# ==========================================
# ANA GUNCELLEME
# ==========================================

def yeniden_baglan():
    mevcut = [p.device for p in serial.tools.list_ports.comports()]
    if son_port in mevcut:
        baglanti_label.config(text=f"{son_port} bulundu, yeniden bağlanılıyor...", fg=TURUNCU)
        baglan(son_port)
    else:
        baglanti_label.config(text=f"{son_port} bekleniyor... Kabloyu kontrol edin", fg=TURUNCU)


def guncelle():
    global son_deneme, calisiyor, aktif_pwm, son_hiz_komutu

    simdi = time.monotonic()

    if port is None and oto_baglan and simdi - son_deneme >= DENEME_ARALIGI:
        son_deneme = simdi
        yeniden_baglan()

    if port is not None:
        veri_oku()

        # Motor calisirken slider degistirilirse PIC hiz kademesini aninda guncelle
        if hazir and calisiyor and not kilit:
            cmd, pwm_yuzde = hiz_kademesi_bul(hiz.get())
            if cmd is None:
                durdur()
            elif cmd != son_hiz_komutu:
                if gonder(cmd):
                    son_hiz_komutu = cmd
                    aktif_pwm = pwm_yuzde
                    pwm_label.config(text=f"%{aktif_pwm}")

    izin = hazir and not kilit and not calisiyor
    baslat_buton.config(state="normal" if izin and hiz.get() > 0 else "disabled")
    yon_buton.config(state="normal" if izin else "disabled")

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
    text="PIC16F877   |   UART 9600   |   ADS1115 VOLTAJ & PWM KONTROL",
    font=("Segoe UI", 10),
    fg=GRI,
    bg=ARKA
).pack()

ust = tk.Frame(root, bg=ARKA)
ust.pack(pady=10)

port_sec = ttk.Combobox(ust, width=12, state="readonly")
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
    b.grid(row=0, column=sutun, padx=5)
    return b


buton(ust, "TARA", "#475569", port_tara, 1)
buton(ust, "BAĞLAN", "#2563eb", baglan, 2)
buton(ust, "BAĞLANTIYI KES", "#475569", lambda: baglanti_kes(manuel=True), 3)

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
    kutu = tk.Frame(kartlar, bg=PANEL, padx=12, pady=10)
    kutu.grid(row=0, column=sutun, padx=6)
    tk.Label(kutu, text=baslik, font=("Segoe UI", 10), fg=GRI, bg=PANEL).pack()
    deger = tk.Label(kutu, text="---", font=("Segoe UI", 18, "bold"), fg=renk, bg=PANEL, width=10)
    deger.pack()
    return deger


sicaklik_label = kart("SICAKLIK", TURUNCU, 0)
voltaj_label = kart("BESLEME VOLTAJI", MAVI, 1)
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
    label="Motor hız komutu (%40 / %70 / %98 kademeli)",
    bg=ARKA,
    fg=BEYAZ,
    troughcolor="#334155",
    highlightthickness=0,
    activebackground=MAVI
)
hiz.set(0)
hiz.pack(pady=3)

yon_label = tk.Label(root, text="Seçilen yön: İleri", font=("Segoe UI", 11), bg=ARKA, fg=BEYAZ)
yon_label.pack()

kontrol = tk.Frame(root, bg=ARKA)
kontrol.pack(pady=7)

baslat_buton = buton(kontrol, "BAŞLAT", "#16a34a", baslat, 0)
buton(kontrol, "DURDUR", "#475569", durdur, 1)
yon_buton = buton(kontrol, "YÖN DEĞİŞTİR", "#2563eb", yon_degistir, 2)
buton(kontrol, "SIFIRLA (R)", "#7c3aed", sifirla, 3)
buton(kontrol, "ACİL STOP", "#dc2626", acil_stop, 4)

ham_label = tk.Label(root, text="Ham Veri: ---", font=("Consolas", 10), bg=ARKA, fg=GRI)
ham_label.pack()


# ==========================================
# CSV KONTROL PANELI
# ==========================================

kayit_panel = tk.Frame(root, bg=ARKA)
kayit_panel.pack(side="bottom", pady=8)

buton(kayit_panel, "KAYDI BAŞLAT", "#0f766e", kayit_baslat, 0)
buton(kayit_panel, "KAYDI DURDUR", "#475569", kayit_durdur, 1)

kayit_label = tk.Label(kayit_panel, text="Kayıt kapalı", font=("Segoe UI", 10), bg=ARKA, fg=GRI)
kayit_label.grid(row=0, column=2, padx=15)


# ==========================================
# CANLI GRAFIKLER
# ==========================================

fig = Figure(figsize=(10, 2.6), dpi=90, facecolor=ARKA)

grafik1 = fig.add_subplot(121)
grafik2 = fig.add_subplot(122)

for grafik in (grafik1, grafik2):
    grafik.set_facecolor(PANEL)
    grafik.tick_params(colors=GRI, labelsize=8)
    grafik.grid(True, color="#334155", alpha=0.7)
    grafik.set_xlabel("Zaman (s)", color=GRI)
    for kenar in grafik.spines.values():
        kenar.set_color("#334155")

grafik1.set_title("Motor Sıcaklığı (°C)", color=TURUNCU)
grafik2.set_title("Besleme Voltajı (V)", color=MAVI)

grafik1.set_ylim(0, 100)
grafik2.set_ylim(0, 20)

grafik1.set_xlim(0, 20)
grafik2.set_xlim(0, 20)

grafik1.axhline(60, color=KIRMIZI, linestyle="--", linewidth=1)

cizgi1, = grafik1.plot([], [], color=TURUNCU, linewidth=2)
cizgi2, = grafik2.plot([], [], color=MAVI, linewidth=2)

fig.subplots_adjust(left=0.07, right=0.97, bottom=0.23, top=0.82, wspace=0.25)

canvas = FigureCanvasTkAgg(fig, master=root)
canvas.get_tk_widget().pack(fill="both", expand=True, padx=15)


def grafik_guncelle():
    cizgi1.set_data(list(zamanlar), list(sicakliklar))
    cizgi2.set_data(list(zamanlar), list(voltajlar))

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


root.protocol("WM_DELETE_WINDOW", kapat)

port_tara()
guncelle()
grafik_guncelle()

root.mainloop()
