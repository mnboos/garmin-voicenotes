#!/usr/bin/env bash
set -euo pipefail

if [[ ! -x "$CONNECTIQ_SDK/bin/simulator" || ! -x "$CONNECTIQ_SDK/bin/monkeyc" ]]; then
    echo 'Put the extracted Linux x86-64 Connect IQ SDK in the sdk directory of the Garmin files mount.' >&2
    exit 1
fi
if [[ ! -d /opt/connectiq/Devices/fenix847mm ]]; then
    echo 'Put the SDK Manager Devices directory (including fenix847mm) in the Garmin files mount.' >&2
    exit 1
fi

garmin_home="$HOME/.Garmin/ConnectIQ"
mkdir -p "$garmin_home"
ln -sfn /opt/connectiq/Devices "$garmin_home/Devices"
if [[ -d /opt/connectiq/Fonts ]]; then
    ln -sfn /opt/connectiq/Fonts "$garmin_home/Fonts"
fi
printf '%s\n' "$CONNECTIQ_SDK" > "$garmin_home/current-sdk.cfg"
if [[ ! -s "$DEVELOPER_KEY" ]]; then
    (umask 077; openssl genrsa 4096 2>/dev/null |
        openssl pkcs8 -topk8 -inform PEM -outform DER -nocrypt -out "$DEVELOPER_KEY")
fi

Xvfb "$DISPLAY" -screen 0 1280x1024x24 -nolisten tcp -noreset &
display_pid=$!
trap 'kill "$display_pid" ${simulator_pid:+"$simulator_pid"} 2>/dev/null || true' EXIT
trap 'exit 0' TERM INT

for ((attempt = 0; attempt < 50; attempt++)); do
    xdpyinfo >/dev/null 2>&1 && break
    sleep 0.1
done
if ! xdpyinfo >/dev/null 2>&1; then
    echo "Virtual display $DISPLAY did not start." >&2
    exit 1
fi

cd "$CONNECTIQ_SDK/bin"
./simulator &
simulator_pid=$!
wait -n "$display_pid" "$simulator_pid"
