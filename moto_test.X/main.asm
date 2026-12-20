; ==============================================================================
; ENDÜSTRİYEL DC MOTOR TEST VE TELEMETRİ İSTASYONU - PIC16F877 (PURE ASSEMBLY)
; ==============================================================================
; MCU       : PIC16F877 @ 20 MHz HS Kristal (Fcy = 5 MHz, 1 komut = 200 ns)
; Derleyici : MPASM (MPLAB X IDE v5.35) | Programlayıcı: ZEPPP (LVP Açık)
;
; Donanım Pin Bağlantıları:
;   RA0/AN0  (Pin 2)  : 10k Potansiyometre (Simüle Sıcaklık, 8-bit ADRESH)
;   RB0/INT  (Pin 33) : Acil Stop Butonu (Aktif-Düşük, Düşen Kenar Kesmesi)
;   RC2/CCP1 (Pin 17) : L298N ENA (5.0 kHz Donanımsal PWM)
;   RC3/SCL  (Pin 18) : ADS1115 I2C Saat (50 kHz Master, 4.7k Pull-Up)
;   RC4/SDA  (Pin 23) : ADS1115 I2C Veri (Adres: 0x48, Tek Uçlu AIN0-GND)
;   RC6/TX   (Pin 25) : USB-UART RX (9600 bps, 8N1)
;   RC7/RX   (Pin 26) : USB-UART TX (9600 bps, 8N1)
;   RD0      (Pin 19) : L298N IN1 (Yön Kontrol 1)
;   RD1      (Pin 20) : L298N IN2 (Yön Kontrol 2)
;   RD2      (Pin 21) : Yeşil Durum LED'i (330 Ohm -> GND)
;
; UART Protokolü (9600 bps, 8N1):
;   PIC -> PC : P=XX,V=XXXX,S=X<CR><LF>
;   PC -> PIC : '0' Dur, '1' İleri, '2' Geri,
;               '3' %40, '4' %70, '5' %98, 'R' Acil Stop Sıfırla
; ==============================================================================

    LIST        P=16F877
    #INCLUDE    <P16F877.INC>

    ; Config = 0x3FF2 (20MHz HS, WDT Kapalı, PWRTE Açık, BODEN Açık, LVP Açık)
    __CONFIG    _HS_OSC & _WDT_OFF & _PWRTE_ON & _BODEN_ON & _LVP_ON & _CPD_OFF & _WRT_ENABLE_ON & _DEBUG_OFF & _CP_OFF

; ==============================================================================
; ORTAK RAM DEĞİŞKENLERİ (0x70 - 0x7E : Tüm Banklardan Erişilebilir)
; ==============================================================================
W_TEMP      EQU 0x70        ; ISR W register yedek
STATUS_TEMP EQU 0x71        ; ISR STATUS register yedek
SYS_FLAGS   EQU 0x72        ; Bit0: Acil Stop Kilidi, Bit1: Limit SW, Bit2: I2C Hata
MOTOR_DIR   EQU 0x73        ; 0=Dur, 1=İleri, 2=Geri
MOTOR_SPEED EQU 0x74        ; PWM Duty (0x64=%40, 0xAF=%70, 0xF5=%98)
RX_CHAR     EQU 0x75        ; UART üzerinden gelen komut baytı
POT_VAL     EQU 0x76        ; Dahili ADC okuması (ADRESH)
ADS_HI      EQU 0x77        ; ADS1115 16-bit sonuç MSB (Hata: 0xEE)
ADS_LO      EQU 0x78        ; ADS1115 16-bit sonuç LSB (Hata: 0xEE)
I2C_TMP     EQU 0x79        ; I2C ve Hex dönüşüm geçici değişkeni
DLY_LO      EQU 0x7A        ; Gecikme / Timeout alt sayaç
DLY_HI      EQU 0x7B        ; Gecikme / Timeout üst sayaç
LOOP_LO     EQU 0x7C        ; Telemetri periyot alt sayaç
LOOP_HI     EQU 0x7D        ; Telemetri periyot üst sayaç
HEX_BYTE    EQU 0x7E        ; UART'a hex yazdırılacak bayt

; ==============================================================================
; RESET VEKTÖRÜ (0x0000)
; ==============================================================================
    ORG         0x0000
    GOTO        MAIN
    NOP
    NOP
    NOP

