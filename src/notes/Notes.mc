import Toybox.Application;
import Toybox.Audio;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Time;

class Notes {
    const SEQUENCE_KEY = "sequence";
    const INSTALLATION_KEY = "installation";
    const SECONDS_PER_DAY = 86400;

    var items as Lang.Array<Note>;
    function initialize() {
        items = NoteStorage.load();
        for (var i = items.size() - 1; i >= 0; i--) {
            var item = items[i];
            if (item.isState(NOTE_DELETING)) {
                finishRemoval(item);
            } else if (item.isState(NOTE_RECORDING) || item.isState(NOTE_INTERRUPTED)) {
                // Discard the window that never committed to the catalog.
                NoteStorage.deleteChunk(item.id, item.chunks);
                item.state = NOTE_INTERRUPTED;
            } else if (item.isState(NOTE_DRAFT)) {
                // Keep the committed draft available for the user's decision.
                NoteStorage.deleteChunk(item.id, item.chunks);
            }
        }
        save();
    }
    function save() as Void {
        NoteStorage.save(items);
    }
    function create(
        format as Audio.AudioFormat,
        extension as Lang.String,
        state as NoteState
    ) as Note {
        if (items.size() >= 40) {
            throw new Lang.InvalidValueException("Storage full");
        }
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
        // Write audio before publishing it in the catalogue.
        var index = note.chunks;
        NoteStorage.writeChunk(note.id, index, data);
        note.chunks += 1;
        note.bytes += data.size();
        try {
            save();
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
    function remove(note as Note) as Void {
        var previous = note.state;
        note.state = NOTE_DELETING;
        try {
            save();
        } catch (e) {
            note.state = previous;
            throw e;
        }
        finishRemoval(note);
    }
    // Records when notes finish syncing and deletes them per the After sync setting.
    // Returns the number of deleted notes.
    function removeSynced(now as Lang.Number) as Lang.Number {
        var days = Settings.afterSync();
        var removed = 0;
        var changed = false;
        for (var i = items.size() - 1; i >= 0; i--) {
            var note = items[i];
            if (note.bytes <= 0 || !(note.isState(NOTE_SAVED) || note.isState(NOTE_INTERRUPTED))) {
                continue;
            }
            if (!SyncTargets.delivered(note)) {
                // A resync starts the retention period again once it completes.
                if (note.synced != 0) {
                    note.synced = 0;
                    changed = true;
                }
                continue;
            }
            if (note.synced == 0) {
                note.synced = now;
                changed = true;
            }
            if (days != Settings.KEEP_AFTER_SYNC && now - note.synced >= days * SECONDS_PER_DAY) {
                remove(note);
                removed++;
            }
        }
        if (changed) {
            save();
        }
        return removed;
    }
    function finishRemoval(note as Note) as Void {
        for (var i = 0; i < note.chunks; i++) {
            NoteStorage.deleteChunk(note.id, i);
        }
        NoteStorage.deletePhoneReceipt(note.id);
        SyncTargets.clear(note);
        items.remove(note);
        save();
    }
}
