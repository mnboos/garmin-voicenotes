import Toybox.Application;
import Toybox.Audio;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Time;

class Notes {
    const SEQUENCE_KEY = "sequence";
    const CAPTURE_PROGRESS_KEY = "recordingProgress";
    const INSTALLATION_KEY = "installation";
    const SECONDS_PER_DAY = 86400;

    // Loaded on first use, so the app can draw its first screen before reading the catalogue.
    var items as Lang.Array<Note> = [] as Lang.Array<Note>;
    var loaded as Lang.Boolean = false;
    function initialize() {}
    // Returns the catalogue, reading it from storage first if needed.
    function list() as Lang.Array<Note> {
        ensureLoaded();
        return items;
    }
    function ensureLoaded() as Void {
        if (loaded) {
            return;
        }
        items = NoteStorage.load();
        loaded = true;
        var changed = restoreCaptureProgress();
        for (var i = items.size() - 1; i >= 0; i--) {
            var item = items[i];
            if (item.isState(NOTE_DELETING)) {
                finishRemoval(item);
            } else if (item.isState(NOTE_RECORDING) || item.isState(NOTE_INTERRUPTED)) {
                // Discard the window that never committed to the catalog.
                NoteStorage.deleteChunk(item.id, item.chunks);
                changed = changed || !item.isState(NOTE_INTERRUPTED);
                item.state = NOTE_INTERRUPTED;
            } else if (item.isState(NOTE_DRAFT)) {
                // Keep the committed draft available for the user's decision.
                NoteStorage.deleteChunk(item.id, item.chunks);
            }
        }
        // Rewriting the whole catalogue is slow, so only do it when recovery changed it.
        if (changed) {
            save();
        }
    }
    // One recording can be active. Its progress can be newer than the catalogue after a restart.
    function restoreCaptureProgress() as Lang.Boolean {
        var progress = Application.Storage.getValue(CAPTURE_PROGRESS_KEY);
        if (!(progress instanceof Lang.Dictionary)) {
            return false;
        }
        var id = FieldDecode.string(progress["id"]);
        var chunks = FieldDecode.number(progress["chunks"]);
        var bytes = FieldDecode.number(progress["bytes"]);
        var seconds = FieldDecode.number(progress["seconds"]);
        if (id == null || chunks == null || bytes == null || seconds == null || seconds < 0) {
            return false;
        }
        for (var i = 0; i < items.size(); i++) {
            var note = items[i];
            if (note.id.equals(id) && (note.isState(NOTE_RECORDING) || note.isState(NOTE_DRAFT))) {
                if (
                    chunks > note.chunks &&
                    bytes > note.bytes &&
                    NoteStorage.hasChunk(id, chunks - 1)
                ) {
                    note.chunks = chunks;
                    note.bytes = bytes;
                    note.seconds = seconds;
                    return true;
                }
                return false;
            }
        }
        return false;
    }
    function save() as Void {
        // Never write an unread catalogue over the stored one.
        ensureLoaded();
        NoteStorage.save(items);
    }
    function create(
        format as Audio.AudioFormat,
        extension as Lang.String,
        state as NoteState
    ) as Note {
        var seq = Application.Storage.getValue(SEQUENCE_KEY);
        if (!(seq instanceof Lang.Number)) {
            seq = 0;
        }
        seq += 1;
        Application.Storage.setValue(SEQUENCE_KEY, seq);
        var installation = Application.Storage.getValue(INSTALLATION_KEY);
        if (!(installation instanceof Lang.String)) {
            installation = Math.rand().format("%x") + Math.rand().format("%x");
            Application.Storage.setValue(INSTALLATION_KEY, installation);
        }
        var id = installation + "-" + Time.now().value().toString() + "-" + seq.toString();
        var container = format[:containerFormat];
        var codec = format[:codec];
        var frequency = format[:frequency];
        var channels = format[:channels];
        if (container == null || codec == null || frequency == null || channels == null) {
            throw new Lang.InvalidValueException("Invalid note audio format");
        }
        ensureLoaded();
        var note = new Note(
            id,
            Time.now().value(),
            state,
            extension,
            new NoteFormat(container, codec, frequency, channels)
        );
        items.add(note);
        try {
            save();
        } catch (e) {
            items.remove(note);
            throw e;
        }
        return note;
    }
    function append(note as Note, data as Lang.ByteArray) as Void {
        // Commit the audio block before updating its recovery information.
        var index = note.chunks;
        NoteStorage.writeChunk(note.id, index, data);
        note.chunks += 1;
        note.bytes += data.size();
        try {
            Application.Storage.setValue(CAPTURE_PROGRESS_KEY, {
                "id" => note.id,
                "chunks" => note.chunks,
                "bytes" => note.bytes,
                "seconds" => note.seconds
            });
        } catch (e) {
            note.chunks -= 1;
            note.bytes -= data.size();
            NoteStorage.deleteChunk(note.id, index);
            throw e;
        }
    }
    function format(note as Note) as Audio.AudioFormat {
        var f = note.format;
        if (
            f.container < Audio.CONTAINER_WAV ||
            f.container > Audio.CONTAINER_OGG ||
            f.codec < Audio.CODEC_LPCM ||
            f.codec > Audio.CODEC_OPUS ||
            f.frequency < Audio.FREQ_8_KHZ ||
            f.frequency > Audio.FREQ_44_1_KHZ ||
            f.channels < Audio.CHANNEL_MONO ||
            f.channels > Audio.CHANNEL_STEREO
        ) {
            throw new Lang.InvalidValueException("Invalid note audio format");
        }
        return {
            :containerFormat => f.container as Audio.ContainerFormat,
            :codec => f.codec as Audio.Codec,
            :frequency => f.frequency as Audio.SamplingFrequency,
            :channels => f.channels as Audio.ChannelMode
        };
    }
    // The phone can delete notes from storage while the app is open.
    function reload() as Void {
        if (!loaded) {
            // The first read also recovers interrupted recordings.
            ensureLoaded();
            return;
        }
        items = NoteStorage.load();
    }
    function remove(note as Note) as Void {
        ensureLoaded();
        NoteRemoval.remove(items, note);
    }
    function removeSynced(now as Lang.Number) as Void {
        ensureLoaded();
        var days = Settings.retentionDays();
        var changed = false;
        for (var i = items.size() - 1; i >= 0; i--) {
            var note = items[i];
            if (!SyncTargets.delivered(note)) {
                changed = changed || note.synced != 0;
                note.synced = 0;
            } else if (note.synced == 0) {
                note.synced = now;
                changed = true;
            }
            if (note.synced > 0 && days >= 0 && now - note.synced >= days * SECONDS_PER_DAY) {
                remove(note);
            }
        }
        if (changed) {
            save();
        }
    }
    function finishRemoval(note as Note) as Void {
        NoteRemoval.finish(items, note);
    }
}
