PROCESSOR 16F877
#include <xc.inc>

; ==========================================
; MOTOR TEST STATION
; PIC16F877 - 20 MHz
; PIC-AS
; UART 9600 baud
; ==========================================

CONFIG FOSC = HS
CONFIG WDTE = OFF
CONFIG PWRTE = ON
CONFIG BOREN = ON
CONFIG LVP = OFF
CONFIG CP = OFF

; ==========================================
; RAM VARIABLES
; ==========================================

MOTOR_STATE     EQU 0x20
TEMP_VALUE      EQU 0x21
POT_VALUE       EQU 0x22
PWM_VALUE       EQU 0x23
ACC_VALUE       EQU 0x24

RX_STEP         EQU 0x25
RX_CMD          EQU 0x26
RX_DATA         EQU 0x27
RX_BYTE         EQU 0x28

TX_CHECK        EQU 0x29
TX_SAVE         EQU 0x2A

TICK_COUNT      EQU 0x2B
ADC_DELAY       EQU 0x2C
LINK_TIMER      EQU 0x2D
I2C_TIMEOUT     EQU 0x2E
I2C_ERROR       EQU 0x2F

MOTOR_DELAY     EQU 0x30

W_TEMP          EQU 0x70
STATUS_TEMP     EQU 0x71

; MOTOR_STATE
; Bit 0 = Running
; Bit 1 = Reverse
; Bit 2 = Emergency lock
; Bit 3 = I2C fault
; Bit 4 = RB0
; Bit 5 = RB1
; Bit 6 = Direction lock

; ==========================================
; RESET VECTOR
; ==========================================

PSECT resetVec,class=CODE,delta=2,abs

ORG 0x0000
    GOTO START

; ==========================================
; INTERRUPT VECTOR
; ==========================================

PSECT intVec,class=CODE,delta=2,abs

ORG 0x0004

ISR:
    MOVWF W_TEMP

    SWAPF STATUS,W
    CLRF STATUS
    MOVWF STATUS_TEMP

    BTFSS PIR1,0
    GOTO ISR_EXIT

    BCF PIR1,0
    INCF TICK_COUNT,F

ISR_EXIT:

    SWAPF STATUS_TEMP,W
    MOVWF STATUS

    SWAPF W_TEMP,F
    SWAPF W_TEMP,W

    RETFIE

; ==========================================
; MAIN PROGRAM
; ==========================================

PSECT mainCode,class=CODE,delta=2,abs

ORG 0x0020

START:

    BANKSEL PORTD

    CLRF PORTD
    CLRF PORTC
    CLRF CCPR1L

    CLRF MOTOR_STATE
    CLRF TEMP_VALUE
    CLRF POT_VALUE
    CLRF PWM_VALUE
    CLRF ACC_VALUE

    CLRF RX_STEP
    CLRF RX_CMD
    CLRF RX_DATA

    CLRF TICK_COUNT
    CLRF LINK_TIMER
    CLRF MOTOR_DELAY
    CLRF I2C_ERROR

; ==========================================
; GPIO INITIALIZATION
; ==========================================

    BANKSEL TRISA

    MOVLW 0xFF
    MOVWF TRISA

    MOVLW 0xFF
    MOVWF TRISB

    MOVLW 0xFB
    MOVWF TRISC

    MOVLW 0xFC
    MOVWF TRISD

; ==========================================
; ADC INITIALIZATION
; ==========================================

    BANKSEL ADCON1

    CLRF ADCON1

    BANKSEL ADCON0

    MOVLW 0x81
    MOVWF ADCON0

; ==========================================
; UART INITIALIZATION
; 9600 BAUD - 20 MHz
; ==========================================

    BANKSEL SPBRG

    MOVLW 0x81
    MOVWF SPBRG

    MOVLW 0x24
    MOVWF TXSTA

    BANKSEL RCSTA

    MOVLW 0x90
    MOVWF RCSTA

; ==========================================
; PWM INITIALIZATION
; CCP1 - RC2
; ==========================================

    BANKSEL PR2

    MOVLW 0xFF
    MOVWF PR2

    BANKSEL CCP1CON

    MOVLW 0x0C
    MOVWF CCP1CON

    MOVLW 0x05
    MOVWF T2CON

    CLRF CCPR1L

