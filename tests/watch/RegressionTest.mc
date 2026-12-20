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
function unreadCatalogueIsNotOverwritten(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = queuedNote(store);
    var reopened = new Notes();
    Test.assert(!reopened.loaded);
    // Saving before the first read must keep the stored notes.
    reopened.save();
    Test.assert(reopened.loaded);
    var found = false;
    var items = new Notes().list();
    for (var i = 0; i < items.size(); i++) {
        found = found || items[i].id.equals(note.id);
    }
    Test.assert(found);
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
    var recovered = reopened.list()[reopened.list().size()-1];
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
    var count = store.list().size();
    var note = store.create(testFormat(), "wav", NOTE_RECORDING);
    store.append(note, [1]b);
    store.append(note, [2]b);
    note.state = NOTE_DELETING;
    store.save();
    NoteStorage.deleteChunk(note.id, 0);
    var reopened = new Notes();
    Test.assertEqual(count, reopened.list().size());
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
    var recovered = reopened.list()[reopened.list().size()-1];
    Test.assert(NoteStorage.readChunk(recovered.id, 1) == null);
    var audio = NoteStorage.readChunk(recovered.id, 0);
    Test.assertEqual(4, audio == null ? -1 : audio.size());
    reopened.remove(recovered);
    return true;
}

(:test)
function syncedNoteFollowsRetentionSetting(logger as Test.Logger) as Lang.Boolean {
    enableTestUpload();
    var store = new Notes();
    var note = queuedNote(store);
    var url = (SyncTargets.get(0) as SyncTarget).url;
    var day = 86400;

    Settings.setRetentionDays(30);
    store.removeSynced(day);
    Test.assertEqual(0, note.synced);

    SyncTargets.save(note, {0 => [url, SyncTargets.COMPLETE, false, 0]});
    store.removeSynced(day);
    Test.assertEqual(day, note.synced);
    store.removeSynced(30 * day);
    Test.assert(store.list().indexOf(note) >= 0);

    Settings.setRetentionDays(-1);
    store.removeSynced(40 * day);
    Test.assert(store.list().indexOf(note) >= 0);

    Settings.setRetentionDays(30);
    store.removeSynced(31 * day);
    Test.assertEqual(-1, store.list().indexOf(note));

    // The phone has it, but the receiver still waits for automatic upload.
    note = queuedNote(store);
    NoteStorage.savePhoneReceipt(note.id);
    Settings.setRetentionDays(0);
    store.removeSynced(day);
    Test.assert(store.list().indexOf(note) >= 0);

    SyncTargets.save(note, {0 => [url, SyncTargets.COMPLETE, false, 0]});
    store.removeSynced(day);
    Test.assertEqual(-1, store.list().indexOf(note));
    Settings.setRetentionDays(-1);
    return true;
}

(:test)
function recordButtonAutoStaysTopRightWithoutRide(logger as Test.Logger) as Lang.Boolean {
    Application.Properties.setValue(Settings.RECORD_BUTTON, 7);
    Test.assertEqual(Settings.RECORD_BUTTON_TOP_RIGHT, Settings.recordButton());
    Settings.setRecordButton(Settings.RECORD_BUTTON_BOTTOM_LEFT);
    Test.assertEqual(Settings.RECORD_BUTTON_BOTTOM_LEFT, Settings.recordButton());
    Settings.setRecordButton(Settings.RECORD_BUTTON_AUTO);
    Test.assertEqual(Settings.RECORD_BUTTON_AUTO, Settings.recordButton());
    // No activity runs in the test simulator.
    Test.assert(!RecordButton.bottomLeft());
    Settings.setRecordButton(Settings.RECORD_BUTTON_TOP_RIGHT);
    return true;
}

const TEST_OPUS_PRE_SKIP = 312;
const TEST_OPUS_GRANULES_PER_MS = 48;
const TEST_OPUS_PAGE_MS = 1000;

function opusFormat() as Audio.AudioFormat {
    return { :containerFormat => Audio.CONTAINER_OGG, :codec => Audio.CODEC_OPUS,
        :frequency => Audio.FREQ_16_KHZ, :channels => Audio.CHANNEL_MONO };
}

