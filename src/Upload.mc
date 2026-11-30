import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

class Upload {
    var store as Notes;
    var transfer as SyncTransfer? = null;
    var busy as Lang.Boolean = false;
    var message as Lang.String = "";
    var retryAt as Lang.Array<Lang.Number> = [0, 0, 0];
    var nextNote as Lang.Array<Lang.Number> = [0, 0, 0];
    var connected as Lang.Boolean = false;

    function initialize(notes as Notes) {
        store = notes;
        SyncTargets.bindLegacy();
    }

    function tick() as Void {
        var online = System.getDeviceSettings().connectionAvailable;
        if (online && !connected) {
            retryAt = [0, 0, 0];
        }
        connected = online;
        if (busy || !online) {
            return;
        }
        var auto = (true).equals(Application.Properties.getValue("autoUpload"));
        var now = System.getTimer();
        for (var slot = 0; slot < SyncTargets.COUNT; slot++) {
            if (now < retryAt[slot]) {
                continue;
            }
            var target = SyncTargets.get(slot);
            if (target == null) {
                continue;
            }
            for (var scanned = 0; scanned < store.items.size(); scanned++) {
                var i = (nextNote[slot] + scanned) % store.items.size();
                var note = store.items[i];
                if (
                    note.bytes <= 0 ||
                    note.state == NOTE_DELETING ||
                    note.state == NOTE_DRAFT ||
                    note.state == NOTE_RECORDING
                ) {
                    continue;
                }
                var progress = SyncTargets.progress(note, SyncTargets.read(note), slot, target.url);
                if (progress.cursor == SyncTargets.COMPLETE || (!auto && !progress.manual)) {
                    continue;
                }
                nextNote[slot] = i + 1;
                busy = true;
                message = "Syncing to target " + (slot + 1);
                transfer = new SyncTransfer(note, slot, target, progress, null, method(:finished));
                transfer.send();
                return;
            }
        }
    }

    function resync(note as Note) as Void {
        if (
            note.bytes <= 0 ||
            note.state == NOTE_DELETING ||
            note.state == NOTE_DRAFT
        ) {
            message = "No audio to sync";
            return;
        }
        var state = SyncTargets.read(note);
        var count = 0;
        for (var slot = 0; slot < SyncTargets.COUNT; slot++) {
            var target = SyncTargets.get(slot);
            if (target == null) {
                continue;
            }
            var previous = SyncTargets.readProgress(state, slot);
            state[slot] = new SyncProgress(target.url, 0, true, previous == null ? 1 : previous.revision + 1).toArray();
            count++;
        }
        if (count == 0) {
            message = "Set a sync target";
            return;
        }
        SyncTargets.save(note, state);
        retryAt = [0, 0, 0];
        message = "Sync queued";
    }

    function status(note as Note) as Lang.String {
        if (
            note.bytes <= 0 ||
            note.state == NOTE_DELETING ||
            note.state == NOTE_DRAFT
        ) {
            return "No audio";
        }
        var state = SyncTargets.read(note);
        var total = 0;
        var synced = 0;
        var queued = (true).equals(Application.Properties.getValue("autoUpload"));
        for (var slot = 0; slot < SyncTargets.COUNT; slot++) {
            var target = SyncTargets.get(slot);
            if (target == null) {
                continue;
            }
            var progress = SyncTargets.progress(note, state, slot, target.url);
            total++;
            if (progress.cursor == SyncTargets.COMPLETE) {
                synced++;
            }
            queued = queued || progress.manual;
        }
        if (total == 0 || (synced == 0 && !queued)) {
            return "On watch";
        }
        if (synced == 0) {
            return "Sync queued";
        }
        return "Synced " + synced + "/" + total;
    }

    function finished(error as Lang.String?) as Void {
        if (transfer == null) {
            return;
        }
        if (error == null) {
            message = "Synced to target " + (transfer.slot + 1);
        } else {
            retryAt[transfer.slot] = System.getTimer() + 15000;
            message = "Queued: " + error;
        }
        transfer = null;
        busy = false;
        WatchUi.requestUpdate();
    }
}
