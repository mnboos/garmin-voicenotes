import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;

(:background)
class BackgroundUpload extends System.ServiceDelegate {
    const UPLOAD_BUDGET_MS = 20000;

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
        if (!PhoneSync.enabled() || !Settings.backgroundPhoneSync()) {
            Background.deletePhoneAppMessageEvent();
            exitIfIdle();
            return;
        }
        var request = message.data;
        if (request instanceof Lang.Dictionary) {
            var decoded = PhoneSync.decodeRequest(request);
            // An upload holds the note it sends. The phone asks again on a later sync.
            var response =
                uploading && decoded != null && PHONE_DELETE.equals(decoded.operation)
                    ? PhoneSync.busy(decoded)
                    : PhoneSync.replyTo(decoded, null);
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
        nextSlot = SyncTargets.nextSlot();
        deadline = System.getTimer() + UPLOAD_BUDGET_MS;
        runNext();
    }

    function runNext() as Void {
        if (System.getTimer() < deadline) {
            var auto = Settings.autoUpload();
            for (var offset = 0; offset < SyncTargets.COUNT; offset++) {
                var slot = (nextSlot + offset) % SyncTargets.COUNT;
                if (skipped[slot]) {
                    continue;
                }
                var target = SyncTargets.get(slot);
                if (target == null) {
                    continue;
                }
                var first = SyncTargets.nextNote(slot);
                for (var scanned = 0; scanned < items.size(); scanned++) {
                    var i = (first + scanned) % items.size();
                    var note = items[i];
                    if (
                        note.bytes <= 0 ||
                        note.isState(NOTE_DELETING) ||
                        note.isState(NOTE_DRAFT)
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
                    if (note.isState(NOTE_RECORDING)) {
                        note.state = NOTE_INTERRUPTED;
                    }
                    nextSlot = (slot + 1) % SyncTargets.COUNT;
                    SyncTargets.saveRotation(nextSlot, slot, i + 1);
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
