#!/usr/bin/env python3
"""
Exercise the watch simulator and Garmin's tethered SDK on an Android AVD.
"""
import argparse
import contextlib
import hashlib
import os
from pathlib import Path
import re
import select
import signal
import shutil
import socket
import subprocess
import sys
import threading
import time
from typing import TYPE_CHECKING
import uuid
import xml.etree.ElementTree as ET

if TYPE_CHECKING:
    from collections.abc import Callable

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = "ch.voicenotes.inbox.e2e"
ACTIVITY = PACKAGE + "/ch.voicenotes.inbox.InboxActivity"
BACKGROUND_WINDOW_SECONDS = 25
WINDOWS = sys.platform == "win32"
COMPOSE = ("docker", "compose", "-f", "compose.dev.yaml")
GARMIN_SERVICE = "garmin-simulator"
SDK_IN_CONTAINER = "/opt/connectiq/sdk"


def container_path(path):
    return "/workspace/" + path.relative_to(ROOT).as_posix()
SIZE = 32044
SHA256 = "953ea453dce7245c7e2153012000d3bf686cee2b75cc6d30f60da90812b64022"


def run(*args, check=True, env=None, timeout=90):
    result = subprocess.run(args, cwd=ROOT, env=env, capture_output=True, timeout=timeout)
    if check and result.returncode:
        raise RuntimeError(f"{args[0]} failed: {result.stderr.decode(errors='replace') or result.stdout.decode(errors='replace')}")
    return result


def wait_for(label, probe, seconds=35):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        value = probe()
        if value:
            return value
        time.sleep(0.2)
    raise RuntimeError(f"Timed out waiting for {label}")


def start_headless_garmin(output, cleanup):
    project = "voicenotes-e2e-" + output.name
    compose = (*COMPOSE, "-p", project)
    cleanup.callback(run, *compose, "down", check=False, timeout=60)
    print("Starting an isolated headless Garmin simulator.", flush=True)
    run(*compose, "up", "-d", "--build", "--wait", "--wait-timeout", "90",
        GARMIN_SERVICE, timeout=600)
    address = run(*compose, "port", GARMIN_SERVICE, "17382").stdout.decode().strip()
    port = int(address.rsplit(":", 1)[1])
    log_path = output / "tether.log"
    with log_path.open("wb") as log:
        proxy = subprocess.Popen([*compose, "exec", "-T", "--interactive=false", GARMIN_SERVICE,
                                  "python3", "simulator/tether.py"], cwd=ROOT,
                                 stdout=log, stderr=subprocess.STDOUT)
    cleanup.callback(proxy.terminate)

    def proxy_ready():
        if proxy.poll() is not None:
            raise RuntimeError(f"Garmin tether relay exited. See {log_path}")
        return b"Listening for Garmin tether" in log_path.read_bytes()

    wait_for("headless Garmin tether relay", proxy_ready, 15)
    return compose, port


def listening(port):
    with socket.socket() as probe:
        probe.settimeout(0.3)
        return probe.connect_ex(("127.0.0.1", port)) == 0


def emulator_devices(adb):
    devices = run(adb, "devices").stdout.decode().splitlines()
    return dict(match.groups() for line in devices
                if (match := re.fullmatch(r"(emulator-\d+)\s+(\S+)", line)))


