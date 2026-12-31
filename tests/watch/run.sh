#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
sdk=$(bash build.sh --sdk)
bash tests/watch/build.sh

out="$PWD/bin/watch-tests"
# Some SDK versions return 1 after passing. Require a completed pass summary.
status=0
timeout 300 "$sdk/bin/monkeydo" "$out/Regression.prg" fenix847mm -t |
    tee "$out/results.txt" || status=$?
if [[ "$status" -gt 1 ]] || ! grep -q '^PASSED' "$out/results.txt"; then
    echo 'Watch tests did not complete successfully. See bin/watch-tests/results.txt.' >&2
    exit 1
fi
