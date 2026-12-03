import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.WatchUi;

// Wire format of the Karoo "virtual BLE buttons", see the karoo-homeassistant repository's
// docs/ble-button-protocol.md. The Karoo is the peripheral, the watch connects as central.
module KarooWire {
    const SERVICE_UUID = "f2a6c1e0-6b61-726f-6f00-000000000001";
    const COMMAND_UUID = "f2a6c1e0-6b61-726f-6f00-000000000002";
    const STATE_UUID = "f2a6c1e0-6b61-726f-6f00-000000000003";

    const COMMAND_TOGGLE = 0x01;
    const COMMAND_START = 0x02;
    const COMMAND_STOP = 0x03;

    const STATE_IDLE = 0x00;
    const STATE_ACTIVE = 0x01;
    const STATE_BUSY = 0x02;
}

// Receives button presses from a Karoo and reports the recording state back.
// Connect IQ allows one BLE delegate per app, so this steps aside (pause/resume) while
// DirectPhoneSync owns Bluetooth.
class KarooRemote extends BluetoothLowEnergy.BleDelegate {
    var app as VoicenotesApp;
    var serviceUuid as BluetoothLowEnergy.Uuid;
    var commandUuid as BluetoothLowEnergy.Uuid;
    var stateUuid as BluetoothLowEnergy.Uuid;
    var profileReady as Lang.Boolean = false;
    var paused as Lang.Boolean = false;
    var device as BluetoothLowEnergy.Device? = null;
    var stateCharacteristic as BluetoothLowEnergy.Characteristic? = null;
    var subscribed as Lang.Boolean = false;
    // Connect IQ allows only one outstanding BLE request.
    var pending as Lang.Boolean = false;
    var lastSeq as Lang.Number = -1;
    var reportedState as Lang.Number = -1;

    function initialize(owner as VoicenotesApp) {
        BleDelegate.initialize();
        app = owner;
        serviceUuid = BluetoothLowEnergy.stringToUuid(KarooWire.SERVICE_UUID);
        commandUuid = BluetoothLowEnergy.stringToUuid(KarooWire.COMMAND_UUID);
        stateUuid = BluetoothLowEnergy.stringToUuid(KarooWire.STATE_UUID);
    }

    function start() as Void {
        paused = false;
        try {
            BluetoothLowEnergy.setDelegate(self);
            if (profileReady) {
                scan();
            } else {
                BluetoothLowEnergy.registerProfile({
                    :uuid => serviceUuid,
                    :characteristics => [
                        { :uuid => commandUuid, :descriptors => [BluetoothLowEnergy.cccdUuid()] },
                        { :uuid => stateUuid, :descriptors => [] }
                    ]
                });
            }
        } catch (e) {
            Log.warn("Start Karoo remote", e);
        }
    }

