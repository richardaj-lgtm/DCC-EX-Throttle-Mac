#!/bin/bash
# Builds "DCC-EX Throttle.app" into ./build using swiftc directly (no Swift Package Manager,
# so a mismatched Command Line Tools PackageDescription library does not matter).
# Needs Xcode or the Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

SDK="$(xcrun --sdk macosx --show-sdk-path)"
TARGET="$(uname -m)-apple-macosx13.0"
OBJ="build/obj"
mkdir -p "$OBJ"

echo "Compiler: $(xcrun swiftc --version 2>&1 | head -1)"
echo "SDK:      $SDK"
echo

echo "Compiling DCCEXCore…"
xcrun swiftc -parse-as-library -O -wmo -target "$TARGET" -sdk "$SDK" \
  -module-name DCCEXCore -emit-module -emit-module-path "$OBJ/DCCEXCore.swiftmodule" \
  -emit-library -static -o "$OBJ/libDCCEXCore.a" \
  Sources/DCCEXCore/*.swift

echo "Compiling DCC-EX Throttle…"
xcrun swiftc -parse-as-library -O -wmo -target "$TARGET" -sdk "$SDK" \
  -module-name DCCEXThrottle -I "$OBJ" -L "$OBJ" -lDCCEXCore \
  Sources/DCCEXThrottle/*.swift -o "$OBJ/DCCEXThrottle"

APP="build/DCC-EX Throttle.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OBJ/DCCEXThrottle" "$APP/Contents/MacOS/DCCEXThrottle"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature: enough for your own Mac, and needed for the local-network permission prompt.
codesign --force --sign - --timestamp=none "$APP"

echo
echo "Built: $(pwd)/$APP"
