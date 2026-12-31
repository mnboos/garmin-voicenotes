import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

/** BLE packet format defined in docs/ble-button-protocol.md in karoo-homeassistant. */
module KarooWire {
    const SERVICE_UUID = "f2a6c1e0-6b61-726f-6f00-000000000001";
    const COMMAND_UUID = "f2a6c1e0-6b61-726f-6f00-000000000002";
    const STATE_UUID = "f2a6c1e0-6b61-726f-6f00-000000000003";

    const COMMAND_PACKET_BYTES = 2;
    const COMMAND_INDEX = 0;
    const SEQUENCE_INDEX = 1;
    const STATE_PACKET_BYTES = 1;
    const STATE_INDEX = 0;
}

enum KarooCommand {
    KAROO_TOGGLE = 0x01,
    KAROO_START = 0x02,
    KAROO_STOP = 0x03
}

enum KarooRecordingState {
    KAROO_IDLE = 0x00,
    KAROO_RECORDING = 0x01,
    KAROO_BUSY = 0x02
}

enum KarooPhase {
    KAROO_PAUSED,
    KAROO_RETRYING,
    KAROO_REGISTERING,
    KAROO_SCANNING,
    KAROO_CONNECTING,
    KAROO_SUBSCRIBING,
    KAROO_READY,
    KAROO_WRITING_STATE
}

/**
 * Receives Karoo button presses and reports the watch's recording state.
 *
 * Connect IQ allows one BLE delegate per app and one request at a time.
 * The remote pauses while DirectPhoneSync owns Bluetooth.
 */
class KarooRemote extends BluetoothLowEnergy.BleDelegate {
    private const ENABLE_NOTIFICATIONS = [0x01, 0x00]b;
    private const RETRY_DELAY_MS = 5000;
    private const CONNECT_TIMEOUT_MS = 20000;
    private var app as VoicenotesApp;
    private var serviceUuid as BluetoothLowEnergy.Uuid;
    private var commandUuid as BluetoothLowEnergy.Uuid;
    private var stateUuid as BluetoothLowEnergy.Uuid;
    private var phase as KarooPhase = KAROO_PAUSED;
    private var phaseStarted as Lang.Number = 0;
    private var device as BluetoothLowEnergy.Device? = null;
    private var stateCharacteristic as BluetoothLowEnergy.Characteristic? = null;
    private var lastSequence as Lang.Number? = null;
    private var reportedState as KarooRecordingState? = null;

    function initialize(owner as VoicenotesApp) {
        BleDelegate.initialize();
        app = owner;
        serviceUuid = BluetoothLowEnergy.stringToUuid(KarooWire.SERVICE_UUID);
        commandUuid = BluetoothLowEnergy.stringToUuid(KarooWire.COMMAND_UUID);
        stateUuid = BluetoothLowEnergy.stringToUuid(KarooWire.STATE_UUID);
    }

    function start() as Void {
        if (phase != KAROO_PAUSED && phase != KAROO_RETRYING) {
            return;
        }
        try {
            BluetoothLowEnergy.setDelegate(self);
            if (app.karooProfileReady) {
                scan();
            } else {
                phase = KAROO_REGISTERING;
                BluetoothLowEnergy.registerProfile({
                    :uuid => serviceUuid,
                    :characteristics => [
                        { :uuid => commandUuid, :descriptors => [BluetoothLowEnergy.cccdUuid()] },
                        { :uuid => stateUuid, :descriptors => [] }
                    ]
                });
            }
        } catch (e) {
            retryLater();
            Log.warn("Start Karoo remote", e);
        }
    }

    function pause() as Void {
        var wasScanning = phase == KAROO_SCANNING;
        phase = KAROO_PAUSED;
        if (wasScanning) {
            try {
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            } catch (e) {
                Log.warn("Stop Karoo scan", e);
            }
        }
        disconnect();
    }

    function isConnected() as Lang.Boolean {
        return phase == KAROO_READY || phase == KAROO_WRITING_STATE;
    }

    /** Called every second while the app is open. */
    function tick() as Void {
        var elapsed = System.getTimer() - phaseStarted;
        if (phase == KAROO_RETRYING) {
            if (elapsed >= RETRY_DELAY_MS) {
                start();
            }
        } else if (phase == KAROO_CONNECTING || phase == KAROO_SUBSCRIBING) {
            // The system keeps looking for a paired address even after the Karoo has changed it.
            if (elapsed >= CONNECT_TIMEOUT_MS) {
                Log.warn("Connect to Karoo", "timed out");
                reconnect();
            }
        } else {
            reportState();
        }
    }

    private function retryLater() as Void {
        phase = KAROO_RETRYING;
        phaseStarted = System.getTimer();
    }

    private function scan() as Void {
        try {
            phase = KAROO_SCANNING;
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        } catch (e) {
            retryLater();
            Log.warn("Scan for Karoo", e);
        }
    }

    /** Drops the old pairing because the Karoo advertises with a new address. */
    private function disconnect() as Void {
        var peer = device;
        device = null;
        stateCharacteristic = null;
        lastSequence = null;
        reportedState = null;
        if (peer != null) {
            try {
                BluetoothLowEnergy.unpairDevice(peer);
            } catch (e) {
                Log.warn("Unpair Karoo", e);
            }
        }
    }

    private function reconnect() as Void {
        disconnect();
        scan();
        WatchUi.requestUpdate();
    }