    // Releases Bluetooth, e.g. for a direct phone sync or when the app closes.
    function pause() as Void {
        paused = true;
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        } catch (e) {
            Log.warn("Stop Karoo scan", e);
        }
        disconnect();
    }

    function isConnected() as Lang.Boolean {
        return subscribed;
    }

    function scan() as Void {
        if (paused || device != null) {
            return;
        }
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        } catch (e) {
            Log.warn("Scan for Karoo", e);
        }
    }

    // The Karoo changes its Bluetooth address whenever it advertises again, so a lost link is
    // never resumed: unpair and find it by service UUID again.
    function disconnect() as Void {
        var peer = device;
        device = null;
        stateCharacteristic = null;
        subscribed = false;
        pending = false;
        reportedState = -1;
        if (peer != null) {
            try {
                BluetoothLowEnergy.unpairDevice(peer);
            } catch (e) {
                Log.warn("Unpair Karoo", e);
            }
        }
    }

    function onProfileRegister(
        uuid as BluetoothLowEnergy.Uuid,
        status as BluetoothLowEnergy.Status
    ) as Void {
        if (!serviceUuid.equals(uuid)) {
            return;
        }
        profileReady = status == BluetoothLowEnergy.STATUS_SUCCESS;
        if (profileReady) {
            scan();
        } else {
            Log.warn("Register Karoo profile", null);
        }
    }

    function onScanResults(results as BluetoothLowEnergy.Iterator) as Void {
        if (paused || device != null) {
            return;
        }
        var result = results.next();
        while (result instanceof BluetoothLowEnergy.ScanResult) {
            var services = result.getServiceUuids();
            var uuid = services.next();
            while (uuid instanceof BluetoothLowEnergy.Uuid) {
                if (serviceUuid.equals(uuid)) {
                    connect(result);
                    return;
                }
                uuid = services.next();
            }
            result = results.next();
        }
    }

    function connect(result as BluetoothLowEnergy.ScanResult) as Void {
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            device = BluetoothLowEnergy.pairDevice(result);
        } catch (e) {
            Log.warn("Connect to Karoo", e);
            device = null;
        }
        if (device == null) {
            scan();
        }
    }

    function onConnectedStateChanged(
        peer as BluetoothLowEnergy.Device,
        state as BluetoothLowEnergy.ConnectionState
    ) as Void {
        if (paused || peer != device) {
            return;
        }
        if (state != BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            disconnect();
            scan();
            WatchUi.requestUpdate();
            return;
        }
        var service = peer.getService(serviceUuid);
        var command = service == null ? null : service.getCharacteristic(commandUuid);
        stateCharacteristic = service == null ? null : service.getCharacteristic(stateUuid);
        var cccd = command == null ? null : command.getDescriptor(BluetoothLowEnergy.cccdUuid());
        if (cccd == null || stateCharacteristic == null) {
            Log.warn("Karoo service incomplete", null);
            disconnect();
            scan();
            return;
        }
        lastSeq = -1;
        try {
            pending = true;
            cccd.requestWrite([0x01, 0x00]b);
        } catch (e) {
            Log.warn("Subscribe to Karoo", e);
            disconnect();
            scan();
        }
    }

    function onDescriptorWrite(
        descriptor as BluetoothLowEnergy.Descriptor,
        status as BluetoothLowEnergy.Status
    ) as Void {
        if (paused) {
            return;
        }
        pending = false;
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            Log.warn("Karoo subscription refused", null);
            disconnect();
            scan();
            return;
        }
        subscribed = true;
        reportState();
        WatchUi.requestUpdate();
    }

    function onCharacteristicChanged(
        characteristic as BluetoothLowEnergy.Characteristic,
        value as Lang.ByteArray
    ) as Void {
        if (paused || !commandUuid.equals(characteristic.getUuid()) || value.size() < 2) {
            return;
        }
        var seq = value[1];
        if (seq == lastSeq) {
            return;
        }
        lastSeq = seq;
        app.karooCommand(value[0]);
        reportState();
    }

    function onCharacteristicWrite(
        characteristic as BluetoothLowEnergy.Characteristic,
        status as BluetoothLowEnergy.Status
    ) as Void {
        if (paused) {
            return;
        }
        pending = false;
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            // Try again on the next tick.
            reportedState = -1;
        }
        reportState();
    }

    // Sends the recording state when it changed; called every second from the app's tick.
    function reportState() as Void {
        var characteristic = stateCharacteristic;
        if (paused || pending || !subscribed || characteristic == null) {
            return;
        }
        var state = app.karooState();
        if (state == reportedState) {
            return;
        }
        var value = new [1]b;
        value[0] = state;
        try {
            pending = true;
            reportedState = state;
            characteristic.requestWrite(value, {
                :writeType => BluetoothLowEnergy.WRITE_TYPE_WITH_RESPONSE
            });
        } catch (e) {
            Log.warn("Report state to Karoo", e);
            pending = false;
            reportedState = -1;
        }
    }
}
