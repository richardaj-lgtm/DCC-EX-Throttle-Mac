# DCC-EX Throttle for Mac

A native macOS (SwiftUI) throttle for an [EX-CommandStation](https://github.com/DCC-EX/CommandStation-EX),
connected by USB cable or over WiFi/Ethernet. It speaks the DCC-EX native protocol as implemented in
EX-CommandStation 5.4.10.

The `firmware/` folder holds two optional changes to the command station itself: averaged ACK detection
for decoders driving micro coreless motors, and EXRAIL set-up for trackside lighting on a second motor
shield.

## What the app does

| Area | Commands used |
|---|---|
| Up to four throttles: speed (126 steps), direction, stop, emergency stop | `<t cab speed dir>`, `<t cab>` to sync |
| Functions F0–F28, named from the EXRAIL roster; `*` entries are momentary (hold) | `<F cab fn 1/0>`, `<JR>`, `<JR id>` |
| Power for Main, Prog, Join, all off; per-track power | `<1 MAIN>`, `<1 PROG>`, `<1 JOIN>`, `<0>`, `<1 A>` |
| Emergency stop everything (Esc or the red button) | `<!>` |
| Turnouts with EXRAIL descriptions | `<JT>`, `<JT id>`, `<T id 0/1>`, `<H id state>` |
| Routes and automations (automations take the active throttle's loco) | `<JA>`, `<JA id>`, `</START id>`, `</START cab id>`, `<jB>` |
| Lighting tab: circuits and scenes numbered 9000–9999 | turnouts and routes, Thrown = on |
| Track modes and live current against the trip limit | `<=>`, `<JG>`, `<JI>` every 2 s |
| Programming track: read/write address and CVs; POM on the main | `<R>`, `<W addr>`, `<R cv>`, `<W cv val>`, `<w cab cv val>` |
| ACK diagnostics with a plain-English verdict on why a read failed; ACK tuning re-sent on every connect | `<D ACK ON>`, `<D ACK LIMIT/MIN/MAX/RETRY/FINE n>` |
| Console showing all traffic, and a box to send any command | — |

Speed, function, turnout, lighting and power changes stay in step with other throttles (Engine Driver,
WebThrottle, JMRI) through the command station's broadcasts.

Keyboard: ⌘↑ / ⌘↓ speed, ⌘← / ⌘→ direction, ⌘. stop, ⌘0–⌘9 functions, ⌘] next throttle,
Esc emergency stop all, ⇧⌘P / ⇧⌘O track power on / off.

## Build

Needs macOS 13 or later and Xcode or the Command Line Tools (`xcode-select --install`).

Double-click **Build DCC-EX Throttle.command**, or in Terminal:

```
./build_app.sh
open "build/DCC-EX Throttle.app"
```

The script compiles with `swiftc` directly rather than Swift Package Manager, so it also works when the
Command Line Tools' Package Manager libraries are out of step with the compiler. `swift test` runs the
protocol tests where Package Manager works (they also run on Linux).

## Connect

- **USB cable:** pick the port (`/dev/cu.usbmodem…`, or `usbserial…`/`wchusbserial…` on clone boards).
  115200 baud. Close the Arduino IDE Serial Monitor first. A Mega or Uno restarts when the port opens,
  and the app waits for its start-up banner. Commands go one every 60 ms, because a burst overflows the
  Mega's 64-byte receive buffer; stops and power-off go first.
- **Network:** TCP port 2560. A WiFi command station advertises itself as a WiThrottle service and is
  listed automatically; otherwise type its IP address. macOS asks once for local network access.

The app remembers the last connection and reconnects on launch and after a dropout.

## Reading decoders

If **Read address** fails, see [Reading decoders on the programming track](docs/programming-track.md):
how to read the ACK diagnostics, the settings that worked for ordinary, Dapol and micro-motor decoders,
and how to choose the fine threshold.

## Firmware changes (optional)

Both are for EX-CommandStation 5.4.10 on an Arduino Mega with the standard Arduino Motor Shield.

- **`fine_ack.patch` – FINE ACK.** Adds `<D ACK FINE n>` (threshold in tenths of a mA). It averages
  current samples in blocks of 16, so a 1–3 mA acknowledgement from a micro coreless motor can be
  detected where the standard 50 mA test cannot. Off by default; with it off, the firmware behaves exactly
  as 5.4.10. Apply it in the sketch folder with `patch -p1 < fine_ack.patch`. Details in
  [`firmware/FINE_ACK.md`](firmware/FINE_ACK.md).
- **`myAutomation.h` – trackside lighting.** Two lighting circuits on a second motor shield stacked on
  top, its enable inputs wired to Mega pins D22 and D23. Each circuit is a `VIRTUAL_TURNOUT`
  (9001, 9002) with `ONTHROW`/`ONCLOSE` handlers, plus two scene routes. Copy it into the sketch folder.
  The second shield needs eight header pins bent out and six jumper leads: see the comments in the file.

**Upload FINE ACK firmware.command** compiles and uploads `~/Documents/Arduino/CommandStation_EX` with a
private copy of `arduino-cli` and the Arduino AVR package 1.8.8 (Intel builds, so Apple silicon needs
Rosetta). It checks the board and motor shield the command station reports before uploading, and asks
before it writes.

## Try it without a layout

```
python3 tools/mock_command_station.py --advertise
```

starts a pretend command station on port 2560 with a roster, turnouts, routes, two lighting circuits,
programming-track replies and current readings, and advertises it so the app finds it as "Mock DCC-EX".

## Status

Used with an Arduino Mega 2560 (Elegoo) and the standard motor shield, by USB: connecting, track
power, programming-track ACK diagnostics, the FINE ACK firmware upload, and a verified address read from
a Dapol factory-fitted decoder with FINE ACK at 10.5 mA (its pulsed ACK defeats the standard detector).
Not yet confirmed on real hardware: driving on the main, FINE ACK reads from a micro coreless motor
decoder, and the Lighting tab with the lighting firmware (compiled and checked against the pretend
command station only).

## Code

- `Sources/DCCEXCore` – protocol framing, parser, command encoder, layout state and ACK analysis.
  No UI code; covered by `swift test`.
- `Sources/DCCEXThrottle` – the SwiftUI app, the Network.framework TCP link and the USB serial link.
- `tools/mock_command_station.py` – the pretend command station.
- `firmware/` – the command-station changes.

## Licence

GPL-3.0, the same licence as EX-CommandStation, which the firmware changes modify.