; ==============================================================================
; KESME VEKTÖRÜ (0x0004) - DONANIMSAL ACİL STOP (RB0/INT)
; ==============================================================================
    ORG         0x0004
ISR:
    MOVWF       W_TEMP          ; Context Saving: W kaydet
    SWAPF       STATUS, W       ; STATUS'u Z bayrağını bozmadan al
    MOVWF       STATUS_TEMP
    BCF         STATUS, RP0     ; Bank 0 seç
    BCF         STATUS, RP1

    BTFSS       INTCON, INTF    ; Kesme RB0/INT kaynaklı mı?
    GOTO        ISR_EXIT

    BCF         INTCON, INTF    ; INTF bayrağını temizle
    CLRF        CCPR1L          ; PWM çıkışını anında %0 yap
    CLRF        PORTD           ; L298N (IN1=0, IN2=0) ve Yeşil LED'i kapat
    BSF         SYS_FLAGS, 0    ; Acil Stop kilidini (Bit 0) kilitle

ISR_EXIT:
    SWAPF       STATUS_TEMP, W  ; Context Restore: STATUS geri yükle
    MOVWF       STATUS
    SWAPF       W_TEMP, F       ; W geri yükle
    SWAPF       W_TEMP, W
    RETFIE

; ==============================================================================
; ANA PROGRAM - ÇEVRE BİRİMLERİ BAŞLATMA
; ==============================================================================
MAIN:
    ; --- BANK 1 AYARLARI ---
    BSF         STATUS, RP0
    BCF         STATUS, RP1

    BSF         TRISA, 0        ; RA0 (AN0) analog giriş
    BSF         TRISB, 0        ; RB0 (INT) Acil Stop giriş
    BSF         TRISB, 1        ; RB1 giriş
    MOVLW       0xD8            ; RC7(RX), RC6(TX), RC4(SDA), RC3(SCL) giriş; RC2(PWM) çıkış
    MOVWF       TRISC
    MOVLW       0xC0            ; RD0(IN1), RD1(IN2), RD2(LED) çıkış
    MOVWF       TRISD

    BCF         OPTION_REG, 6   ; INTEDG = 0 (RB0 düşen kenar kesmesi)

    MOVLW       0x0E            ; ADFM=0 (sola dayalı), sadece AN0 analog, Vref=VDD/VSS
    MOVWF       ADCON1

    MOVLW       0xF9            ; PR2 = 249 -> f_PWM = 20MHz / (4 * 4 * 250) = 5.0 kHz
    MOVWF       PR2

    MOVLW       0x80            ; I2C standart hız (100k slew rate kapalı)
    MOVWF       SSPSTAT
    MOVLW       0x63            ; SSPADD = 99 -> f_SCL = 20MHz / (4 * 100) = 50 kHz
    MOVWF       SSPADD
    CLRF        SSPCON2

    MOVLW       0x81            ; SPBRG = 129 (BRGH=1) -> 9615 bps (+%0.16 hata)
    MOVWF       SPBRG
    MOVLW       0x24            ; TXEN = 1, BRGH = 1, Asenkron mod
    MOVWF       TXSTA

    ; --- BANK 0 AYARLARI ---
    BCF         STATUS, RP0

    MOVLW       0x90            ; SPEN = 1, CREN = 1 (UART Alıcı/Verici açık)
    MOVWF       RCSTA

    MOVLW       0x81            ; ADC Açık, Fosc/32 (TAD = 1.6 us), Kanal AN0
    MOVWF       ADCON0

    MOVLW       0x28            ; SSPEN = 1, I2C Master Modu
    MOVWF       SSPCON
    BCF         PIR1, SSPIF
    BCF         PIR2, BCLIF

    CLRF        CCPR1L          ; Başlangıçta PWM %0 (Motor durur)
    MOVLW       0x0C            ; CCP1 PWM modu
    MOVWF       CCP1CON
    MOVLW       0x05            ; Timer2 Açık, Prescaler 1:4
    MOVWF       T2CON

    CLRF        PORTD           ; Çıkışları sıfırla
    CLRF        SYS_FLAGS       ; Hata/Kilit bayraklarını temizle
    CLRF        MOTOR_DIR       ; Başlangıç yönü: DUR
    MOVLW       0xAF            ; Varsayılan hız: %70 (175/250)
    MOVWF       MOTOR_SPEED
    CLRF        LOOP_LO
    MOVLW       0x04            ; İlk telemetri paketi hızlı gitsin
    MOVWF       LOOP_HI

    CALL        DELAY_20MS      ; Güç ve I2C hattının oturması için bekle

    BCF         INTCON, INTF    ; Olası başlangıç kesme bayrağını temizle
    BSF         INTCON, INTE    ; RB0/INT harici kesmesini aç
    BSF         INTCON, GIE     ; Genel kesmeleri aç