; ==========================================
; I2C INITIALIZATION
; MASTER - 100 kHz
; ==========================================

    BANKSEL SSPADD

    MOVLW 0x31
    MOVWF SSPADD

    MOVLW 0x80
    MOVWF SSPSTAT

    CLRF SSPCON2

    BANKSEL SSPCON

    MOVLW 0x28
    MOVWF SSPCON

; ==========================================
; TIMER1 INITIALIZATION
; ==========================================

    BANKSEL T1CON

    CLRF TMR1H
    CLRF TMR1L

    MOVLW 0x01
    MOVWF T1CON

    BCF PIR1,0

    BANKSEL PIE1
    BSF PIE1,0

    BANKSEL INTCON

    BSF INTCON,6
    BSF INTCON,7

    BANKSEL PORTD

    BSF MOTOR_STATE,3

    CALL MPU_INIT

    BTFSC I2C_ERROR,0
    CALL EMERGENCY_STOP

; ==========================================
; MAIN LOOP
; ==========================================

MAIN_LOOP:

    BANKSEL PORTD

    ; RB0 emergency NC switch

    BTFSC PORTB,0
    CALL EMERGENCY_STOP

    ; RB1 local stop button

    BTFSS PORTB,1
    CALL EMERGENCY_STOP

    CALL UART_RECEIVE

    ; 8 Timer1 overflows
    ; approximately 105 ms

    BTFSS TICK_COUNT,3
    GOTO MAIN_LOOP

    BCF TICK_COUNT,3

    ; Direction change delay

    MOVF MOTOR_DELAY,F

    BTFSS STATUS,2
    DECF MOTOR_DELAY,F

    ; Communication timeout

    MOVF LINK_TIMER,F

    BTFSC STATUS,2
    GOTO READ_SENSORS

    DECFSZ LINK_TIMER,F
    GOTO READ_SENSORS

    CALL MOTOR_STOP

    CLRF RX_STEP

; ==========================================
; SENSOR READINGS
; ==========================================

READ_SENSORS:

    ; LM35 - AN0

    MOVLW 0x81
    CALL ADC_READ
    MOVWF TEMP_VALUE

    ; Temperature protection
    ; ADC value 31 = approx 60.5 C

    SUBLW 0x1E

    BTFSS STATUS,0
    CALL EMERGENCY_STOP

    ; Zero reading detection

    MOVF TEMP_VALUE,F

    BTFSC STATUS,2
    CALL EMERGENCY_STOP

    ; Potentiometer - AN1

    MOVLW 0x89
    CALL ADC_READ
    MOVWF POT_VALUE

    ; MPU6050
    ; MPU6050

    BTFSC MOTOR_STATE,3
    CALL MPU_INIT

    ; Check initialization error

    BTFSC I2C_ERROR,0
    GOTO MPU_FAULT

    CALL MPU_READ

    MOVF I2C_ERROR,F

    BTFSS STATUS,2
    GOTO MPU_FAULT

    BCF MOTOR_STATE,3

    GOTO SEND_TELEMETRY

MPU_FAULT:

    BSF MOTOR_STATE,3

    CALL EMERGENCY_STOP

; ==========================================
; TELEMETRY PACKET
; ==========================================

SEND_TELEMETRY:

    MOVLW 0x0F
    ANDWF MOTOR_STATE,F

    BTFSC PORTB,0
    BSF MOTOR_STATE,4

    BTFSC PORTB,1
    BSF MOTOR_STATE,5

    MOVF MOTOR_DELAY,F

    BTFSS STATUS,2
    BSF MOTOR_STATE,6

    CLRF TX_CHECK

    MOVLW 0x5A
    CALL UART_SEND

    MOVF MOTOR_STATE,W
    CALL UART_SEND

    MOVF TEMP_VALUE,W
    CALL UART_SEND

    MOVF POT_VALUE,W
    CALL UART_SEND

    MOVF ACC_VALUE,W
    CALL UART_SEND

    MOVF CCPR1L,W
    CALL UART_SEND

    MOVF TX_CHECK,W
    CALL UART_SEND

    GOTO MAIN_LOOP

; ==========================================
; ADC READ
; ==========================================

ADC_READ:

    MOVWF ADCON0

    MOVLW 0x28
    MOVWF ADC_DELAY

