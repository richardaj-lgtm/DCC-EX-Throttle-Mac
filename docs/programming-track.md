# Reading decoders on the programming track

A decoder answers each question on the programming track by briefly running its motor. The command
station counts that as an acknowledgement (ACK) when the current rises far enough, for long enough.
Most read failures come from decoders whose ACK does not fit the standard test. The app's ACK
diagnostics show which part of the test failed, and the settings below fix the cases found so far.

## Steps

1. Put one loco on the programming track and connect the app (USB or network).
2. Open the **Programming** tab and turn on **Show ACK diagnostics**. Diagnostics come over USB only.
3. Press **Read address**.
4. Read the orange verdict box under the diagnostics switch. It says what failed and offers
   **Use suggested settings** when changing a setting would help.
5. Read again after any change. A read is right only when its final whole-value check also passes:
   the Console shows `VB cv=1 value=n` followed by an ACK line, and the app shows **Loco address: n**.

Fine mA needs the FINE ACK firmware (`firmware/fine_ack.patch`). When it is fitted, the Programming
tab says **FINE ACK firmware fitted** in green.

## Settings that worked

| Decoder | What the diagnostics showed | Settings |
| --- | --- | --- |
| Ordinary decoder and motor | Current rises 60 mA or more for 2–20 ms | Firmware defaults: Limit 50 mA, Min 2000 µs, Max 20000 µs, Fine mA blank |
| Dapol, factory-fitted decoder | Rise of 15–20 mA, pulsed, so the standard test saw fragments about 116 µs long. Averaged, a real ACK lasts 2.7–3.2 ms; a "no" gives a bump of similar size lasting 1.2–1.4 ms | **Fine 10.5 mA**, Min 2000 µs, Max 20000 µs, Retry 4. Address read and verified |
| LaisDCC with a micro coreless motor | Rise of 1–3 mA, about one step of the standard shield's current reading | Fine 1.5–2.0 mA (not yet confirmed), or the fixes below |

The settings are shared by every loco, so change Fine mA when you swap between very different decoders.

## Choosing the fine threshold

- **Every check counts as an ACK.** A read always contains some "no" answers, so noise is getting
  through. Raise Fine mA to about half the strongest rise shown. At 2.0 mA the Dapol read as 0.
- **No check counts as an ACK.** The threshold is above the decoder's pulse. Lower it to about 60% of
  the strongest rise.
- **A mix of ACK and no-ACK.** This is what a working read looks like. The verdict says whether the
  two groups are clearly separated, by size or by pulse length. If they overlap, set Retry to 4 and
  clean the wheels and track.

## When it still fails

- **Load resistor.** For a micro motor, put a 220 Ω, 1 W resistor across the decoder's motor leads
  while programming. Each ACK then draws about 60 mA. Remove it before running the loco.
- **Programming on the main.** The POM section writes CVs to a loco anywhere on the main without an ACK.
  There is no read-back, so check by driving.
- **Programming track booster.** A commercial unit between the programming output and the track
  amplifies weak ACKs.

## Things to know

- A write's success message relies on the same ACK test. A write reported before the settings were
  right may not have happened: read the value back after changing settings. On the Dapol, an earlier
  "Address written: 113" turned out to be wrong, and the decoder still held 5.
- Over USB the app sends one command every 60 ms, because a burst overflows the Mega's 64-byte receive
  buffer and garbles the later commands. When typing commands in the Console, send them one at a time.
- A Mega restarts each time the USB port opens. The app re-sends the ACK settings on every connect,
  because the command station forgets them.