; ==============================================================================
; ANA DÖNGÜ - UART KOMUT OKUMA, MOTOR SÜRME & TELEMETRİ
; ==============================================================================
MAIN_LOOP:
    BCF         STATUS, RP0     ; Bank 0 garanti et
    BCF         STATUS, RP1

    ; --- UART Overrun (OERR) Hatası Kontrolü ve Kurtarma ---
    BTFSS       RCSTA, OERR
    GOTO        CHK_UART_RX
    BCF         RCSTA, CREN     ; CREN kapat-aç yaparak OERR temizle
    BSF         RCSTA, CREN

CHK_UART_RX:
    BTFSS       PIR1, RCIF      ; PC'den yeni komut baytı geldi mi?
    GOTO        CHECK_SAFETY

    MOVF        RCREG, W        ; Gelen baytı oku
    MOVWF       RX_CHAR

    ; Komut '0': Motor Dur
    MOVF        RX_CHAR, W
    XORLW       '0'
    BTFSS       STATUS, Z
    GOTO        CMD_CHK_1
    CLRF        MOTOR_DIR
    GOTO        CHECK_SAFETY

CMD_CHK_1:
    ; Komut '1': İleri
    MOVF        RX_CHAR, W
    XORLW       '1'
    BTFSS       STATUS, Z
    GOTO        CMD_CHK_2
    MOVLW       0x01
    MOVWF       MOTOR_DIR
    GOTO        CHECK_SAFETY

CMD_CHK_2:
    ; Komut '2': Geri
    MOVF        RX_CHAR, W
    XORLW       '2'
    BTFSS       STATUS, Z
    GOTO        CMD_CHK_3
    MOVLW       0x02
    MOVWF       MOTOR_DIR
    GOTO        CHECK_SAFETY

CMD_CHK_3:
    ; Komut '3': Hız %40 (CCPR1L = 100 = 0x64)
    MOVF        RX_CHAR, W
    XORLW       '3'
    BTFSS       STATUS, Z
    GOTO        CMD_CHK_4
    MOVLW       0x64
    MOVWF       MOTOR_SPEED
    GOTO        CHECK_SAFETY

CMD_CHK_4:
    ; Komut '4': Hız %70 (CCPR1L = 175 = 0xAF)
    MOVF        RX_CHAR, W
    XORLW       '4'
    BTFSS       STATUS, Z
    GOTO        CMD_CHK_5
    MOVLW       0xAF
    MOVWF       MOTOR_SPEED
    GOTO        CHECK_SAFETY

CMD_CHK_5:
    ; Komut '5': Hız %98 (CCPR1L = 245 = 0xF5)
    MOVF        RX_CHAR, W
    XORLW       '5'
    BTFSS       STATUS, Z
    GOTO        CMD_CHK_R
    MOVLW       0xF5
    MOVWF       MOTOR_SPEED
    GOTO        CHECK_SAFETY

CMD_CHK_R:
    ; Komut 'R': Acil Stop Sıfırla (Sadece buton bırakılmışsa RB0=1)
    MOVF        RX_CHAR, W
    XORLW       'R'
    BTFSS       STATUS, Z
    GOTO        CHECK_SAFETY
    BTFSC       PORTB, 0        ; Acil stop butonu bırakıldı mı? (HIGH)
    BCF         SYS_FLAGS, 0    ; Acil stop kilidini kaldır
    CLRF        MOTOR_DIR       ; Güvenlik için motoru DUR modunda bırak

