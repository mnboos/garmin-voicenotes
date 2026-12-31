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
function captureReportNamesFirstCause(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var recorder = new Recorder(store);
    var note = store.create(testFormat(), "ogg", NOTE_RECORDING);
    recorder.note = note;
    recorder.active = true;
    recorder.closing = true;
    recorder.onComplete();
    recorder.onData([1, 2]b);
    Test.assertEqual("Ended by the watch", recorder.report.reason);
    Test.assert(recorder.report.visible);
    Test.assertEqual(0, recorder.report.blocks);
    Test.assertEqual(1, recorder.report.lateBlocks);
    store.remove(note);

    var report = new CaptureReport();
    report.received(4, true);
    report.end("Stopped by user", true);
    report.end("Ended by the watch", false);
    report.finish(4);
    Test.assertEqual("Stopped by user", report.reason);
    Test.assert(!report.visible);
    return true;
}

(:test)
function headerOnlyRecordingCountsAsSilent(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var recorder = new Recorder(store);
    var sound = twoPageOpusNote(store);
    Test.assert(!recorder.holdsNoSound(sound));
    var headers = store.create(opusFormat(), "ogg", NOTE_RECORDING);
    store.append(headers, NoteStorage.readChunk(sound.id, 0) as Lang.ByteArray);
    Test.assert(recorder.holdsNoSound(headers));
    store.remove(sound);
    store.remove(headers);
    return true;
}

// Stands in for the companion build, where Direct Bluetooth can be sending a long note.
class TransferringApp extends VoicenotesApp {
    var transferring as Lang.Boolean = true;
    function initialize() {
        VoicenotesApp.initialize();
        notes = new Notes();
        upload = new Upload(notes);
        recorder = new TransferAwareRecorder(notes, self);
    }
    function stopDirectSync() as Void {
        transferring = false;
    }
}

class TransferAwareRecorder extends Recorder {
    var owner as TransferringApp;
    var starts as Lang.Number = 0;
    var overlapped as Lang.Boolean = false;
    function initialize(store as Notes, app as TransferringApp) {
        Recorder.initialize(store);
        owner = app;
    }
    function start() as Void {
        starts++;
        overlapped = owner.transferring;
    }
}

(:test)
function recordingStopsRunningNoteTransfer(logger as Test.Logger) as Lang.Boolean {
    var app = new TransferringApp();
    var recorder = app.recorder as TransferAwareRecorder;
    app.toggle();
    Test.assertEqual(1, recorder.starts);
    Test.assert(!recorder.overlapped);

    app.transferring = true;
    app.autoStartPending = true;
    app.autoStart();
    Test.assertEqual(2, recorder.starts);
    Test.assert(!recorder.overlapped);
    return true;
}

