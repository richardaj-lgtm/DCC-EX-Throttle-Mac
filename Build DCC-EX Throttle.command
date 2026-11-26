#!/bin/bash
# Double-click in Finder to build the app. Output is also saved to build.log.
cd "$(dirname "$0")"
./build_app.sh 2>&1 | tee build.log
if [ "${PIPESTATUS[0]}" -eq 0 ]; then
  echo "BUILD OK" >> build.log
  open "build/DCC-EX Throttle.app"
else
  echo "BUILD FAILED" >> build.log
fi
echo; read -n 1 -s -r -p "Press any key to close this window"