; --- GÜVENLİK KONTROLÜ VE MOTOR ÇIKIŞ GÜNCELLEME ---
CHECK_SAFETY:
    BCF         SYS_FLAGS, 1    ; Limit switch devre dışı (Bit 1 hep 0)
    NOP
    NOP

    BTFSC       SYS_FLAGS, 0    ; Acil Stop kilitli mi?
    GOTO        MOTOR_FAULT_OFF
    BTFSS       SYS_FLAGS, 1    ; (Yedek güvenlik kontrolü)
    GOTO        UPDATE_MOTOR

MOTOR_FAULT_OFF:
    CLRF        CCPR1L          ; PWM %0
    CLRF        PORTD           ; Motor kapalı, Yeşil LED SÖNÜK
    GOTO        TELEMETRY_TICK

UPDATE_MOTOR:
    MOVF        MOTOR_DIR, W
    XORLW       0x01            ; İleri mi?
    BTFSS       STATUS, Z
    GOTO        CHK_REV
    MOVLW       0x05            ; RD0=1 (IN1), RD1=0 (IN2), RD2=1 (Yeşil LED AÇIK)
    MOVWF       PORTD
    MOVF        MOTOR_SPEED, W
    GOTO        SET_PWM

CHK_REV:
    MOVF        MOTOR_DIR, W
    XORLW       0x02            ; Geri mi?
    BTFSS       STATUS, Z
    GOTO        SET_STOP
    MOVLW       0x06            ; RD0=0 (IN1), RD1=1 (IN2), RD2=1 (Yeşil LED AÇIK)
    MOVWF       PORTD
    MOVF        MOTOR_SPEED, W
    GOTO        SET_PWM

SET_STOP:
    MOVLW       0x04            ; RD0=0, RD1=0 (Motor Durur), RD2=1 (Yeşil LED AÇIK)
    MOVWF       PORTD
    MOVLW       0x00            ; PWM %0

SET_PWM:
    MOVWF       CCPR1L

; --- TELEMETRİ ZAMANLAYICI (~360 ms periyot) ---
TELEMETRY_TICK:
    DECFSZ      LOOP_LO, F
    GOTO        MAIN_LOOP
    DECFSZ      LOOP_HI, F
    GOTO        MAIN_LOOP

    MOVLW       0xC0            ; Bir sonraki paket sayacını yükle
    MOVWF       LOOP_HI

    ; 1) Dahili ADC Okuma (RA0/AN0 - Simüle Sıcaklık Potansiyometresi)
    BSF         ADCON0, GO
ADC_WAIT:
    BTFSC       ADCON0, GO
    GOTO        ADC_WAIT
    MOVF        ADRESH, W
    MOVWF       POT_VAL

    ; 2) Harici 16-Bit ADS1115 Okuma (I2C - Tek Uçlu AIN0-GND)
    CALL        ADS1115_READ

    ; 3) UART Telemetri Paketi Gönder: "P=XX,V=XXXX,S=X\r\n"
    MOVLW       'P'
    CALL        UART_TX_CHAR
    MOVLW       '='
    CALL        UART_TX_CHAR
    MOVF        POT_VAL, W
    CALL        UART_TX_HEX_BYTE

    MOVLW       ','
    CALL        UART_TX_CHAR
    MOVLW       'V'
    CALL        UART_TX_CHAR
    MOVLW       '='
    CALL        UART_TX_CHAR
    MOVF        ADS_HI, W
    CALL        UART_TX_HEX_BYTE
    MOVF        ADS_LO, W
    CALL        UART_TX_HEX_BYTE

    MOVLW       ','
    CALL        UART_TX_CHAR
    MOVLW       'S'
    CALL        UART_TX_CHAR
    MOVLW       '='
    CALL        UART_TX_CHAR
    MOVF        SYS_FLAGS, W
    CALL        UART_TX_HEX_NIB

    MOVLW       0x0D            ; CR (\r)
    CALL        UART_TX_CHAR
    MOVLW       0x0A            ; LF (\n)
    CALL        UART_TX_CHAR

    GOTO        MAIN_LOOP

; ==============================================================================
; UART VERİ GÖNDERME VE ASCII-HEX DÖNÜŞÜM ALT PROGRAMLARI
; ==============================================================================
UART_TX_HEX_BYTE:
    MOVWF       HEX_BYTE
    SWAPF       HEX_BYTE, W     ; Önce üst 4 bit (High Nibble)
    CALL        UART_TX_HEX_NIB
    MOVF        HEX_BYTE, W     ; Sonra alt 4 bit (Low Nibble)