function singleSegmentOggPage(
    flags as Lang.Number,
    granule as Lang.Number,
    body as Lang.ByteArray
) as Lang.ByteArray {
    var page = [0x4f, 0x67, 0x67, 0x53, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0]b;
    page[AudioTrim.OGG_FLAGS_OFFSET] = flags;
    page[AudioTrim.OGG_HEADER_BYTES] = body.size();
    AudioTrim.put32(page, AudioTrim.OGG_GRANULE_OFFSET, granule);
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
    var stored = AudioTrim.u32(copy, AudioTrim.OGG_CHECKSUM_OFFSET);
    AudioTrim.seal(copy, 0, length);
    return stored == AudioTrim.u32(copy, AudioTrim.OGG_CHECKSUM_OFFSET);
}

function twoPageOpusNote(store as Notes) as Note {
    var note = store.create(opusFormat(), "ogg", NOTE_RECORDING);
    var head = [0x4f, 0x70, 0x75, 0x73, 0x48, 0x65, 0x61, 0x64, 0x01, 0x01, 0x38, 0x01,
        0x80, 0x3e, 0x00, 0x00, 0x00, 0x00, 0x00]b;
    var tags = [0x4f, 0x70, 0x75, 0x73, 0x54, 0x61, 0x67, 0x73, 0, 0, 0, 0, 0, 0, 0, 0]b;
    var headers = singleSegmentOggPage(AudioTrim.OGG_FLAG_BOS, 0, head);
    headers.addAll(singleSegmentOggPage(0, 0, tags));
    store.append(note, headers);
    var pageGranules = TEST_OPUS_PAGE_MS * TEST_OPUS_GRANULES_PER_MS;
    store.append(note, singleSegmentOggPage(0, TEST_OPUS_PRE_SKIP + pageGranules, new [10]b));
    store.append(
        note,
        singleSegmentOggPage(AudioTrim.OGG_FLAG_EOS, TEST_OPUS_PRE_SKIP + 2 * pageGranules, new [10]b)
    );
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
    var note = twoPageOpusNote(store);
    var bytes = note.bytes;
    var trimStartMs = 350;
    Test.assertEqual(AudioTrim.TRIMMED_START, AudioTrim.apply(store, note, trimStartMs, null));
    var first = NoteStorage.readChunk(note.id, 0) as Lang.ByteArray;
    var preSkipOffset = AudioTrim.OGG_HEADER_BYTES + 1 + AudioTrim.OPUS_PRE_SKIP_OFFSET;
    Test.assertEqual(
        TEST_OPUS_PRE_SKIP + trimStartMs * TEST_OPUS_GRANULES_PER_MS,
        AudioTrim.u16(first, preSkipOffset)
    );
    Test.assert(validOggPage(first, 0));
    Test.assertEqual(bytes, note.bytes);
    store.remove(note);
    return true;
}

(:test)
function opusEndTrimWithinFinalPage(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = twoPageOpusNote(store);
    var endAtMs = 1500;
    Test.assertEqual(AudioTrim.TRIMMED_END, AudioTrim.apply(store, note, 0, endAtMs));
    Test.assertEqual(3, note.chunks);
    var last = NoteStorage.readChunk(note.id, 2) as Lang.ByteArray;
    Test.assertEqual(
        TEST_OPUS_PRE_SKIP + endAtMs * TEST_OPUS_GRANULES_PER_MS,
        AudioTrim.granuleAt(last, 0)
    );
    Test.assert((last[AudioTrim.OGG_FLAGS_OFFSET] & AudioTrim.OGG_FLAG_EOS) != 0);
    Test.assert(validOggPage(last, 0));
    store.remove(note);
    return true;
}

