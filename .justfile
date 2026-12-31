set dotenv-load
set windows-shell := ["powershell.exe", "-NoProfile", "-Command"]

default:
    @just --list

[doc("Build bin/Voicenotes.prg for a device, optionally with private settings.")]
[group('garmin')]
[windows]
garmin-build-app settings="" device="fenix847mm" channel="release":
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 {{ if settings == "" { "" } else { "-SettingsFile " + quote(settings) } }} -Device {{ quote(device) }} -Channel {{ quote(channel) }}

[doc("Build bin/Voicenotes.prg for a device, optionally with private settings.")]
[group('garmin')]
[unix]
garmin-build-app settings="" device="fenix847mm" channel="release":
    bash build.sh --device {{ quote(device) }} --channel {{ quote(channel) }} {{ quote(settings) }}

[doc("Install over USB. Defaults to beta for the fenix 8 AMOLED 47/51 mm.")]
[group('garmin')]
[windows]
garmin-install-usb device="fenix847mm" channel="beta" settings="":
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File install-usb.ps1 -Device '{{ replace(device, "'", "''") }}' -Channel '{{ replace(channel, "'", "''") }}' {{ if settings == "" { "" } else { "-SettingsFile '" + replace(settings, "'", "''") + "'" } }}

[doc("Build a release or beta store package without private settings.")]
[group('garmin')]
[windows]
garmin-package channel="release":
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Package -Channel {{ quote(channel) }}

[doc("Build a release or beta store package without private settings.")]
[group('garmin')]
[unix]
garmin-package channel="release":
    bash build.sh --package --channel {{ quote(channel) }}

[doc("Build the public Voicenotes package; does not publish it.")]
[group('garmin')]
garmin-release: garmin-package

[doc("Build and run Voicenotes. Start the simulator first.")]
[group('garmin')]
[windows]
garmin-run settings="" device="fenix847mm" channel="release":
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 {{ if settings == "" { "" } else { "-SettingsFile " + quote(settings) } }} -Device {{ quote(device) }} -Channel {{ quote(channel) }} -Run

[doc("Build and run Voicenotes. Start the simulator first.")]
[group('garmin')]
[unix]
garmin-run settings="" device="fenix847mm" channel="release":
    bash build.sh --device {{ quote(device) }} --channel {{ quote(channel) }} --run {{ quote(settings) }}

[doc("Open the Connect IQ simulator or bring its window forward.")]
[group('garmin')]
[windows]
garmin-simulator:
    $windows = New-Object -ComObject WScript.Shell; if ($windows.AppActivate('CIQ Simulator')) { exit 0 }; $sdk = powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -PrintSdk; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }; $bin = Join-Path $sdk 'bin'; $sim = Start-Process -FilePath (Join-Path $bin 'simulator.exe') -WorkingDirectory $bin -WindowStyle Normal -PassThru; for ($i = 0; $i -lt 30; $i++) { if ($sim.HasExited) { throw "Connect IQ simulator exited during startup (code $($sim.ExitCode))." }; if ($windows.AppActivate($sim.Id)) { exit 0 }; Start-Sleep -Milliseconds 500 }; throw 'The Connect IQ simulator started but no window appeared within 15 seconds.'

[doc("Start the selected Connect IQ SDK's simulator.")]
[group('garmin')]
[unix]
garmin-simulator:
    "$(bash build.sh --sdk)/bin/connectiq" &

[doc("Start the Garmin simulator in Docker with a virtual display.")]
[group('garmin')]
garmin-simulator-headless:
    docker compose -f compose.dev.yaml up -d --build --wait garmin-simulator

[doc("Launch simulator.exe with a native Windows command line.")]
[group('garmin')]
[windows]
garmin-simulator-native arguments:
    $sdk = powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -PrintSdk; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }; $bin = Join-Path $sdk 'bin'; $sim = Start-Process -FilePath (Join-Path $bin 'simulator.exe') -WorkingDirectory $bin -ArgumentList '{{ replace(arguments, "'", "''") }}' -Wait -PassThru; exit $sim.ExitCode

[doc("Compile installed device profiles into a verification package.")]
[group('garmin')]
[windows]
garmin-check:
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File verify-devices.ps1

[doc("Build and run the watch demo with the sample WAV fixture.")]
[group('garmin')]
[private]
[unix]
garmin-run-fixture:
    bash build.sh --simulator --run

[doc("Build bin/Voicenotes.prg for Android companion testing.")]
[group('garmin')]
[private]
[unix]
garmin-build-companion settings="" device="fenix847mm":
    bash build.sh --device {{ quote(device) }} {{ quote(settings) }}

