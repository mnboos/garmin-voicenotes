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

function opusFormat() as Audio.AudioFormat {
    return { :containerFormat => Audio.CONTAINER_OGG, :codec => Audio.CODEC_OPUS,
        :frequency => Audio.FREQ_16_KHZ, :channels => Audio.CHANNEL_MONO };
}

// One-segment Ogg page with a valid checksum.
function oggPage(flags as Lang.Number, granule as Lang.Number, body as Lang.ByteArray) as Lang.ByteArray {
    var page = [0x4f, 0x67, 0x67, 0x53, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0]b;
    page[5] = flags;
    page[27] = body.size();
    AudioTrim.put32(page, 6, granule);
    page.addAll(body);
    AudioTrim.seal(page, 0, page.size());
    return page;
}

function validOggPage(data as Lang.ByteArray, at as Lang.Number) as Lang.Boolean {
    var length = AudioTrim.pageLength(data, at);
    if (length == null) {
        return false;
    }
    var copy = data.slice(at, at + length);
    var stored = AudioTrim.u32(copy, 22);
    AudioTrim.seal(copy, 0, length);
    return stored == AudioTrim.u32(copy, 22);
}

// Header pages (pre-skip 312), then two 1 s audio pages, one per window.
function opusNote(store as Notes) as Note {
    var note = store.create(opusFormat(), "ogg", NOTE_RECORDING);
    var head = [0x4f, 0x70, 0x75, 0x73, 0x48, 0x65, 0x61, 0x64, 0x01, 0x01, 0x38, 0x01,
        0x80, 0x3e, 0x00, 0x00, 0x00, 0x00, 0x00]b;
    var tags = [0x4f, 0x70, 0x75, 0x73, 0x54, 0x61, 0x67, 0x73, 0, 0, 0, 0, 0, 0, 0, 0]b;
    var first = oggPage(0x02, 0, head);
    first.addAll(oggPage(0, 0, tags));
    store.append(note, first);
    store.append(note, oggPage(0, 48312, new [10]b));
    store.append(note, oggPage(0x04, 96312, new [10]b));
    return note;
}

(:test)
function oggChecksumMatchesEncoder(logger as Test.Logger) as Lang.Boolean {
    // First page of an Ogg Opus file written by ffmpeg.
    var page = [0x4f, 0x67, 0x67, 0x53, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0xb9, 0x31, 0x24, 0x3c, 0x00, 0x00, 0x00, 0x00, 0x75, 0x14, 0x30, 0x0d,
        0x01, 0x13, 0x4f, 0x70, 0x75, 0x73, 0x48, 0x65, 0x61, 0x64, 0x01, 0x01, 0x38, 0x01,
        0x80, 0x3e, 0x00, 0x00, 0x00, 0x00, 0x00]b;
    Test.assert(validOggPage(page, 0));
    return true;
}

(:test)
function opusStartTrimRaisesPreSkip(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = opusNote(store);
    var bytes = note.bytes;
    Test.assertEqual(AudioTrim.TRIMMED_START, AudioTrim.apply(store, note, 350, null));
    var first = NoteStorage.readChunk(note.id, 0) as Lang.ByteArray;
    Test.assertEqual(312 + 350 * 48, AudioTrim.u16(first, 28 + 10));
    Test.assert(validOggPage(first, 0));
    Test.assertEqual(bytes, note.bytes);
    store.remove(note);
    return true;
}

(:test)
function opusEndTrimWithinFinalPage(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = opusNote(store);
    Test.assertEqual(AudioTrim.TRIMMED_END, AudioTrim.apply(store, note, 0, 1500));
    Test.assertEqual(3, note.chunks);
    var last = NoteStorage.readChunk(note.id, 2) as Lang.ByteArray;
    Test.assertEqual(312 + 1500 * 48, AudioTrim.granuleAt(last, 0));
    Test.assert((last[5] & 0x04) != 0);
    Test.assert(validOggPage(last, 0));
    store.remove(note);
    return true;
}

(:test)
function opusEndTrimDropsFinalPage(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = opusNote(store);
    var bytes = note.bytes;
    var dropped = (NoteStorage.readChunk(note.id, 2) as Lang.ByteArray).size();
    Test.assertEqual(
        AudioTrim.TRIMMED_START | AudioTrim.TRIMMED_END,
        AudioTrim.apply(store, note, 350, 500)
    );
    Test.assertEqual(2, note.chunks);
    Test.assertEqual(bytes - dropped, note.bytes);
    Test.assert(NoteStorage.readChunk(note.id, 2) == null);
    var last = NoteStorage.readChunk(note.id, 1) as Lang.ByteArray;
    Test.assertEqual(312 + 500 * 48, AudioTrim.granuleAt(last, 0));
    Test.assert((last[5] & 0x04) != 0);
    Test.assert(validOggPage(last, 0));
    Test.assert(validOggPage(NoteStorage.readChunk(note.id, 0) as Lang.ByteArray, 0));
    store.remove(note);
    return true;
}

(:test)
function malformedOpusIsLeftAlone(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = store.create(opusFormat(), "ogg", NOTE_RECORDING);
    store.append(note, [1, 2, 3, 4]b);
    Test.assertEqual(0, AudioTrim.apply(store, note, 350, 100));
    Test.assertEqual(4, note.bytes);
    store.remove(note);
    return true;
}

(:test)
function wavTrimCutsBothEnds(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = store.create(testFormat(), "wav", NOTE_RECORDING);
    // 8 kHz 16-bit mono: 16000 bytes per second, 1 s of audio in four windows.
    var first = [0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45,
        0x66, 0x6d, 0x74, 0x20, 16, 0, 0, 0, 1, 0, 1, 0, 0x40, 0x1f, 0, 0,
        0x80, 0x3e, 0, 0, 2, 0, 16, 0, 0x64, 0x61, 0x74, 0x61, 0, 0, 0, 0]b;
    AudioTrim.put32(first, 4, 16036);
    AudioTrim.put32(first, 40, 16000);
    first.addAll(new [4000]b);
    store.append(note, first);
    for (var i = 0; i < 3; i++) {
        store.append(note, new [4000]b);
    }
    Test.assertEqual(
        AudioTrim.TRIMMED_START | AudioTrim.TRIMMED_END,
        AudioTrim.apply(store, note, 100, 900)
    );
    Test.assertEqual(4, note.chunks);
    Test.assertEqual(44 + 12800, note.bytes);
    var header = NoteStorage.readChunk(note.id, 0) as Lang.ByteArray;
    Test.assertEqual(44 + 2400, header.size());
    Test.assertEqual(12836, AudioTrim.u32(header, 4));
    Test.assertEqual(12800, AudioTrim.u32(header, 40));
    Test.assertEqual(2400, (NoteStorage.readChunk(note.id, 3) as Lang.ByteArray).size());
    store.remove(note);
    return true;
}