UART_TX_HEX_NIB:
    ANDLW       0x0F
    MOVWF       I2C_TMP
    SUBLW       0x09            ; 9'dan büyükse (A-F) +7 ekle
    MOVF        I2C_TMP, W
    BTFSS       STATUS, C
    ADDLW       0x07
    ADDLW       0x30            ; ASCII '0' offseti
UART_TX_CHAR:
    BCF         STATUS, RP0     ; Bank 0
    BCF         STATUS, RP1
UART_TX_WAIT:
    BTFSS       PIR1, TXIF      ; TXREG boşalana kadar bekle
    GOTO        UART_TX_WAIT
    MOVWF       TXREG
    RETURN

; ==============================================================================
; ADS1115 I2C OKUMA (Tek Uçlu AIN0-GND, ±4.096V PGA, 128 SPS, Single-Shot)
; Adres: 0x48 (Yazma: 0x90, Okuma: 0x91) | Config Register: 0xC383
; ==============================================================================
ADS1115_READ:
    BCF         SYS_FLAGS, 2    ; I2C hata bayrağını temizle

    ; Adım 1: Config Register'a 0xC383 yaz (Tek seferlik AIN0-GND ölçüm başlat)
    CALL        I2C_START
    BTFSC       SYS_FLAGS, 2
    GOTO        I2C_RESET_ERR

    MOVLW       0x90            ; ADS1115 Yazma Adresi (0x48 << 1)
    CALL        I2C_WRITE
    BTFSC       SYS_FLAGS, 2
    GOTO        I2C_STOP_ERR

    MOVLW       0x01            ; Pointer = 0x01 (Config Register)
    CALL        I2C_WRITE
    MOVLW       0xC3            ; MSB: OS=1, MUX=100 (AIN0-GND), PGA=001 (±4.096V), MODE=1
    CALL        I2C_WRITE
    MOVLW       0x83            ; LSB: DR=100 (128 SPS), Comparator kapalı
    CALL        I2C_WRITE

    CALL        I2C_STOP
    BTFSC       SYS_FLAGS, 2
    GOTO        I2C_RESET_ERR

    ; Adım 2: Dönüşümün tamamlanması için ~20 ms bekle (128 SPS -> 7.8 ms min)
    CALL        DELAY_20MS

    ; Adım 3: Pointer'ı Conversion Register'a (0x00) çek
    CALL        I2C_START
    MOVLW       0x90
    CALL        I2C_WRITE
    BTFSC       SYS_FLAGS, 2
    GOTO        I2C_STOP_ERR

    MOVLW       0x00            ; Pointer = 0x00 (Conversion Register)
    CALL        I2C_WRITE
    CALL        I2C_STOP
    BTFSC       SYS_FLAGS, 2
    GOTO        I2C_RESET_ERR

    ; Adım 4: 16-bit sonucu oku (MSB + ACK, LSB + NACK)
    CALL        I2C_START
    MOVLW       0x91            ; ADS1115 Okuma Adresi ((0x48 << 1) | 1)
    CALL        I2C_WRITE
    BTFSC       SYS_FLAGS, 2
    GOTO        I2C_STOP_ERR

    CALL        I2C_READ_ACK
    MOVWF       ADS_HI
    CALL        I2C_READ_NACK
    MOVWF       ADS_LO

    CALL        I2C_STOP
    BTFSC       SYS_FLAGS, 2
    GOTO        I2C_RESET_ERR
    RETURN

; --- I2C Hata Kurtarma (Timeout / NACK Durumunda MSSP Sıfırla ve 0xEEEE Döndür) ---
I2C_STOP_ERR:
    CALL        I2C_STOP
I2C_RESET_ERR:
    BCF         STATUS, RP0
    BCF         STATUS, RP1
    CLRF        SSPCON          ; MSSP modülünü kapat
    BCF         PIR2, BCLIF
    BCF         PIR1, SSPIF
    MOVLW       0x28            ; MSSP I2C Master modunu yeniden başlat
    MOVWF       SSPCON
    MOVLW       0xEE            ; Hata kodu: V=EEEE
    MOVWF       ADS_HI
    MOVWF       ADS_LO
    RETURN