(:test)
function unreadCatalogueIsNotOverwritten(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = queuedNote(store);
    var reopened = new Notes();
    Test.assert(!reopened.loaded);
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
    recorder.restoreDraft();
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

(:test)
function seekTargetStaysWithinNote(logger as Test.Logger) as Lang.Boolean {
    Test.assertEqual(12000, AudioSeek.targetMs(7000, 5000, 20000));
    Test.assertEqual(2000, AudioSeek.targetMs(7000, -5000, 20000));
    Test.assertEqual(0, AudioSeek.targetMs(3000, -5000, 20000));
    Test.assertEqual(20000, AudioSeek.targetMs(17000, 5000, 20000));
    var once = AudioSeek.targetMs(7000, 5000, 20000);
    Test.assertEqual(17000, AudioSeek.targetMs(once, 5000, 20000));
    return true;
}

(:test)
function seekLabelsMatchButtonLayout(logger as Test.Logger) as Lang.Boolean {
    Test.assertEqual(5000, SeekButtons.deltaAt(0.14, 0.5, true));
    Test.assertEqual(-5000, SeekButtons.deltaAt(0.17, 0.69, true));
    Test.assertEqual(0, SeekButtons.deltaAt(0.5, 0.48, true));
    Test.assertEqual(0, SeekButtons.deltaAt(0.8, 0.48, true));
    Test.assertEqual(-5000, SeekButtons.deltaAt(0.2, 0.48, false));
    Test.assertEqual(5000, SeekButtons.deltaAt(0.8, 0.48, false));
    Test.assertEqual(0, SeekButtons.deltaAt(0.5, 0.48, false));
    Test.assertEqual(0, SeekButtons.deltaAt(0.2, 0.8, false));
    return true;
}

// Three seconds of 8 kHz PCM in uneven chunks. The header sizes are finalized.
function seekableWavNote(store as Notes) as Note {
    var note = store.create(testFormat(), "wav", NOTE_RECORDING);
    var first = [0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45,
        0x66, 0x6d, 0x74, 0x20, 16, 0, 0, 0, 1, 0, 1, 0, 0x40, 0x1f, 0, 0,
        0x80, 0x3e, 0, 0, 2, 0, 16, 0, 0x64, 0x61, 0x74, 0x61, 0, 0, 0, 0]b;
    AudioTrim.put32(first, AudioTrim.RIFF_SIZE_OFFSET, 48036);
    AudioTrim.put32(first, 40, 48000);
    first.addAll(new [7000]b);
    store.append(note, first);
    var sizes = [9000, 7999, 8001, 8000, 8000];
    for (var i = 0; i < sizes.size(); i++) {
        store.append(note, new [sizes[i]]b);
    }
    return note;
}

(:test)
function wavSeekFindsByteFromEitherDirection(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = seekableWavNote(store);
    Test.assertEqual(3000, AudioSeek.durationMs(note));
    // 1500 ms is PCM byte 24000, one byte into the fourth chunk.
    var nearStart = new ChunkPosition(0, 0);
    var nearEnd = new ChunkPosition(note.chunks, note.bytes);
    var origins = [nearStart, nearEnd] as Lang.Array<ChunkPosition>;
    for (var i = 0; i < origins.size(); i++) {
        var start = AudioSeek.locate(note, 1500, origins[i]) as PlaybackStart;
        Test.assertEqual(3, start.chunk.index);
        Test.assertEqual(24043, start.chunk.firstByte);
        Test.assertEqual(1, start.offset);
        Test.assertEqual(1500, start.positionMs);
        var header = start.prefix as Lang.ByteArray;
        Test.assertEqual(24036, AudioTrim.u32(header, AudioTrim.RIFF_SIZE_OFFSET));
        Test.assertEqual(24000, AudioTrim.u32(header, 40));
    }
    var whole = AudioSeek.locate(note, 0, nearEnd) as PlaybackStart;
    Test.assert(whole.prefix == null);
    Test.assertEqual(0, whole.chunk.index);
    Test.assert(AudioSeek.locate(note, 3000, nearStart) == null);
    store.remove(note);
    return true;
}

(:test)
function opusSeekStartsAtPageAndSkipsToTarget(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var note = twoPageOpusNote(store);
    Test.assertEqual(2000, AudioSeek.durationMs(note));
    var stored = NoteStorage.readChunk(note.id, 0) as Lang.ByteArray;
    var preSkipOffset = AudioTrim.OGG_HEADER_BYTES + 1 + AudioTrim.OPUS_PRE_SKIP_OFFSET;
    for (var near = 0; near <= note.chunks; near++) {
        var late = AudioSeek.locate(note, 1500, new ChunkPosition(near, 0)) as PlaybackStart;
        Test.assertEqual(2, late.chunk.index);
        Test.assertEqual(0, late.offset);
        Test.assertEqual(1500, late.positionMs);
        var header = late.prefix as Lang.ByteArray;
        Test.assertEqual(stored.size(), header.size());
        Test.assertEqual(500 * TEST_OPUS_GRANULES_PER_MS, AudioTrim.u16(header, preSkipOffset));
        Test.assert(validOggPage(header, 0));
        var early = AudioSeek.locate(note, 500, new ChunkPosition(near, 0)) as PlaybackStart;
        Test.assertEqual(1, early.chunk.index);
        Test.assertEqual(500, early.positionMs);
    }
    // The stored header keeps its own pre-skip.
    var after = NoteStorage.readChunk(note.id, 0) as Lang.ByteArray;
    Test.assertEqual(TEST_OPUS_PRE_SKIP, AudioTrim.u16(after, preSkipOffset));
    store.remove(note);
    return true;
}

(:test)
function opusSeekReadsPagesAcrossChunks(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var whole = twoPageOpusNote(store);
    var bytes = []b;
    for (var i = 0; i < whole.chunks; i++) {
        bytes.addAll(NoteStorage.readChunk(whole.id, i) as Lang.ByteArray);
    }
    var headers = (NoteStorage.readChunk(whole.id, 0) as Lang.ByteArray).size();
    var firstPage = (NoteStorage.readChunk(whole.id, 1) as Lang.ByteArray).size();
    // Split both page headers between chunks.
    var note = store.create(opusFormat(), "ogg", NOTE_RECORDING);
    store.append(note, bytes.slice(0, headers + 10));
    store.append(note, bytes.slice(headers + 10, headers + firstPage + 3));
    store.append(note, bytes.slice(headers + firstPage + 3, null));
    for (var near = 0; near <= note.chunks; near++) {
        var start = AudioSeek.locate(note, 1500, new ChunkPosition(near, 0)) as PlaybackStart;
        Test.assertEqual(1, start.chunk.index);
        Test.assertEqual(firstPage - 10, start.offset);
        Test.assertEqual(1500, start.positionMs);
    }
    store.remove(note);
    store.remove(whole);
    return true;
}

// Twelve one-second pages of about 32 kbit/s. Seeking must stay within the watchdog limit.
(:test)
function opusSeekHandlesHighBitrate(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var headers = twoPageOpusNote(store);
    var note = store.create(opusFormat(), "ogg", NOTE_RECORDING);
    var pending = NoteStorage.readChunk(headers.id, 0) as Lang.ByteArray;
    var headerBytes = pending.size();
    var segments = 16;
    var pageBytes = AudioTrim.OGG_HEADER_BYTES + segments + segments * 250;
    var pageGranules = TEST_OPUS_PAGE_MS * TEST_OPUS_GRANULES_PER_MS;
    for (var second = 1; second <= 12; second++) {
        var page = [0x4f, 0x67, 0x67, 0x53, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, segments]b;
        AudioTrim.put32(page, AudioTrim.OGG_GRANULE_OFFSET, TEST_OPUS_PRE_SKIP + second * pageGranules);
        for (var i = 0; i < segments; i++) {
            page.add(250);
        }
        page.addAll(new [segments * 250]b);
        pending.addAll(page);
        while (pending.size() >= 4096) {
            store.append(note, pending.slice(0, 4096));
            pending = pending.slice(4096, null);
        }
    }
    store.append(note, pending);
    var fromEnd = new ChunkPosition(note.chunks - 1, 0);
    var targets = [6500, 1500];
    for (var i = 0; i < targets.size(); i++) {
        var start = AudioSeek.locate(note, targets[i], fromEnd) as PlaybackStart;
        Test.assertEqual(targets[i], start.positionMs);
        Test.assertEqual(
            headerBytes + (targets[i] / 1000) * pageBytes,
            start.chunk.index * 4096 + start.offset
        );
    }
    store.remove(note);
    store.remove(headers);
    return true;
}

(:test)
function opusSeekReadsHeadersAcrossChunks(logger as Test.Logger) as Lang.Boolean {
    var store = new Notes();
    var whole = twoPageOpusNote(store);
    var headers = NoteStorage.readChunk(whole.id, 0) as Lang.ByteArray;
    var headLength = AudioTrim.pageLength(headers, 0) as Lang.Number;
    var note = store.create(opusFormat(), "ogg", NOTE_RECORDING);
    store.append(note, headers.slice(0, headLength));
    store.append(note, headers.slice(headLength, headLength + 20));
    store.append(note, headers.slice(headLength + 20, null));
    store.append(note, NoteStorage.readChunk(whole.id, 1) as Lang.ByteArray);
    store.append(note, NoteStorage.readChunk(whole.id, 2) as Lang.ByteArray);
    for (var near = 0; near <= note.chunks; near++) {
        var late = AudioSeek.locate(note, 1500, new ChunkPosition(near, 0)) as PlaybackStart;
        Test.assertEqual(4, late.chunk.index);
        Test.assertEqual(headers.size(), (late.prefix as Lang.ByteArray).size());
        var early = AudioSeek.locate(note, 500, new ChunkPosition(near, 0)) as PlaybackStart;
        Test.assertEqual(3, early.chunk.index);
        Test.assertEqual(0, early.offset);
        Test.assertEqual(500, early.positionMs);
    }
    store.remove(note);
    store.remove(whole);
    return true;
}
