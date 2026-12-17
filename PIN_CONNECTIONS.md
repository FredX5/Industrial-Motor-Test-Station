# Hardware Pin Connections

## Microcontroller
- PIC16F877 (40-pin DIP)
- Supply Voltage: 5V
- Crystal Frequency: 20 MHz
- UART Baud Rate: 9600

## Pin Configuration

| Component | PIC Port | Physical Pin |
|---|---|---|
| LM35 Output | RA0/AN0 | 2 |
| Potentiometer Output | RA1/AN1 | 3 |
| L298N ENA (PWM) | RC2/CCP1 | 17 |
| MPU6050 SCL | RC3/SCL | 18 |
| MPU6050 SDA | RC4/SDA | 23 |
| L298N IN1 | RD0 | 19 |
| L298N IN2 | RD1 | 20 |
| USB-TTL RX | RC6/TX | 25 |
| USB-TTL TX | RC7/RX | 26 |
| Emergency Stop | RB0 | 33 |
| Local Stop Button | RB1 | 34 |
| Crystal | OSC1/OSC2 | 13, 14 |
| +5V Supply | VDD | 11, 32 |
| Ground | VSS | 12, 31 |
| Reset | MCLR | 1 |

## Additional Connections

- MCLR: 10k ohm pull-up resistor to +5V.
- RB0: 10k pull-up, normally closed emergency contact to GND.
- RB1: 10k pull-up, normally open button to GND.
- Potentiometer: 10k between +5V and GND.
- Remove L298N ENA jumper for PWM control.
- Connect a 10k pull-down resistor to ENA.
- Connect DC motor to OUT1 and OUT2.
- Use a separate suitable motor power supply.
- Connect all circuit grounds together.
- Use appropriate I2C voltage level shifting.
- MPU6050 AD0 should be connected to GND.
- Use 100nF decoupling capacitors near both PIC supply pairs.
- Use crystal load capacitors according to crystal specifications.
- Use a 5V-compatible USB-TTL converter.

## Safety

- Emergency stop must independently disable motor power.
- Test all control signals before connecting motor power.
- Wait for the motor to stop completely before reversing.