    function onProfileRegister(
        uuid as BluetoothLowEnergy.Uuid,
        status as BluetoothLowEnergy.Status
    ) as Void {
        if (!serviceUuid.equals(uuid)) {
            return;
        }
        app.karooProfileReady = status == BluetoothLowEnergy.STATUS_SUCCESS;
        if (phase != KAROO_REGISTERING) {
            return;
        }
        if (app.karooProfileReady) {
            scan();
        } else {
            retryLater();
            Log.warn("Register Karoo profile", status);
        }
    }

    function onScanStateChange(
        state as BluetoothLowEnergy.ScanState,
        status as BluetoothLowEnergy.Status
    ) as Void {
        if (
            phase == KAROO_SCANNING &&
            state == BluetoothLowEnergy.SCAN_STATE_SCANNING &&
            status != BluetoothLowEnergy.STATUS_SUCCESS
        ) {
            retryLater();
            Log.warn("Scan for Karoo", status);
        }
    }

    function onScanResults(results as BluetoothLowEnergy.Iterator) as Void {
        if (phase != KAROO_SCANNING) {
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

    private function connect(result as BluetoothLowEnergy.ScanResult) as Void {
        phase = KAROO_CONNECTING;
        phaseStarted = System.getTimer();
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            device = BluetoothLowEnergy.pairDevice(result);
        } catch (e) {
            Log.warn("Connect to Karoo", e);
        }
        if (device == null) {
            scan();
        }
    }

    function onConnectedStateChanged(
        peer as BluetoothLowEnergy.Device,
        state as BluetoothLowEnergy.ConnectionState
    ) as Void {
        if (peer != device) {
            return;
        }
        if (state != BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            reconnect();
            return;
        }
        if (phase != KAROO_CONNECTING) {
            return;
        }
        var service = peer.getService(serviceUuid);
        var command = service == null ? null : service.getCharacteristic(commandUuid);
        stateCharacteristic = service == null ? null : service.getCharacteristic(stateUuid);
        var cccd = command == null ? null : command.getDescriptor(BluetoothLowEnergy.cccdUuid());
        if (cccd == null || stateCharacteristic == null) {
            Log.warn("Karoo service incomplete", null);
            reconnect();
            return;
        }
        try {
            phase = KAROO_SUBSCRIBING;
            phaseStarted = System.getTimer();
            cccd.requestWrite(ENABLE_NOTIFICATIONS);
        } catch (e) {
            Log.warn("Subscribe to Karoo", e);
            reconnect();
        }
    }

    function onDescriptorWrite(
        descriptor as BluetoothLowEnergy.Descriptor,
        status as BluetoothLowEnergy.Status
    ) as Void {
        var isSubscriptionResponse =
            phase == KAROO_SUBSCRIBING &&
            BluetoothLowEnergy.cccdUuid().equals(descriptor.getUuid()) &&
            isPeerCharacteristic(descriptor.getCharacteristic(), commandUuid);
        if (!isSubscriptionResponse) {
            return;
        }
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            Log.warn("Karoo subscription refused", status);
            reconnect();
            return;
        }
        phase = KAROO_READY;
        reportState();
        WatchUi.requestUpdate();
    }

    function onCharacteristicChanged(
        characteristic as BluetoothLowEnergy.Characteristic,
        value as Lang.ByteArray
    ) as Void {
        var isCommandNotification =
            isConnected() && isPeerCharacteristic(characteristic, commandUuid);
        if (!isCommandNotification || value.size() < KarooWire.COMMAND_PACKET_BYTES) {
            return;
        }
        var sequence = value[KarooWire.SEQUENCE_INDEX];
        var command = value[KarooWire.COMMAND_INDEX];
        var isKnownCommand =
            command == KAROO_TOGGLE || command == KAROO_START || command == KAROO_STOP;
        if (sequence == lastSequence || !isKnownCommand) {
            return;
        }
        lastSequence = sequence;
        app.karooCommand(command as KarooCommand);
        reportState();
    }

    function onCharacteristicWrite(
        characteristic as BluetoothLowEnergy.Characteristic,
        status as BluetoothLowEnergy.Status
    ) as Void {
        var isStateWriteResponse =
            phase == KAROO_WRITING_STATE && isPeerCharacteristic(characteristic, stateUuid);
        if (!isStateWriteResponse) {
            return;
        }
        phase = KAROO_READY;
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            Log.warn("Report state to Karoo", status);
            reportedState = null;
            return;
        }
        reportState();
    }

    private function isPeerCharacteristic(
        characteristic as BluetoothLowEnergy.Characteristic,
        uuid as BluetoothLowEnergy.Uuid
    ) as Lang.Boolean {
        return (
            uuid.equals(characteristic.getUuid()) &&
            characteristic.getService().getDevice() == device
        );
    }

    function reportState() as Void {
        var characteristic = stateCharacteristic;
        if (phase != KAROO_READY || characteristic == null) {
            return;
        }
        var state = app.karooState();
        if (state == reportedState) {
            return;
        }
        var value = new [KarooWire.STATE_PACKET_BYTES]b;
        value[KarooWire.STATE_INDEX] = state.toNumber();
        try {
            phase = KAROO_WRITING_STATE;
            reportedState = state;
            characteristic.requestWrite(value, {
                :writeType => BluetoothLowEnergy.WRITE_TYPE_WITH_RESPONSE
            });
        } catch (e) {
            Log.warn("Report state to Karoo", e);
            phase = KAROO_READY;
            reportedState = null;
        }
    }
}
