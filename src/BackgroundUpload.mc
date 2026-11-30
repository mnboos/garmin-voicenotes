import Toybox.Application;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;

(:background)
class BackgroundUpload extends System.ServiceDelegate {
    const NEXT_SLOT_KEY = "sync:nextSlot";

    var transfer as SyncTransfer? = null;
    var uploading as Lang.Boolean = false;
    var phoneReplies as Lang.Number = 0;
    var items as Lang.Array<Note> = [];
    var deadline as Lang.Number = 0;
    var nextSlot as Lang.Number = 0;
    var skipped as Lang.Array<Lang.Boolean> = [false, false, false];

    function initialize() {
        ServiceDelegate.initialize();
    }

    (:companion)
    function onPhoneAppMessage(message as Communications.PhoneAppMessage) as Void {
        if (
            !PhoneSync.enabled() ||
            !(true).equals(Application.Properties.getValue("backgroundPhoneSync"))
        ) {
            Background.deletePhoneAppMessageEvent();
            exitIfIdle();
            return;
        }
        var request = message.data;
        if (request instanceof Lang.Dictionary) {
            var response = PhoneSync.reply(request, null);
            if (response != null) {
                phoneReplies++;
                try {
                    Communications.transmit(
                        response,
                        null,
                        new PhoneReply(method(:phoneReplyFinished))
                    );
                } catch (e) {
                    Log.warn("Send background phone reply", e);
                    phoneReplyFinished();
                }
                return;
            }
        }
        exitIfIdle();
    }

    (:companion)
    function phoneReplyFinished() as Void {
        phoneReplies--;
        exitIfIdle();
    }

    function exitIfIdle() as Void {
        if (!uploading && phoneReplies == 0) {
            Background.exit(null);
        }
    }

    function onTemporalEvent() as Void {
        SyncTargets.bindLegacy();
        var stored = NoteStorage.load();
        if (!SyncTargets.hasPending(stored)) {
            Background.deleteTemporalEvent();
            exitIfIdle();
            return;
        }
        if (!System.getDeviceSettings().connectionAvailable) {
            exitIfIdle();
            return;
        }
        items = stored;
        uploading = true;
        var savedSlot = Application.Storage.getValue(NEXT_SLOT_KEY);
        nextSlot = savedSlot instanceof Lang.Number ? savedSlot : 0;
        deadline = System.getTimer() + 20000;
        runNext();
    }

    function runNext() as Void {
        if (System.getTimer() < deadline) {
            var auto = (true).equals(Application.Properties.getValue("autoUpload"));
            for (var offset = 0; offset < SyncTargets.COUNT; offset++) {
                var slot = (nextSlot + offset) % SyncTargets.COUNT;
                if (skipped[slot]) {
                    continue;
                }
                var target = SyncTargets.get(slot);
                if (target == null) {
                    continue;
                }
                var rotationKey = "sync:nextNote:" + slot;
                var savedIndex = Application.Storage.getValue(rotationKey);
                var first = savedIndex instanceof Lang.Number ? savedIndex : 0;
                for (var scanned = 0; scanned < items.size(); scanned++) {
                    var i = (first + scanned) % items.size();
                    var note = items[i];
                    if (
                        note.bytes <= 0 ||
                        note.state == NOTE_DELETING ||
                        note.state == NOTE_DRAFT
                    ) {
                        continue;
                    }
                    var progress = SyncTargets.progress(
                        note,
                        SyncTargets.read(note),
                        slot,
                        target.url
                    );
                    if (progress.cursor == SyncTargets.COMPLETE || (!auto && !progress.manual)) {
                        continue;
                    }
                    if (note.state == NOTE_RECORDING) {
                        note.state = NOTE_INTERRUPTED;
                    }
                    nextSlot = (slot + 1) % SyncTargets.COUNT;
                    Application.Storage.setValue(NEXT_SLOT_KEY, nextSlot);
                    Application.Storage.setValue(rotationKey, i + 1);
                    transfer = new SyncTransfer(
                        note,
                        slot,
                        target,
                        progress,
                        deadline,
                        method(:finished)
                    );
                    transfer.send();
                    return;
                }
            }
        }
        if (!SyncTargets.hasPending(items)) {
            Background.deleteTemporalEvent();
        }
        uploading = false;
        exitIfIdle();
    }

    function finished(error as Lang.String?) as Void {
        if (error != null && transfer != null) {
            skipped[transfer.slot] = true;
        }
        transfer = null;
        runNext();
    }
}
