import Toybox.Application;
import Toybox.Audio;
import Toybox.Test;
import Toybox.Lang;

(:test)
function partialCaptureStatus(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var recorder = new Recorder(store);
    var note = queuedNote(store);
    note.state = NOTE_RECORDING;
    recorder.note = note;
    recorder.active = true;
    recorder.finishing = true;
    recorder.partial = true;
    recorder.closing = true;
    recorder.onComplete();
    Test.assertEqual(NOTE_INTERRUPTED, note.state);
    Test.assertEqual(4, note.bytes);
    store.remove(note);
    return true;
}

(:test)
function interruptedAppendRecovery(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = store.create(testFormat(), "ogg", NOTE_RECORDING);
    note.seconds = 2;
    store.append(note, [1, 2]b);
    // Model a shutdown after the next window reaches storage, before catalog save.
    NoteStorage.writeChunk(note.id, 1, [3]b);
    var reopened = new Notes();
    var recovered = reopened.items[reopened.items.size()-1];
    Test.assertEqual(NOTE_INTERRUPTED, recovered.state);
    Test.assertEqual(2, recovered.bytes);
    Test.assertEqual(2, recovered.seconds);
    var audio = NoteStorage.readChunk(recovered.id, 0);
    Test.assertEqual(2, audio == null ? -1 : audio.size());
    Test.assert(NoteStorage.readChunk(recovered.id, 1) == null);
    reopened.remove(recovered);
    return true;
}

(:test)
function interruptedDeletionRecovery(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var count = store.items.size();
    var note = store.create(testFormat(), "wav", NOTE_RECORDING);
    store.append(note, [1]b);
    store.append(note, [2]b);
    note.state = NOTE_DELETING;
    store.save();
    NoteStorage.deleteChunk(note.id, 0);
    var reopened = new Notes();
    Test.assertEqual(count, reopened.items.size());
    Test.assert(NoteStorage.readChunk(note.id, 0) == null);
    Test.assert(NoteStorage.readChunk(note.id, 1) == null);
    return true;
}

function testFormat() as Audio.AudioFormat {
    return { :containerFormat => Audio.CONTAINER_WAV, :codec => Audio.CODEC_LPCM,
        :frequency => Audio.FREQ_8_KHZ, :channels => Audio.CHANNEL_MONO };
}

function ignoreSyncResult(error as Lang.String?) as Void {}

function queuedNote(store as Notes) as Note {
    var note = store.create(testFormat(), "ogg", NOTE_RECORDING);
    store.append(note, [79, 103, 103, 83]b);
    note.state = NOTE_SAVED;
    store.save();
    return note;
}

function enableTestUpload() as Void {
    Application.Storage.clearValues();
    Settings.setToggle(SETTING_AUTO_UPLOAD, true);
    Application.Properties.setValue(Settings.SERVER_URL, "https://receiver.example");
    Application.Properties.setValue(Settings.SERVER_TOKEN, "simulator-test");
}

(:test)
function receiverRetryKeepsOtherTargetProgress(logger as Test.Logger) as Lang.Boolean {
    enableTestUpload();
    var store = new Notes();
    var note = queuedNote(store);
    var primary = SyncTargets.get(0) as SyncTarget;
    var other = ["https://second.example", -1, false, 0];
    SyncTargets.save(note, {1 => other});
    var transfer = new SyncTransfer(note, 0, primary, new SyncProgress(primary.url, 0, false, 0), null, new Lang.Method($, :ignoreSyncResult));

    Test.assert(transfer.acknowledge(422, null) != null);
    Test.assertEqual("Invalid receiver acknowledgement", transfer.acknowledge(200, {}));
    Test.assertEqual("Invalid receiver acknowledgement", transfer.acknowledge(200, {"ok" => "true"}));
    Test.assert(transfer.acknowledge(200, {"ok" => false}) != null);
    Test.assertEqual(0, transfer.cursor);
    Test.assert(transfer.acknowledge(200, {"ok" => true}) == null);
    Test.assertEqual(1, transfer.cursor);
    Test.assert(transfer.acknowledge(503, null) != null);
    Test.assertEqual(1, transfer.cursor);
    Test.assert(transfer.acknowledge(200, {"ok" => true}) == null);

    var state = SyncTargets.read(note);
    var primaryProgress = SyncTargets.readProgress(state, 0);
    var otherProgress = SyncTargets.readProgress(state, 1);
    if (primaryProgress == null || otherProgress == null) {
        return false;
    }
    Test.assertEqual(-1, primaryProgress.cursor);
    Test.assertEqual(other[0], otherProgress.url);
    Test.assertEqual(-1, otherProgress.cursor);
    store.remove(note);
    return true;
}