def select_emulator(adb, emulator, serial, avd, *, headless=False, cleanup=None):
    if serial and not re.fullmatch(r"emulator-\d+", serial):
        raise RuntimeError("--serial must name an Android emulator, for example emulator-5554.")
    devices = emulator_devices(adb)
    if serial:
        if serial not in devices:
            raise RuntimeError(f"Android emulator {serial} is absent. Omit --serial to boot an AVD.")
    elif len(devices) == 1 and not headless:
        serial = next(iter(devices))
    elif devices and not headless:
        raise RuntimeError(f"Multiple Android emulators are running: {', '.join(devices)}. Select one with --serial.")
    else:
        available = run(emulator, "-list-avds").stdout.decode().splitlines()
        if avd is None and len(available) == 1:
            avd = available[0]
        if avd not in available:
            choices = ", ".join(available) or "none installed"
            raise RuntimeError(f"Available Android virtual devices: {choices}. Select one with --avd.")
        print(f"Starting Android emulator {avd}.", flush=True)
        options = {"creationflags": subprocess.CREATE_NO_WINDOW} if WINDOWS else {"start_new_session": True}
        boot_args = ["-no-snapshot-load"] if WINDOWS else []
        if headless:
            boot_args = ["-no-window", "-no-snapshot", "-read-only", "-no-boot-anim",
                         "-memory", "3072", "-gpu", "swiftshader"]
        emulator_process = subprocess.Popen([emulator, "-avd", avd, *boot_args], cwd=ROOT,
                                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                            **options)
        if headless:
            cleanup.callback(emulator_process.terminate)

        def booted_serial():
            if emulator_process.poll() not in (None, 0):
                raise RuntimeError(f"Android emulator {avd} exited with code {emulator_process.returncode}")
            for candidate, state in emulator_devices(adb).items():
                if headless and candidate in devices:
                    continue
                if state == "device" and run(
                    adb, "-s", candidate, "emu", "avd", "name", check=False
                ).stdout.decode().splitlines()[:1] == [avd]:
                    return candidate
            return None

        serial = wait_for(f"Android emulator {avd} to connect", booted_serial, seconds=180)
        if headless:
            cleanup.callback(run, adb, "-s", serial, "emu", "kill", check=False, timeout=10)

    def android_ready():
        if emulator_devices(adb).get(serial) != "device":
            return False
        return run(adb, "-s", serial, "shell", "getprop", "sys.boot_completed",
                   check=False, timeout=10).stdout.strip() == b"1"

    wait_for(f"Android emulator {serial} to finish booting", android_ready, seconds=180)
    print(f"Using Android emulator {serial}.", flush=True)
    return serial


class Tether:
    """Relay the vendor's bytes unchanged. Drop only the Android socket on demand."""

    def __init__(self, port: int, *, garmin_port: int | None = None) -> None:
        self.port = port
        self.garmin_port = garmin_port
        self.closed = threading.Event()
        self.pause_phone = threading.Event()
        self.disconnect_watch = threading.Event()
        self.dropped = threading.Event()
        self.connected = threading.Event()
        self.pause_when: Callable[[], bool] | None = None
        self.pause_limit = 0
        self.pause_bytes = 0

    def pause_after_bytes(self, limit: int, when: "Callable[[], bool]") -> None:
        """
        Arm a byte limit that starts when the condition is met.
        """
        if limit <= 0:
            raise ValueError("The interruption byte limit must be positive")
        self.pause_limit = limit
        self.pause_bytes = 0
        self.pause_when = when

    def __enter__(self):
        self.listener = None
        if self.garmin_port is not None:
            self.thread = threading.Thread(target=self.serve, daemon=True)
            self.thread.start()
            return self
        self.listener = socket.socket()
        try:
            self.listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            self.listener.bind(("127.0.0.1", 7381))
            self.listener.listen(1)
            self.listener.settimeout(0.25)
        except BaseException:
            self.listener.close()
            raise
        self.thread = threading.Thread(target=self.serve, daemon=True)
        self.thread.start()
        return self

    def __exit__(self, *_):
        self.closed.set()
        self.thread.join(3)
        if self.listener is not None:
            self.listener.close()

    def serve(self):
        while not self.closed.is_set():
            if self.disconnect_watch.is_set():
                self.closed.wait(0.1)
                continue
            try:
                if self.listener is None:
                    watch = socket.create_connection(("127.0.0.1", self.garmin_port), timeout=0.25)
                    with contextlib.ExitStack() as pending:
                        pending.enter_context(watch)
                        if watch.recv(1) != b"\x01":
                            self.closed.wait(0.1)
                            continue
                        pending.pop_all()
                else:
                    watch, _ = self.listener.accept()
            except (TimeoutError, ConnectionRefusedError, ConnectionResetError):
                if self.listener is None:
                    self.closed.wait(0.1)
                continue
            with watch:
                watch.settimeout(0.3)
                self.connected.set()
                try:
                    self.relay(watch)
                except (ConnectionError, TimeoutError):
                    pass
                finally:
                    self.connected.clear()

    def relay(self, watch: socket.socket) -> None:
        phone: socket.socket | None = None
        try:
            while not self.closed.is_set() and not self.disconnect_watch.is_set():
                if self.pause_phone.is_set():
                    if phone is not None:
                        phone.close()
                        phone = None
                    self.dropped.set()
                elif phone is None:
                    try:
                        phone = socket.create_connection(("127.0.0.1", self.port), timeout=0.3)
                    except OSError:
                        time.sleep(0.2)
                        continue
                    self.dropped.clear()
                peers = [watch] if phone is None else [watch, phone]
                readable, _, _ = select.select(peers, [], [], 0.1)
                for source in readable:
                    payload = source.recv(16384)
                    if source is watch:
                        if not payload:
                            return
                        if phone is not None:
                            phone.sendall(payload)
                            if self.pause_when is not None and self.pause_when():
                                self.pause_bytes += len(payload)
                                if self.pause_bytes >= self.pause_limit:
                                    self.pause_when = None
                                    self.pause_phone.set()
                    elif payload:
                        watch.sendall(payload)
                    else:
                        phone.close()
                        phone = None
        finally:
            if phone is not None:
                phone.close()


