#!/bin/bash
# Double-click in Finder. Compiles ~/Documents/Arduino/CommandStation_EX (with the FINE ACK change)
# and uploads it to the command station on USB. Everything is also written to upload.log.
cd "$(dirname "$0")"
exec > >(tee upload.log) 2>&1

SKETCH="$HOME/Documents/Arduino/CommandStation_EX"
TOOLS="$(pwd)/tools"
CLI="$TOOLS/arduino-cli"
CLI_URL="https://github.com/arduino/arduino-cli/releases/download/v1.1.1/arduino-cli_1.1.1_macOS_ARM64.tar.gz"
[ "$(uname -m)" = "x86_64" ] && CLI_URL="https://github.com/arduino/arduino-cli/releases/download/v1.1.1/arduino-cli_1.1.1_macOS_64bit.tar.gz"

finish() { echo; read -n 1 -s -r -p "Press any key to close this window"; echo; exit "$1"; }
fail() { echo; echo "STOPPED: $1"; echo "UPLOAD NOT DONE" ; finish 1; }

echo "=== Upload EX-CommandStation (FINE ACK) ==="
date
[ -f "$SKETCH/CommandStation_EX.ino" ] || fail "Can't find $SKETCH/CommandStation_EX.ino"
grep -q "FINE ACK" "$SKETCH/DCCACK.cpp" || fail "DCCACK.cpp doesn't contain the FINE ACK change"

# 1. Free the USB port: quit the throttle app if it's running (it stops its locos on quit).
if pgrep -x DCCEXThrottle >/dev/null; then
  echo "Closing DCC-EX Throttle so the USB port is free…"
  osascript -e 'tell application "DCC-EX Throttle" to quit' >/dev/null 2>&1
  sleep 2
  pgrep -x DCCEXThrottle >/dev/null && fail "DCC-EX Throttle is still running – quit it (⌘Q) and run this again."
fi

# 2. Find the command station's port.
PORTS=( $(ls /dev/cu.usbmodem* /dev/cu.usbserial* /dev/cu.wchusbserial* /dev/cu.SLAB* 2>/dev/null) )
[ ${#PORTS[@]} -eq 0 ] && fail "No USB serial port found. Is the Arduino plugged in?"
if [ ${#PORTS[@]} -eq 1 ]; then
  PORT="${PORTS[0]}"
else
  echo "More than one USB serial port:"
  for i in "${!PORTS[@]}"; do echo "  $((i+1))) ${PORTS[$i]}"; done
  read -r -p "Type the number of the command station's port: " n
  PORT="${PORTS[$((n-1))]}"
  [ -n "$PORT" ] || fail "No port chosen."
fi
echo "Port: $PORT"
lsof "$PORT" >/dev/null 2>&1 && fail "$PORT is in use by another program (Serial Monitor, JMRI…). Close it and try again."

# 3. Ask the command station what it is (it restarts when the port opens and prints a banner).
echo "Asking the command station what it is…"
BANNER_FILE="$(mktemp)"
exec 3<>"$PORT"
stty -f "$PORT" 115200 cs8 -cstopb -parenb raw -echo 2>/dev/null
cat <&3 > "$BANNER_FILE" &
CATPID=$!
sleep 5
printf '<s>\n' >&3
sleep 2
kill $CATPID 2>/dev/null; wait $CATPID 2>/dev/null
exec 3>&-
BANNER="$(tr -d '\r' < "$BANNER_FILE" | grep -o '<iDCC-EX[^>]*>' | head -1)"
rm -f "$BANNER_FILE"
[ -n "$BANNER" ] || fail "The command station didn't answer on $PORT at 115200 baud. Unplug/replug it and try again."
echo "It says: $BANNER"
BOARD="$(echo "$BANNER" | awk -F' / ' '{print $2}')"
SHIELD="$(echo "$BANNER" | awk -F' / ' '{print $3}' | sed 's/ G-.*//; s/>$//')"
echo "Board:  $BOARD"
echo "Shield: $SHIELD"
case "$BOARD" in
  MEGA) FQBN="arduino:avr:mega" ;;
  *) fail "This script is set up for an Arduino Mega; your board reports '$BOARD'. Send me upload.log." ;;
esac
if [ ! -f "$SKETCH/config.h" ] && [ "$SHIELD" != "STANDARD_MOTOR_SHIELD" ]; then
  fail "Your board is configured for '$SHIELD', but there's no config.h in CommandStation_EX, so this build would switch it to STANDARD_MOTOR_SHIELD. Send me upload.log and I'll make a matching config.h."
fi

# 4. Get the Arduino command-line tools (first run only, about 150 MB including the Mega compiler).
#    Uses a private Arduino folder in ./tools, so any old Arduino IDE setup in ~/Library/Arduino15
#    is neither used nor changed.
if [ ! -x "$CLI" ]; then
  echo "Downloading arduino-cli…"
  mkdir -p "$TOOLS"
  curl -fsSL "$CLI_URL" | tar xz -C "$TOOLS" arduino-cli || fail "Couldn't download arduino-cli."
fi
CFG="$TOOLS/arduino-cli.yaml"
cat > "$CFG" <<YAML
directories:
  data: $TOOLS/arduino15
  downloads: $TOOLS/arduino15/staging
  user: $TOOLS/arduino-user
YAML
A() { "$CLI" --config-file "$CFG" "$@"; }
A version

# The Mega compiler and uploader from Arduino are Intel (x86_64) programs: on Apple silicon they need Rosetta.
if [ "$(uname -m)" = "arm64" ] && ! arch -x86_64 /usr/bin/true 2>/dev/null; then
  echo
  echo "The Arduino Mega compiler needs Rosetta (Apple's Intel translator), which isn't installed."
  read -r -p "Install Rosetta now? It may ask for your Mac password. [y/N] " yn
  case "$yn" in
    [Yy]*) softwareupdate --install-rosetta --agree-to-license || fail "Rosetta didn't install." ;;
    *) fail "Rosetta is needed to compile for the Mega." ;;
  esac
  arch -x86_64 /usr/bin/true 2>/dev/null || fail "Rosetta still isn't working."
fi

if ! A core list 2>/dev/null | grep -q '^arduino:avr .*1\.8\.8'; then
  echo "Installing the Arduino AVR (Mega) package 1.8.8 – first run only, a few minutes…"
  A core update-index || fail "Couldn't update the Arduino board index."
  A core install arduino:avr@1.8.8 || fail "Couldn't install the Arduino AVR package."
fi

# 5. Confirm, compile and upload.
echo
echo "Ready to upload the FINE ACK firmware to the $BOARD on $PORT."
echo "Track power will go off while it restarts. Nothing else is changed."
read -r -p "Press Return to upload, or close this window to cancel. " _
echo "Compiling and uploading…"
A compile -b "$FQBN" --upload -p "$PORT" "$SKETCH" || fail "Compile or upload failed – see the messages above."

echo
echo "UPLOAD OK"
echo "Reopen DCC-EX Throttle, connect by USB, and the Programming tab should say 'FINE ACK firmware fitted'."
finish 0