(:test)
function recoveredDraftRequiresDecision(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var draft = store.create(testFormat(), "wav", NOTE_DRAFT);
    store.append(draft, [1, 2]b);
    NoteStorage.writeChunk(draft.id, 1, [3]b);

    var reopened = new Notes();
    var recorder = new Recorder(reopened);
    Test.assert(recorder.awaitingDecision);
    var recovered = recorder.note;
    if (recovered == null) {
        return false;
    }
    Test.assertEqual(NOTE_DRAFT, recovered.state);
    Test.assertEqual(2, recovered.bytes);
    Test.assert(NoteStorage.readChunk(recovered.id, 1) == null);
    recorder.resolveDraft(true);
    Test.assert(!recorder.awaitingDecision);
    Test.assertEqual(NOTE_SAVED, recovered.state);
    reopened.remove(recovered);
    return true;
}

(:test)
function previouslyInterruptedNoteReclaimsUncommittedWindow(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = queuedNote(store);
    note.state = NOTE_INTERRUPTED;
    store.save();
    NoteStorage.writeChunk(note.id, 1, [5]b);
    var reopened = new Notes();
    var recovered = reopened.items[reopened.items.size()-1];
    Test.assert(NoteStorage.readChunk(recovered.id, 1) == null);
    var audio = NoteStorage.readChunk(recovered.id, 0);
    Test.assertEqual(4, audio == null ? -1 : audio.size());
    reopened.remove(recovered);
    return true;
}

(:test)
function syncedNoteFollowsAfterSyncSetting(logger as Test.Logger) as Lang.Boolean {
    enableTestUpload();
    var store = new Notes();
    var note = queuedNote(store);
    var primary = SyncTargets.get(0) as SyncTarget;
    var now = 1000000;

    Settings.setAfterSync(30);
    Test.assertEqual(0, store.removeSynced(now));
    Test.assertEqual(0, note.synced);

    SyncTargets.save(note, { 0 => [primary.url, SyncTargets.COMPLETE, false, 0] });
    Test.assertEqual(0, store.removeSynced(now));
    Test.assertEqual(now, note.synced);
    Test.assertEqual(now, (new Notes()).items[store.items.indexOf(note)].synced);
    Test.assertEqual(0, store.removeSynced(now + 29 * 86400));

    Settings.setAfterSync(Settings.KEEP_AFTER_SYNC);
    Test.assertEqual(0, store.removeSynced(now + 31 * 86400));

    Settings.setAfterSync(30);
    Test.assertEqual(1, store.removeSynced(now + 30 * 86400));
    Test.assertEqual(-1, store.items.indexOf(note));
    Test.assert(NoteStorage.readChunk(note.id, 0) == null);

    var next = queuedNote(store);
    Settings.setAfterSync(0);
    Test.assertEqual(0, store.removeSynced(now));
    NoteStorage.savePhoneReceipt(next.id);
    // The phone has it, but the receiver still waits for automatic upload.
    Test.assertEqual(0, store.removeSynced(now));
    SyncTargets.save(next, { 0 => [primary.url, SyncTargets.COMPLETE, false, 0] });
    Test.assertEqual(1, store.removeSynced(now));
    Settings.setAfterSync(Settings.KEEP_AFTER_SYNC);
    return true;
}