(:test)
function opusEndTrimDropsFinalPage(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = twoPageOpusNote(store);
    var bytes = note.bytes;
    var dropped = (NoteStorage.readChunk(note.id, 2) as Lang.ByteArray).size();
    var endAtMs = 500;
    Test.assertEqual(0, AudioTrim.apply(store, note, endAtMs, endAtMs));
    Test.assertEqual(bytes, note.bytes);
    Test.assertEqual(
        AudioTrim.TRIMMED_START | AudioTrim.TRIMMED_END,
        AudioTrim.apply(store, note, 350, endAtMs)
    );
    Test.assertEqual(2, note.chunks);
    Test.assertEqual(bytes - dropped, note.bytes);
    Test.assert(NoteStorage.readChunk(note.id, 2) == null);
    var last = NoteStorage.readChunk(note.id, 1) as Lang.ByteArray;
    Test.assertEqual(
        TEST_OPUS_PRE_SKIP + endAtMs * TEST_OPUS_GRANULES_PER_MS,
        AudioTrim.granuleAt(last, 0)
    );
    Test.assert((last[AudioTrim.OGG_FLAGS_OFFSET] & AudioTrim.OGG_FLAG_EOS) != 0);
    Test.assert(validOggPage(last, 0));
    Test.assert(validOggPage(NoteStorage.readChunk(note.id, 0) as Lang.ByteArray, 0));
    Test.assertEqual(endAtMs - 350, AudioTrim.durationMs(note));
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
    checkWavTrim(100, 2400);
    return true;
}

(:test)
function wavTrimRemovesSamplesAcrossChunks(logger as Test.Logger) as Lang.Boolean {
    checkWavTrim(350, 2398);
    return true;
}

function checkWavTrim(startMs as Lang.Number, expectedFirstPcmBytes as Lang.Number) as Void {
    var store = new Notes();
    var note = store.create(testFormat(), "wav", NOTE_RECORDING);
    var first = [0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45,
        0x66, 0x6d, 0x74, 0x20, 16, 0, 0, 0, 1, 0, 1, 0, 0x40, 0x1f, 0, 0,
        0x80, 0x3e, 0, 0, 2, 0, 16, 0, 0x64, 0x61, 0x74, 0x61, 0, 0, 0, 0]b;
    var headerBytes = first.size();
    var dataSizeOffset = headerBytes - AudioTrim.UINT32_BYTES;
    var windowCount = 4;
    var pcmBytesPerWindow = 4000;
    var pcmBytes = windowCount * pcmBytesPerWindow;
    AudioTrim.put32(first, AudioTrim.RIFF_SIZE_OFFSET, headerBytes + pcmBytes - AudioTrim.RIFF_PAYLOAD_OFFSET);
    AudioTrim.put32(first, dataSizeOffset, pcmBytes);
    first.addAll(new [pcmBytesPerWindow]b);
    store.append(note, first);
    for (var i = 1; i < windowCount; i++) {
        var chunk = new [pcmBytesPerWindow]b;
        chunk[1600] = 99;
        store.append(note, chunk);
    }
    Test.assertEqual(0, AudioTrim.apply(store, note, startMs, startMs));
    Test.assertEqual(headerBytes + pcmBytes, note.bytes);
    Test.assertEqual(
        AudioTrim.TRIMMED_START | AudioTrim.TRIMMED_END,
        AudioTrim.apply(store, note, startMs, 900)
    );
    var expectedPcmBytes = (900 - startMs) * 16;
    Test.assertEqual(windowCount, note.chunks);
    Test.assertEqual(headerBytes + expectedPcmBytes, note.bytes);
    var header = NoteStorage.readChunk(note.id, 0) as Lang.ByteArray;
    Test.assertEqual(headerBytes + expectedFirstPcmBytes, header.size());
    if (startMs == 350) {
        Test.assertEqual(99, header[headerBytes]);
    }
    Test.assertEqual(
        headerBytes + expectedPcmBytes - AudioTrim.RIFF_PAYLOAD_OFFSET,
        AudioTrim.u32(header, AudioTrim.RIFF_SIZE_OFFSET)
    );
    Test.assertEqual(expectedPcmBytes, AudioTrim.u32(header, dataSizeOffset));
    var last = NoteStorage.readChunk(note.id, windowCount - 1) as Lang.ByteArray;
    Test.assertEqual(2400, last.size());
    Test.assertEqual(900 - startMs, AudioTrim.durationMs(note));
    store.remove(note);
}
