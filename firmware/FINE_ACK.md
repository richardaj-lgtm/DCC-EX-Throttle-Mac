# FINE ACK – local modification to EX-CommandStation 5.4.10

Lets the programming track detect the very small acknowledgement pulses from decoders
driving micro coreless motors (1–3 mA, where the standard detector needs 50 mA).

Changed files: `DCCACK.cpp`, `DCCACK.h`, `DCCEXParser.cpp`. The untouched 5.4.10 originals
are in `FineACK_originals/` (as `.orig`, so the Arduino IDE ignores them), with
`fine_ack.patch` to re-apply the change to a later release.

## How it works

The standard detector compares single current readings with resting current + 50 mA. On a
Mega with the standard motor shield one reading step is 2.99 mA, so a 2 mA response is
invisible. FINE ACK averages the readings in blocks of 16 samples (about 0.5 ms), keeps a
running resting current between checks, and counts an ACK when the block average stays above
resting + the fine threshold for 2–20 ms (the same timing window as standard, so short noise
spikes are still rejected). It runs only while enabled; off, the firmware behaves exactly as
5.4.10.

## Commands

    <D ACK FINE 15>   averaged detection, threshold 1.5 mA (value in tenths of a mA)
    <D ACK FINE 0>    back to standard detection (default after every restart)
    <D ACK ON>        diagnostics; adds FINE lines with resting current and the rise per check

The DCC-EX Throttle app sends these from the Programming tab (Fine mA field) and re-sends
them on every connect, because the setting is not stored in EEPROM.

## Uploading

1. Quit DCC-EX Throttle (it holds the USB port) and close the Serial Monitor.
2. Open `CommandStation_EX.ino` in the Arduino IDE, choose Arduino Mega 2560 and the port.
3. Upload. Then reopen the app and connect.

Note: this folder has no `config.h`, so the build uses the defaults in `config.example.h`
(STANDARD_MOTOR_SHIELD, no WiFi/Ethernet). If your board was set up differently, add your
`config.h` before uploading.