[doc("Build the Android debug inbox APK.")]
[group('android')]
[private]
[unix]
android-build:
    VOICENOTES_ANDROID_OUTPUT_DIR="$PWD/bin/android" just --justfile "${VOICENOTES_COMPANION_DIR:-$HOME/src/garmin-voicenotes-companion}/.justfile" android-build

[doc("Build a signed APK for the physical Android companion.")]
[group('android')]
[private]
[unix]
android-beta:
    VOICENOTES_ANDROID_OUTPUT_DIR="$PWD/bin/android" just --justfile "${VOICENOTES_COMPANION_DIR:-$HOME/src/garmin-voicenotes-companion}/.justfile" android-beta

[doc("Install and open the beta or tethered demo on a running emulator.")]
[group('android')]
[private]
[unix]
android-preview mode="beta" serial="":
    VOICENOTES_ANDROID_OUTPUT_DIR="$PWD/bin/android" just --justfile "${VOICENOTES_COMPANION_DIR:-$HOME/src/garmin-voicenotes-companion}/.justfile" android-preview {{ quote(mode) }} {{ quote(serial) }}

[doc("Verify Android inbox storage, interrupted writes, and receipt retries.")]
[group('test')]
[private]
[unix]
test-android-storage:
    just --justfile "${VOICENOTES_COMPANION_DIR:-$HOME/src/garmin-voicenotes-companion}/.justfile" test-android-storage

[doc("Test the watch's replies to the Android companion. Starts the simulator if needed.")]
[group('test')]
[unix]
test-phone-sync device="fenix847mm":
    bash tests/phone/run.sh {{ quote(device) }}

[doc("Build and run phone sync tests. Start garmin-simulator first.")]
[group('test')]
[windows]
test-phone-sync device="fenix847mm":
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -TestSuite phone -Device {{ quote(device) }} -Run

[doc("Build and run watch regression tests. Start garmin-simulator first.")]
[group('test')]
[windows]
test-watch device="fenix847mm":
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -TestSuite watch -Device {{ quote(device) }} -Run

[doc("Run the server-off fēnix 8 to Android emulator acceptance suite on macOS.")]
[group('test')]
[private]
[macos]
test-simulator serial="":
    python3 tests/simulator/run.py {{ if serial == "" { "" } else { "--serial " + quote(serial) } }}

[doc("Run the Garmin-to-Android acceptance suite and boot an Android emulator if needed.")]
[group('test')]
[windows]
test-simulator avd="Small_Phone" serial="":
    uv run --no-project tests/simulator/run.py {{ if serial == "" { "" } else { "--serial " + quote(serial) } }} --avd {{ quote(avd) }}

[doc("Run the Garmin-to-Android acceptance suite with both simulators headless.")]
[group('test')]
[windows]
test-e2e-headless $avd="Small_Phone" $serial="":
    $env:VOICENOTES_ANDROID_AVD = $env:avd; $env:ANDROID_SERIAL = $env:serial; uv run --no-project tests/simulator/run.py --headless

[doc("Run the Garmin-to-Android acceptance suite with both simulators headless.")]
[group('test')]
[unix]
test-e2e-headless $avd="Small_Phone" $serial="":
    VOICENOTES_ANDROID_AVD="$avd" ANDROID_SERIAL="$serial" python3 tests/simulator/run.py --headless

[doc("Run the Garmin-to-Android suite and require delivery while the watch app is closed.")]
[group('test')]
[windows]
test-simulator-background avd="Small_Phone" serial="":
    uv run --no-project tests/simulator/run.py --require-background {{ if serial == "" { "" } else { "--serial " + quote(serial) } }} --avd {{ quote(avd) }}

[doc("Run the simulator suite and require delivery while the watch app is exited.")]
[group('test')]
[private]
[macos]
test-simulator-background serial="":
    python3 tests/simulator/run.py --require-background {{ if serial == "" { "" } else { "--serial " + quote(serial) } }}

[doc("Boot the Android virtual phone. Run in a separate terminal.")]
[group('android')]
[private]
[macos]
android-emulator avd="Medium_Phone_API_37.0":
    "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}/emulator/emulator" -avd {{ quote(avd) }}

[doc("Render the docs and preview them in the browser with live reload.")]
[group('docs')]
docs-preview:
    quarto preview docs

[doc("Format the Monkey C source with Prettier. Run `npm install` once first.")]
[group('lint')]
format:
    npm run format

[doc("Check Monkey C formatting without changing files.")]
[group('lint')]
lint:
    npm run lint