; ==============================================================================
; DONANIMSAL MSSP I2C ALT PROGRAMLARI (TIMEOUT KORUMALI)
; ==============================================================================
I2C_WAIT:
    BCF         STATUS, RP0
    BCF         STATUS, RP1
    MOVLW       0x32            ; Timeout sayacı
    MOVWF       DLY_HI
    CLRF        DLY_LO
I2C_WAIT_LP:
    BTFSC       PIR1, SSPIF     ; İşlem bitti mi?
    GOTO        I2C_WAIT_OK
    BTFSC       PIR2, BCLIF     ; Bus çakışması oldu mu?
    GOTO        I2C_WAIT_ERR
    DECFSZ      DLY_LO, F
    GOTO        I2C_WAIT_LP
    DECFSZ      DLY_HI, F
    GOTO        I2C_WAIT_LP
I2C_WAIT_ERR:
    BSF         SYS_FLAGS, 2    ; I2C hata bayrağını kaldır
    RETURN
I2C_WAIT_OK:
    BCF         PIR1, SSPIF
    RETURN

I2C_START:
    BCF         STATUS, RP0
    BCF         PIR1, SSPIF
    BCF         PIR2, BCLIF
    BSF         STATUS, RP0     ; Bank 1
    BSF         SSPCON2, SEN    ; START koşulu üret
    GOTO        I2C_WAIT

I2C_STOP:
    BCF         STATUS, RP0
    BCF         PIR1, SSPIF
    BCF         PIR2, BCLIF
    BSF         STATUS, RP0     ; Bank 1
    BSF         SSPCON2, PEN    ; STOP koşulu üret
    CALL        I2C_WAIT
    ; Breadboard kapasitansı için ~100 us bus-free (t_BUF) beklemesi
    MOVLW       0xA6            ; 166 * 3 * 0.2 us ≈ 100 us
    MOVWF       DLY_LO
I2C_STOP_DLY:
    DECFSZ      DLY_LO, F
    GOTO        I2C_STOP_DLY
    RETURN

I2C_WRITE:
    MOVWF       I2C_TMP
    BCF         STATUS, RP0
    BCF         PIR1, SSPIF
    BCF         PIR2, BCLIF
    MOVF        I2C_TMP, W
    MOVWF       SSPBUF          ; Baytı I2C hattına gönder
    CALL        I2C_WAIT
    BTFSC       SYS_FLAGS, 2
    RETURN
    BSF         STATUS, RP0     ; Bank 1
    BTFSC       SSPCON2, ACKSTAT ; Slave ACK geldi mi? (0=ACK, 1=NACK)
    BSF         SYS_FLAGS, 2    ; NACK ise hata işaretle
    BCF         STATUS, RP0
    RETURN

I2C_READ_ACK:
    CALL        I2C_READ_BYTE
    BSF         STATUS, RP0
    BCF         SSPCON2, ACKDT  ; ACK (0) hazırla
    GOTO        I2C_SEND_ACK
I2C_READ_NACK:
    CALL        I2C_READ_BYTE
    BSF         STATUS, RP0
    BSF         SSPCON2, ACKDT  ; NACK (1) hazırla
I2C_SEND_ACK:
    BSF         SSPCON2, ACKEN  ; ACK/NACK saat darbesini gönder
    CALL        I2C_WAIT
    MOVF        I2C_TMP, W
    RETURN

I2C_READ_BYTE:
    BCF         STATUS, RP0
    BCF         PIR1, SSPIF
    BCF         PIR2, BCLIF
    BSF         STATUS, RP0
    BSF         SSPCON2, RCEN   ; Alıcıyı aç
    CALL        I2C_WAIT
    MOVF        SSPBUF, W       ; Gelen baytı oku
    MOVWF       I2C_TMP
    RETURN

; ==============================================================================
; ~20 ms GECİKME ALT PROGRAMI (@ 20 MHz, 1 komut = 200 ns)
; 130 * 255 * 3 * 0.2 us ≈ 19.9 ms
; ==============================================================================
DELAY_20MS:
    MOVLW       0x82            ; 130
    MOVWF       DLY_HI
DLY_OUTER:
    MOVLW       0xFF            ; 255
    MOVWF       DLY_LO
DLY_INNER:
    DECFSZ      DLY_LO, F
    GOTO        DLY_INNER
    DECFSZ      DLY_HI, F
    GOTO        DLY_OUTER
    RETURN

    END