ADC_WAIT:

    DECFSZ ADC_DELAY,F
    GOTO ADC_WAIT

    BSF ADCON0,2

ADC_BUSY:

    BTFSC ADCON0,2
    GOTO ADC_BUSY

    MOVF ADRESH,W

    RETURN

; ==========================================
; UART SEND
; ==========================================

UART_SEND:

    XORWF TX_CHECK,F

    MOVWF TX_SAVE

UART_TX_WAIT:

    CALL UART_RECEIVE

    BTFSC PORTB,0
    CALL EMERGENCY_STOP

    BTFSS PORTB,1
    CALL EMERGENCY_STOP

    BTFSS PIR1,4
    GOTO UART_TX_WAIT

    MOVF TX_SAVE,W
    MOVWF TXREG

    RETURN

; ==========================================
; UART RECEIVE
; ==========================================

UART_RECEIVE:

    BTFSC RCSTA,1
    GOTO UART_ERROR

    BTFSS PIR1,5
    RETURN

    BTFSC RCSTA,2
    GOTO UART_ERROR

    MOVF RCREG,W
    MOVWF RX_BYTE

    MOVF RX_STEP,F

    BTFSC STATUS,2
    GOTO RX_FIRST

    BTFSS RX_STEP,1
    GOTO RX_SECOND

    CLRF RX_STEP

    ; Check XOR checksum

    MOVF RX_CMD,W
    XORWF RX_DATA,W
    XORWF RX_BYTE,W

    BTFSS STATUS,2
    GOTO MOTOR_STOP

    MOVLW 0x06
    MOVWF LINK_TIMER

    GOTO PROCESS_COMMAND

RX_FIRST:

    MOVLW 0xA0
    SUBWF RX_BYTE,W

    SUBLW 0x05

    BTFSS STATUS,0
    RETURN

    MOVF RX_BYTE,W
    MOVWF RX_CMD

    INCF RX_STEP,F

    RETURN

RX_SECOND:

    MOVF RX_BYTE,W
    MOVWF RX_DATA

    INCF RX_STEP,F

    RETURN

UART_ERROR:

    BCF RCSTA,4

    MOVF RCREG,W
    MOVF RCREG,W

    BSF RCSTA,4

    CLRF RX_STEP

    GOTO MOTOR_STOP

; ==========================================
; COMMAND PROCESSING
; ==========================================

PROCESS_COMMAND:

    MOVF RX_CMD,W
    XORLW 0xA0

    BTFSC STATUS,2
    GOTO MOTOR_STOP

    MOVF RX_CMD,W
    XORLW 0xA1

    BTFSC STATUS,2
    GOTO MOTOR_FORWARD

    MOVF RX_CMD,W
    XORLW 0xA2

    BTFSC STATUS,2
    GOTO MOTOR_REVERSE

    MOVF RX_CMD,W
    XORLW 0xA3

    BTFSC STATUS,2
    GOTO PWM_UPDATE

    MOVF RX_CMD,W
    XORLW 0xA4

    BTFSC STATUS,2
    GOTO EMERGENCY_STOP

    MOVF RX_CMD,W
    XORLW 0xA5

    BTFSC STATUS,2
    GOTO RESET_SYSTEM

    RETURN

; ==========================================
; MOTOR FORWARD
; ==========================================

MOTOR_FORWARD:

    MOVF MOTOR_STATE,W
    ANDLW 0x0D

    BTFSS STATUS,2
    RETURN

    MOVF MOTOR_DELAY,F

    BTFSS STATUS,2
    RETURN

    BTFSC PORTB,0
    GOTO EMERGENCY_STOP

    BTFSS PORTB,1
    GOTO EMERGENCY_STOP

    MOVLW 0x01
    MOVWF PORTD

    BSF MOTOR_STATE,0
    BCF MOTOR_STATE,1

    GOTO PWM_UPDATE

; ==========================================
; MOTOR REVERSE
; ==========================================

MOTOR_REVERSE:

    MOVF MOTOR_STATE,W
    ANDLW 0x0D

    BTFSS STATUS,2
    RETURN

    MOVF MOTOR_DELAY,F

    BTFSS STATUS,2
    RETURN

    BTFSC PORTB,0
    GOTO EMERGENCY_STOP

    BTFSS PORTB,1
    GOTO EMERGENCY_STOP

    MOVLW 0x02
    MOVWF PORTD

    BSF MOTOR_STATE,0
    BSF MOTOR_STATE,1

    GOTO PWM_UPDATE

