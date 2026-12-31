import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;

(:companion)
class DirectPhoneSync extends BluetoothLowEnergy.BleDelegate {
    const TIMEOUT_MS = 90000;
    const SCAN_TIMEOUT_MS = 20000;

    var app as VoicenotesApp;
    var serviceUuid as BluetoothLowEnergy.Uuid;
    var requestUuid as BluetoothLowEnergy.Uuid;
    var replyUuid as BluetoothLowEnergy.Uuid;
    var device as BluetoothLowEnergy.Device? = null;
    var requestCharacteristic as BluetoothLowEnergy.Characteristic? = null;
    var replyCharacteristic as BluetoothLowEnergy.Characteristic? = null;
    var incoming as Lang.ByteArray = []b;
    var outgoing as Lang.ByteArray = []b;
    var sent as Lang.Number = 0;
    var finished as Lang.Boolean = false;
    var busy as Lang.Boolean = false;
    var timer as Timer.Timer;
    var lastActivity as Lang.Number = 0;

    function initialize(owner as VoicenotesApp) {
        BleDelegate.initialize();
        app = owner;
        serviceUuid = BluetoothLowEnergy.stringToUuid(DirectPhoneWire.SERVICE_UUID);
        requestUuid = BluetoothLowEnergy.stringToUuid(DirectPhoneWire.REQUEST_UUID);
        replyUuid = BluetoothLowEnergy.stringToUuid(DirectPhoneWire.REPLY_UUID);
        timer = new Timer.Timer();
    }

    function start() as Void {
        try {
            lastActivity = System.getTimer();
            timer.start(method(:poll), 250, true);
            BluetoothLowEnergy.setDelegate(self);
            if (app.directProfileReady) {
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            } else {
                BluetoothLowEnergy.registerProfile({
                    :uuid => serviceUuid,
                    :characteristics => [
                        { :uuid => requestUuid, :descriptors => [] },
                        { :uuid => replyUuid, :descriptors => [] }
                    ]
                });
            }
        } catch (e) {
            Log.warn("Start direct Bluetooth", e);
            app.finishDirectSync("Bluetooth unavailable");
        }
    }

