#!/usr/bin/env bash
# Run the watch tests in a headless simulator inside a clean Ubuntu 22.04 container.
set -euo pipefail
cd "$(dirname "$0")/../.."
export DEBIAN_FRONTEND=noninteractive DISPLAY=:99 LIBGL_ALWAYS_SOFTWARE=1
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
    ca-certificates fonts-dejavu-core libasound2 libcurl4 libgl1-mesa-dri libglu1-mesa libjpeg8 \
    libusb-1.0-0 libwebkit2gtk-4.0-37 openjdk-17-jre-headless openssl python3 xvfb >/dev/null

export DEVELOPER_KEY=/tmp/developer_key.der
openssl genrsa 4096 2>/dev/null | openssl pkcs8 -topk8 -inform PEM -outform DER -nocrypt -out "$DEVELOPER_KEY"
bash tests/watch/build.sh

Xvfb "$DISPLAY" -screen 0 1280x1024x24 -nolisten tcp >/dev/null 2>&1 &
sleep 2
(cd "$CONNECTIQ_SDK/bin" && exec ./simulator) >/tmp/simulator.log 2>&1 &
for _ in $(seq 1 60); do
    (exec 3<>/dev/tcp/127.0.0.1/1234) 2>/dev/null && break
    sleep 1
done
sleep 5

# monkeydo can exit with 1 after passing tests, so read the summary instead.
out=bin/watch-tests
timeout 300 "$CONNECTIQ_SDK/bin/monkeydo" "$out/Regression.prg" fenix847mm -t | tee "$out/results.txt" || true
grep -q '^PASSED' "$out/results.txt" || {
    echo 'Watch tests did not pass.' >&2
    tail -n 20 /tmp/simulator.log >&2
    exit 1
}