; ==========================================
; PWM SPEED CONTROL
; ==========================================

PWM_UPDATE:

    BTFSS MOTOR_STATE,0
    RETURN

    MOVF RX_DATA,W

    MOVWF PWM_VALUE
    MOVWF CCPR1L

    RETURN

; ==========================================
; EMERGENCY STOP
; ==========================================

EMERGENCY_STOP:

    BSF MOTOR_STATE,2

MOTOR_STOP:

    CLRF CCPR1L
    CLRF PWM_VALUE
    CLRF PORTD

    BTFSS MOTOR_STATE,0
    RETURN

    BCF MOTOR_STATE,0

    MOVLW 0x0C
    MOVWF MOTOR_DELAY

    RETURN

; ==========================================
; RESET EMERGENCY LOCK
; ==========================================

RESET_SYSTEM:

    CALL MOTOR_STOP

    BTFSC PORTB,0
    RETURN

    BTFSS PORTB,1
    RETURN

    BTFSC MOTOR_STATE,3
    RETURN

    MOVF TEMP_VALUE,W

    BTFSC STATUS,2
    RETURN

    SUBLW 0x1B

    BTFSC STATUS,0
    BCF MOTOR_STATE,2

    RETURN

; ==========================================
; MPU6050 INITIALIZATION
; ==========================================

MPU_INIT:

    CLRF I2C_ERROR

    CALL BUS_START

    MOVLW 0xD0
    CALL I2C_WRITE

    MOVLW 0x6B
    CALL I2C_WRITE

    MOVLW 0x01
    CALL I2C_WRITE

    CALL BUS_STOP

    RETURN

; ==========================================
; MPU6050 X AXIS READ
; ==========================================

MPU_READ:

    CLRF I2C_ERROR

    CALL BUS_START

    MOVLW 0xD0
    CALL I2C_WRITE

    MOVLW 0x3B
    CALL I2C_WRITE

    ; Repeated start

    BCF PIR1,3

    BANKSEL SSPCON2
    BSF SSPCON2,1

    BANKSEL PIR1

    CALL I2C_WAIT

    MOVLW 0xD1
    CALL I2C_WRITE

    ; Receive enable

    BCF PIR1,3

    BANKSEL SSPCON2
    BSF SSPCON2,3

    BANKSEL PIR1

    CALL I2C_WAIT

    MOVF SSPBUF,W
    MOVWF ACC_VALUE

    ; Send NACK

    BCF PIR1,3

    BANKSEL SSPCON2

    BSF SSPCON2,5
    BSF SSPCON2,4

    BANKSEL PIR1

    CALL I2C_WAIT

    CALL BUS_STOP

    RETURN

; ==========================================
; I2C START
; ==========================================

BUS_START:

    BCF PIR1,3

    BANKSEL SSPCON2

    BSF SSPCON2,0

    BANKSEL PIR1

    CALL I2C_WAIT

    RETURN

; ==========================================
; I2C STOP
; ==========================================

BUS_STOP:

    BCF PIR1,3

    BANKSEL SSPCON2

    BSF SSPCON2,2

    BANKSEL PIR1

    CALL I2C_WAIT

    RETURN

; ==========================================
; I2C WRITE
; ==========================================

I2C_WRITE:

    BCF PIR1,3

    MOVWF SSPBUF

    CALL I2C_WAIT

    BANKSEL SSPCON2

    BTFSC SSPCON2,6
    GOTO I2C_NACK

    BANKSEL PIR1

    RETURN

I2C_NACK:

    BANKSEL PIR1

    BSF I2C_ERROR,0

    RETURN

; ==========================================
; I2C WAIT WITH TIMEOUT
; ==========================================

I2C_WAIT:

    CLRF I2C_TIMEOUT

I2C_WAIT_LOOP:

    BTFSC PIR1,3
    RETURN

    DECFSZ I2C_TIMEOUT,F
    GOTO I2C_WAIT_LOOP

    BSF I2C_ERROR,0

    RETURN

END