    function stop() as Void {
        timer.stop();
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        } catch (e) {
            Log.warn("Stop direct Bluetooth scan", e);
        }
        try {
            if (device != null) {
                BluetoothLowEnergy.unpairDevice(device);
            }
        } catch (e) {
            Log.warn("Stop direct Bluetooth", e);
        }
    }

    function onScanStateChange(
        state as BluetoothLowEnergy.ScanState,
        status as BluetoothLowEnergy.Status
    ) as Void {
        if (
            app.directSync == self &&
            state == BluetoothLowEnergy.SCAN_STATE_SCANNING &&
            status != BluetoothLowEnergy.STATUS_SUCCESS
        ) {
            app.finishDirectSync("Bluetooth scan failed");
        }
    }

    function onProfileRegister(
        uuid as BluetoothLowEnergy.Uuid,
        status as BluetoothLowEnergy.Status
    ) as Void {
        if (!serviceUuid.equals(uuid)) {
            return;
        }
        app.directProfileReady = status == BluetoothLowEnergy.STATUS_SUCCESS;
        if (app.directSync != self) {
            return;
        }
        if (!app.directProfileReady) {
            app.finishDirectSync("Bluetooth unavailable");
            return;
        }
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        } catch (e) {
            Log.warn("Scan for Android inbox", e);
            app.finishDirectSync("Bluetooth unavailable");
        }
    }

    function onScanResults(results as BluetoothLowEnergy.Iterator) as Void {
        if (app.directSync != self || device != null) {
            return;
        }
        var result = results.next();
        while (result instanceof BluetoothLowEnergy.ScanResult) {
            var services = result.getServiceUuids();
            var uuid = services.next();
            while (uuid instanceof BluetoothLowEnergy.Uuid) {
                if (serviceUuid.equals(uuid)) {
                    try {
                        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
                        lastActivity = System.getTimer();
                        device = BluetoothLowEnergy.pairDevice(result);
                        if (device == null) {
                            app.finishDirectSync("Could not connect to phone");
                        }
                    } catch (e) {
                        Log.warn("Connect to Android inbox", e);
                        app.finishDirectSync("Could not connect to phone");
                    }
                    return;
                }
                uuid = services.next();
            }
            result = results.next();
        }
    }

    function onConnectedStateChanged(
        peer as BluetoothLowEnergy.Device,
        state as BluetoothLowEnergy.ConnectionState
    ) as Void {
        if (app.directSync != self || peer != device) {
            return;
        }
        if (state != BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            app.finishDirectSync("Bluetooth disconnected");
            return;
        }
        var service = peer.getService(serviceUuid);
        if (service != null) {
            requestCharacteristic = service.getCharacteristic(requestUuid);
            replyCharacteristic = service.getCharacteristic(replyUuid);
        }
        if (requestCharacteristic == null || replyCharacteristic == null) {
            app.finishDirectSync("Phone sync service unavailable");
            return;
        }
        lastActivity = System.getTimer();
        app.showPhoneStatus("Bluetooth connected");
        poll();
    }

    function poll() as Void {
        if (app.directSync != self) {
            return;
        }
        var request = requestCharacteristic;
        var timeout = request == null ? SCAN_TIMEOUT_MS : TIMEOUT_MS;
        if (System.getTimer() - lastActivity > timeout) {
            app.finishDirectSync(timeoutText());
        } else if (request != null && !busy) {
            try {
                busy = true;
                request.requestRead();
            } catch (e) {
                Log.warn("Read direct Bluetooth request", e);
                app.finishDirectSync("Bluetooth read failed");
            }
        }
    }

    // Tells apart a phone that was not found, one that never connected, and a stalled transfer.
    function timeoutText() as Lang.String {
        if (requestCharacteristic != null) {
            return "Bluetooth sync timed out";
        }
        return device == null ? "Open Android direct sync" : "Phone did not connect";
    }

    function onCharacteristicRead(
        characteristic as BluetoothLowEnergy.Characteristic,
        status as BluetoothLowEnergy.Status,
        value as Lang.ByteArray
    ) as Void {
        if (app.directSync != self || !requestUuid.equals(characteristic.getUuid())) {
            return;
        }
        if (status != BluetoothLowEnergy.STATUS_SUCCESS || value.size() == 0) {
            app.finishDirectSync("Bluetooth read failed");
            return;
        }
        var marker = value[0];
        if (
            marker == DirectPhoneWire.IDLE &&
            value.size() == DirectPhoneWire.FRAME_HEADER_BYTES &&
            incoming.size() == 0
        ) {
            busy = false;
            return;
        }
        var payloadSize = value.size() - DirectPhoneWire.FRAME_HEADER_BYTES;
        if (
            (marker != DirectPhoneWire.MORE && marker != DirectPhoneWire.LAST) ||
            payloadSize == 0 ||
            value.size() > DirectPhoneWire.FRAME_BYTES ||
            incoming.size() + payloadSize > DirectPhoneWire.MAX_REQUEST_BYTES
        ) {
            app.finishDirectSync("Invalid Bluetooth request");
            return;
        }
        lastActivity = System.getTimer();
        incoming.addAll(value.slice(DirectPhoneWire.FRAME_HEADER_BYTES, value.size()));
        if (marker == DirectPhoneWire.MORE) {
            busy = false;
            poll();
            return;
        }
        try {
            var request = DirectPhoneWire.decode(incoming);
            incoming = []b;
            var reply = app.answerPhone(request);
            if (reply == null) {
                app.finishDirectSync("Invalid Bluetooth request");
                return;
            }
            outgoing = DirectPhoneWire.encode(reply);
            sent = 0;
            finished = PHONE_EMPTY.equals(reply[PHONE_FIELD_OPERATION]);
            if (PHONE_PAIR_KEY_REPLY.equals(reply[PHONE_FIELD_OPERATION])) {
                app.showPairingCode();
            }
            var text = PhoneStatus.text(reply, app.notes.list());
            if (text != null) {
                app.showPhoneStatus(text);
            }
            writeFrame();
        } catch (e) {
            Log.warn("Answer direct Bluetooth request", e);
            app.finishDirectSync("Bluetooth sync failed");
        }
    }

    function writeFrame() as Void {
        var characteristic = replyCharacteristic;
        if (characteristic == null) {
            return;
        }
        var end = sent + DirectPhoneWire.FRAME_BYTES - DirectPhoneWire.FRAME_HEADER_BYTES;
        if (end > outgoing.size()) {
            end = outgoing.size();
        }
        var frame = new [DirectPhoneWire.FRAME_HEADER_BYTES]b;
        frame[0] = end == outgoing.size() ? DirectPhoneWire.LAST : DirectPhoneWire.MORE;
        frame.addAll(outgoing.slice(sent, end));
        sent = end;
        characteristic.requestWrite(frame, {
            :writeType => BluetoothLowEnergy.WRITE_TYPE_WITH_RESPONSE
        });
    }

    function onCharacteristicWrite(
        characteristic as BluetoothLowEnergy.Characteristic,
        status as BluetoothLowEnergy.Status
    ) as Void {
        if (app.directSync != self || !replyUuid.equals(characteristic.getUuid())) {
            return;
        }
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            app.finishDirectSync("Bluetooth write failed");
            return;
        }
        lastActivity = System.getTimer();
        try {
            if (sent < outgoing.size()) {
                writeFrame();
            } else if (finished) {
                app.finishDirectSync("Phone up to date");
            } else {
                outgoing = []b;
                busy = false;
            }
        } catch (e) {
            Log.warn("Write direct Bluetooth reply", e);
            app.finishDirectSync("Bluetooth write failed");
        }
    }
}