class Suite:
    def __init__(self, adb, serial, sdk, output, openssl, *, compose=None):
        self.adb = (adb, "-s", serial)
        self.sdk = sdk
        self.output = output
        self.openssl = openssl
        self.watch_log = output / "watch.log"
        self.launches = []
        self.compose = compose

    def garmin_command(self, tool):
        if self.compose is not None:
            return (*self.compose, "exec", "-T", "--interactive=false", GARMIN_SERVICE,
                    f"{SDK_IN_CONTAINER}/bin/{tool}")
        return (self.sdk / "bin" / (tool + ".bat" if WINDOWS else tool),)

    def phone(self, *args, check=True):
        return run(*self.adb, *args, check=check)

    def phone_log(self):
        result = self.phone("logcat", "-d", "--pid=" + self.pid, "-s", "Voicenotes", "ConnectIQ-AdbConnection", "AndroidRuntime")
        log = result.stdout.decode(errors="replace")
        (self.output / "android.log").write_text(log)
        if "FATAL EXCEPTION" in log:
            raise RuntimeError("Android inbox crashed")
        return log

    def start_phone(self):
        print("Installing the isolated Android test app.", flush=True)
        self.phone("install", "-r", ROOT / "bin/android/Voicenotes-test.apk")
        if self.phone("shell", "pm", "clear", PACKAGE).stdout.strip() != b"Success":
            raise RuntimeError("Android could not clear the isolated test inbox")
        self.open_phone()

    def open_phone(self):
        launch = self.phone("shell", "am", "start", "-W", "-n", ACTIVITY)
        if b"Status: ok" not in launch.stdout:
            raise RuntimeError(launch.stdout.decode(errors="replace"))
        self.pid = wait_for("the test inbox process", lambda: self.phone(
            "shell", "pidof", PACKAGE, check=False).stdout.decode().strip())

    def build_watch(self):
        ET.register_namespace("iq", "http://www.garmin.com/xml/connectiq")
        manifest = ET.parse(ROOT / "manifest.xml")
        app = manifest.find("{*}application")
        app.set("id", "289786c524644eb48eb8f0554da01d7e")
        products = app.find("{*}products")
        for product in list(products):
            if product.get("id") != "fenix847mm":
                products.remove(product)
        manifest.write(self.output / "manifest.xml", encoding="utf-8")
        resources = self.output / "resources"
        shutil.copytree(ROOT / "resources", resources)
        strings = resources / "strings/strings.xml"
        tree = ET.parse(strings)
        tree.find("string[@id='Voicenotes']").text = "VNE2E"
        tree.write(strings, encoding="utf-8")
        headless = "true" if self.compose is not None else "false"
        (self.output / "RunId.mc").write_text(
            f'const TEST_RUN = "{uuid.uuid4().hex}";\nconst HEADLESS_TEST = {headless};\n'
        )
        jungle = self.output / "test.jungle"
        path = container_path if self.compose is not None else str
        jungle.write_text(
            "project.manifest = manifest.xml\n"
            f"base.sourcePath = {path(ROOT / 'src')};{path(ROOT / 'simulator')};{path(Path(__file__).resolve().parent)};RunId.mc\n"
            "base.resourcePath = resources\n"
            f"fenix847mm.resourcePath = $(base.resourcePath);{path(ROOT / 'launcher-icons/65')};{path(ROOT / 'resources-fenix8')}\n"
        )
        key = "/tmp/connectiq-developer.der" if self.compose is not None else self.output.parent / "test-key.der"
        if self.compose is None and not key.exists():
            run(self.openssl, "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:4096",
                "-out", self.output / "test-key.pem")
            run(self.openssl, "pkcs8", "-topk8", "-nocrypt", "-outform", "DER",
                "-in", self.output / "test-key.pem", "-out", key)
            (self.output / "test-key.pem").unlink()
        self.artifact = self.output / "VNE2E.prg"
        result = run(*self.garmin_command("monkeyc"), "-f", path(jungle),
                     "-o", path(self.artifact), "-y", key, "--typecheck", "3", "-w", "-r", "-d", "fenix847mm",
                     timeout=600)
        (self.output / "build.log").write_bytes(result.stdout + result.stderr)

    def launch_watch(self):
        artifact = container_path(self.artifact) if self.compose is not None else self.artifact
        options = {"creationflags": subprocess.CREATE_NO_WINDOW} if WINDOWS else {"start_new_session": True}
        pidfile = None
        command = (*self.garmin_command("monkeydo"), artifact, "fenix847mm")
        if self.compose is not None:
            pidfile = "/tmp/voicenotes-launch-" + uuid.uuid4().hex
            command = (*self.compose, "exec", "-T", "--interactive=false", GARMIN_SERVICE, "bash", "-c",
                       'set -m; pidfile=$1; shift; "$@" & pid=$!; '
                       'printf "%s\\n" "$pid" > "$pidfile"; wait "$pid"; status=$?; '
                       'rm -f -- "$pidfile"; exit "$status"',
                       "launch-watch", pidfile, f"{SDK_IN_CONTAINER}/bin/monkeydo", artifact, "fenix847mm")
        with self.watch_log.open("ab") as log:
            launch = subprocess.Popen(command,
                                      cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
                                      **options)
            self.launches.append((launch, pidfile))
        return launch

    def stop_launchers(self):
        for launch, pidfile in self.launches:
            if launch.poll() is None:
                # A stalled simulator can hang these commands. Never let cleanup hide the test's own error.
                with contextlib.suppress(subprocess.TimeoutExpired):
                    if pidfile is not None:
                        run(*self.compose, "exec", "-T", GARMIN_SERVICE, "bash", "-c",
                            'if read -r pid < "$1"; then kill -- "-$pid" 2>/dev/null || true; fi',
                            "stop-watch", pidfile, check=False, timeout=10)
                    elif WINDOWS:
                        run("taskkill.exe", "/PID", str(launch.pid), "/T", "/F", check=False, timeout=10)
                    else:
                        with contextlib.suppress(ProcessLookupError):
                            os.killpg(launch.pid, signal.SIGTERM)
                try:
                    launch.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    launch.kill()
                    launch.wait(timeout=5)
        self.launches.clear()

    def open_watch(self, phase):
        offset = len(self.watch_log.read_text(errors="replace")) if self.watch_log.exists() else 0
        attempts = 5 if phase == 3 else 3
        for attempt in range(attempts):
            self.launch_watch()
            try:
                return self.watch_ready(phase, offset, seconds=60 if self.compose is not None else 9)
            except RuntimeError:
                self.stop_launchers()
                if attempt == attempts - 1:
                    raise
                if phase == 3 and attempt == 0:
                    print("If the watch stays on the Garmin logo, quit and reopen the simulator. "
                          "The queued test note is preserved.", flush=True)
                print("Retrying after Garmin's app launcher stalled.", flush=True)
                time.sleep(2)

    def watch_event(self, pattern: str, start: int = 0) -> re.Match[str] | None:
        try:
            log = self.watch_log.read_text(errors="replace")
        except FileNotFoundError:
            return None
        return re.search("VN-E2E " + pattern, log[start:])

    def watch_ready(self, phase, start=0, seconds=25):
        return wait_for(f"watch phase {phase}", lambda: self.watch_event(
            rf"ready {phase} ([a-f0-9-]+)", start), seconds).group(1)

    def files(self):
        result = self.phone("shell", "run-as", PACKAGE, "ls", "files/inbox", check=False)
        return set(result.stdout.decode().split()) if result.returncode == 0 else set()

    def audio(self, note, partial=False):
        suffix = ".wav.part" if partial else ".wav"
        result = self.phone("shell", "-T", "run-as", PACKAGE, "cat", "files/inbox/" + note + suffix, check=False)
        return result.stdout if result.returncode == 0 else b""

    def verify_note(self, phase, note):
        def saved():
            return "Watch confirmed saved note " + note in self.phone_log()

        wait_for(f"Android save for note {phase}", saved, 55)
        wait_for(f"watch receipt {phase}", lambda: self.watch_event(rf"receipt {phase} {note}"))
        audio = self.audio(note)
        if len(audio) != SIZE or hashlib.sha256(audio).hexdigest() != SHA256:
            raise RuntimeError(f"Note {note} differs from the fixture")
        if note + ".wav.part" in self.files():
            raise RuntimeError(f"Partial file still exists for {note}")
        (self.output / f"note-{phase}.wav").write_bytes(audio)

    def simulator_keys(self, *keys: str) -> None:
        if self.compose is None:
            raise RuntimeError("Automatic simulator input requires headless mode")
        run(*self.compose, "exec", "-T", GARMIN_SERVICE,
            "bash", "simulator/send-keys.sh", *keys, timeout=20)

    def connect_tether(self, tether: Tether) -> None:
        if tether.connected.is_set():
            return
        if self.compose is None:
            print("In Garmin Simulator, choose adb Connection > Start.", flush=True)
        else:
            # Connection loss and Release can each open an SDK information dialog.
            self.simulator_keys("adb-release", "adb-start")
        wait_for("Garmin tether (adb Connection > Start)", tether.connected.is_set, 90)

    def confirm_pairing(self):
        watch_code = wait_for("watch pairing code", lambda: self.watch_event(r"pairing (\d{6})"), 60).group(1)
        expected = f"{watch_code[:3]} {watch_code[3:]}"
        hierarchy = "/data/local/tmp/voicenotes-pairing.xml"

        def matching_button():
            dump = self.phone("shell", "uiautomator", "dump", hierarchy, check=False)
            if dump.returncode != 0:
                return None
            xml = self.phone("exec-out", "cat", hierarchy, check=False).stdout
            if not xml:
                return None
            nodes = list(ET.fromstring(xml).iter("node"))
            message = next((node.get("text", "") for node in nodes
                            if node.get("resource-id") == "android:id/message"), "")
            code = re.search(r"\b\d{3} \d{3}\b", message)
            if code is None:
                return None
            if code.group() != expected:
                raise RuntimeError("The phone and watch pairing codes differ")
            for node in nodes:
                if node.get("text", "").casefold() == "codes match":
                    return re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
            return None

        x1, y1, x2, y2 = map(int, wait_for("Android pairing confirmation", matching_button, 60).groups())
        self.phone("shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))

    def exercise(self, tether: Tether, require_background: bool) -> None:
        disconnects = self.phone_log().count("End of input reached")
        tether.pause_after_bytes(8192, lambda: self.watch_event(r"queued 2 ") is not None)
        if self.compose is not None:
            self.connect_tether(tether)
        first = self.open_watch(1)
        self.connect_tether(tether)
        if self.compose is None:
            print("If a pairing code appears, confirm the matching code on both simulators.", flush=True)
        else:
            self.confirm_pairing()
        wait_for("Garmin ping/pong", lambda: "Garmin ping/pong verified" in self.phone_log(), 90)
        wait_for("first recording while pairing completes", lambda: self.audio(first), 90)
        self.verify_note(1, first)
        print("PASS 1/3 - WAV saved, played automatically, and acknowledged", flush=True)

        second = wait_for("second watch fixture", lambda: self.watch_event(r"queued 2 ([a-f0-9-]+)")).group(1)
        wait_for("relay to interrupt the second recording", tether.dropped.is_set, 30)
        wait_for("Android to detect the closed socket", lambda:
                 self.phone_log().count("End of input reached") > disconnects)
        saved = wait_for("persisted partial recording", lambda: self.audio(second, partial=True), 10)
        if not 0 < len(saved) < SIZE or self.audio(second):
            raise RuntimeError("Fault injection did not stop an incomplete transfer")
        if self.watch_event(rf"receipt 2 {second}"):
            raise RuntimeError("Watch acknowledged the incomplete transfer")
        if self.audio(first) != (self.output / "note-1.wav").read_bytes():
            raise RuntimeError("First inbox note changed during the interruption")
        (self.output / "android-before-restart.log").write_text(self.phone_log())
        self.phone("shell", "am", "force-stop", PACKAGE)
        self.open_phone()
        if self.audio(second, partial=True) != saved:
            raise RuntimeError("The committed partial bytes changed across Android restart")
        tether.pause_phone.clear()
        wait_for("Android to offer the interrupted note at the saved offset", lambda:
                 f"Offered {second} at {len(saved)}/{SIZE}" in self.phone_log(), 35)
        self.verify_note(2, second)
        if self.files() != {first + ".wav", second + ".wav"}:
            raise RuntimeError("Unexpected inbox files after reconnect")
        print(f"PASS 2/3 - resumed after Android restart at {len(saved)}/{SIZE} bytes with exactly one copy", flush=True)

        third = wait_for("watch to exit with a queued note", lambda:
                         self.watch_event(r"exiting ([a-f0-9-]+)")).group(1)
        wait_for("watch app shutdown", lambda: self.watch_event(rf"stopped 3 {third}"))
        if not tether.connected.is_set():
            self.connect_tether(tether)
        attempts = self.phone_log().count("Wrote ")
        wait_for("Android to request sync while the watch app is exited", lambda:
                 self.phone_log().count("Wrote ") > attempts or self.audio(third))
        deadline = time.monotonic() + BACKGROUND_WINDOW_SECONDS
        while time.monotonic() < deadline and not self.audio(third):
            time.sleep(0.5)
        if not tether.connected.is_set() and not self.audio(third):
            raise RuntimeError("Tether closed during the background observation")
        background = bool(self.audio(third))
        (self.output / "background.txt").write_text(("delivered" if background else "no delivery") + "\n")
        # Garmin may keep the idle app's tether route after System.exit.
        # Close it before monkeydo loads the app again.
        tether.disconnect_watch.set()
        wait_for("the Garmin tether to close", lambda: not tether.connected.is_set())
        self.stop_launchers()
        if self.compose is not None:
            self.simulator_keys("adb-release")
        if third != self.open_watch(3):
            raise RuntimeError("Queued note ID changed after reopening the watch app")
        tether.disconnect_watch.clear()
        self.connect_tether(tether)
        self.verify_note(3, third)
        if self.files() != {note + ".wav" for note in (first, second, third)}:
            raise RuntimeError("Unexpected inbox files after the app-exit test")
        if require_background and not background:
            raise RuntimeError("Garmin did not deliver the queued note while the watch app was exited")
        status = "background delivery" if background else "no background delivery, then verified foreground recovery"
        print(f"PASS 3/3 - {status}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", default=os.environ.get("ANDROID_SERIAL"))
    parser.add_argument("--avd", default=os.environ.get("VOICENOTES_ANDROID_AVD"),
                        help="Android virtual device to boot")
    parser.add_argument("--headless", action="store_true",
                        help="boot Android without a window and run Garmin in Docker")
    parser.add_argument("--require-background", action="store_true")
    args = parser.parse_args()
    if not WINDOWS and sys.platform != "darwin" and not (args.headless and sys.platform.startswith("linux")):
        parser.error("the desktop suite supports Windows and macOS; headless also supports Linux")
    if args.serial and not re.fullmatch(r"emulator-\d+", args.serial):
        parser.error("--serial must name an Android emulator, for example emulator-5554.")
    companion = Path(os.environ.get("VOICENOTES_COMPANION_DIR")
                     or (ROOT.parent if WINDOWS else Path.home() / "src")
                     / "garmin-voicenotes-companion").expanduser().resolve()
    companion_build = companion / "build-debug.sh"
    if not companion_build.is_file():
        parser.error(f"Android companion build script missing at {companion_build}. Set VOICENOTES_COMPANION_DIR.")
    if WINDOWS:
        default_android = Path(os.environ["LOCALAPPDATA"]) / "Android/Sdk"
    elif sys.platform == "darwin":
        default_android = Path.home() / "Library/Android/sdk"
    else:
        default_android = Path.home() / "Android/Sdk"
    android = Path(os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or default_android)
    adb = android / ("platform-tools/adb.exe" if WINDOWS else "platform-tools/adb")
    emulator = android / ("emulator/emulator.exe" if WINDOWS else "emulator/emulator")
    if listening(8787):
        parser.error("stop the local Voicenotes receiver on port 8787 before running the test")
    if WINDOWS:
        bash = Path(os.environ.get("VOICENOTES_BASH")
                    or Path(os.environ["ProgramFiles"]) / "Git/bin/bash.exe")
        openssl = shutil.which("openssl") or bash.parent.parent / "usr/bin/openssl.exe"
        sdk_command = ("powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass",
                       "-File", "build.ps1", "-PrintSdk")
    else:
        bash, openssl = "bash", "openssl"
        sdk_command = ("bash", "build.sh", "--sdk")
    output = ROOT / ".tools/simulator-tests" / (time.strftime("%Y%m%d-%H%M%S") + "-" + uuid.uuid4().hex[:6])
    output.mkdir(parents=True)
    print(f"Test artifacts: {output}", flush=True)
    with contextlib.ExitStack() as stack:
        if args.headless:
            compose, garmin_port = start_headless_garmin(output, stack)
            sdk = None
        else:
            compose, garmin_port = None, None
            sdk = Path(run(*sdk_command).stdout.decode().strip())
        serial = select_emulator(adb, emulator, args.serial, args.avd, headless=args.headless, cleanup=stack)
        if not args.headless and not listening(1234):
            subprocess.run(["just", "garmin-simulator"], cwd=ROOT, check=True, timeout=30)
            wait_for("the Garmin simulator on port 1234", lambda: listening(1234))

        suite = Suite(adb, serial, sdk, output, openssl, compose=compose)
        existing_forward = f"{serial} tcp:7381 tcp:7381"
        forwards = suite.phone("forward", "--list").stdout.decode().splitlines()
        if not args.headless and existing_forward in forwards:
            suite.phone("forward", "--remove", "tcp:7381")
            stack.callback(suite.phone, "forward", "--no-rebind", "tcp:7381", "tcp:7381", check=False)
        port = int(suite.phone("forward", "tcp:0", "tcp:17381").stdout)
        stack.callback(suite.phone, "forward", "--remove", f"tcp:{port}", check=False)
        tether = stack.enter_context(Tether(port, garmin_port=garmin_port))
        try:
            print("Building the Garmin watch test app.", flush=True)
            suite.build_watch()
            print("Building the Android test app.", flush=True)
            build_env = dict(os.environ, ANDROID_HOME=str(android),
                             VOICENOTES_ANDROID_OUTPUT_DIR=str(ROOT / "bin/android"))
            built = run(bash, companion_build.as_posix(), "--simulator-test", env=build_env, timeout=600)
            (output / "android-build.log").write_bytes(built.stdout + built.stderr)
            suite.start_phone()
            stack.callback(suite.phone, "shell", "am", "force-stop", PACKAGE, check=False)
            suite.exercise(tether, args.require_background)
        finally:
            if hasattr(suite, "pid"):
                with contextlib.suppress(RuntimeError, subprocess.SubprocessError):
                    suite.phone_log()
            suite.stop_launchers()
            if compose is not None:
                with contextlib.suppress(OSError, RuntimeError, subprocess.SubprocessError):
                    logs = run(*compose, "logs", "--no-color", check=False, timeout=15)
                    (output / "garmin-simulator.log").write_bytes(logs.stdout + logs.stderr)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        sys.exit(f"Simulator test failed: {error}")
