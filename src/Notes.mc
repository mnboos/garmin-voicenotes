import Toybox.Application;
import Toybox.Audio;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Time;

class Notes {
    var items as Lang.Array<Note>;
    function initialize() {
        items = NoteStorage.load();
        for (var i = items.size() - 1; i >= 0; i--) {
            var item = items[i];
            if ("deleting".equals(item.state)) {
                finishRemoval(item);
            } else if ("recording".equals(item.state) || "interrupted".equals(item.state)) {
                // Discard the window that never committed to the catalog.
                Application.Storage.deleteValue(item.id + ":" + item.chunks);
                item.state = "interrupted";
            } else if ("draft".equals(item.state)) {
                // Keep the committed draft available for the user's decision.
                Application.Storage.deleteValue(item.id + ":" + item.chunks);
            }
        }
        save();
    }
    function save() as Void {
        NoteStorage.save(items);
    }
    function create(format as Audio.AudioFormat, extension as Lang.String, state as Lang.String) as Note {
        if (items.size() >= 40) {
            throw new Lang.InvalidValueException("Storage full");
        }
        var seq = Application.Storage.getValue("sequence");
        if (!(seq instanceof Lang.Number)) {
            seq = 0;
        }
        seq += 1;
        Application.Storage.setValue("sequence", seq);
        var installation = Application.Storage.getValue("installation");
        if (!(installation instanceof Lang.String)) {
            installation = Math.rand().format("%x") + Math.rand().format("%x");
            Application.Storage.setValue("installation", installation);
        }
        var id = installation + "-" + Time.now().value().toString() + "-" + seq.toString();
        var container = format[:containerFormat];
        var codec = format[:codec];
        var frequency = format[:frequency];
        var channels = format[:channels];
        if (container == null || codec == null || frequency == null || channels == null) {
            throw new Lang.InvalidValueException("Invalid note audio format");
        }
        var note = new Note(id, Time.now().value(), state, extension, [container, codec, frequency, channels]);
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
        var key = note.id + ":" + note.chunks;
        Application.Storage.setValue(key, data);
        note.chunks += 1;
        note.bytes += data.size();
        try {
            save();
        } catch (e) {
            note.chunks -= 1;
            note.bytes -= data.size();
            Application.Storage.deleteValue(key);
            throw e;
        }
    }
    function read(note as Note, index as Lang.Number) as Lang.ByteArray? {
        var data = Application.Storage.getValue(note.id + ":" + index);
        return data instanceof Lang.ByteArray ? data : null;
    }
    function format(note as Note) as Audio.AudioFormat {
        var f = note.format;
        if (
            f[0] < Audio.CONTAINER_WAV || f[0] > Audio.CONTAINER_OGG ||
            f[1] < Audio.CODEC_LPCM || f[1] > Audio.CODEC_OPUS ||
            f[2] < Audio.FREQ_8_KHZ || f[2] > Audio.FREQ_44_1_KHZ ||
            f[3] < Audio.CHANNEL_MONO || f[3] > Audio.CHANNEL_STEREO
        ) {
            throw new Lang.InvalidValueException("Invalid note audio format");
        }
        return {
            :containerFormat => f[0] as Audio.ContainerFormat,
            :codec => f[1] as Audio.Codec,
            :frequency => f[2] as Audio.SamplingFrequency,
            :channels => f[3] as Audio.ChannelMode
        };
    }
    function remove(note as Note) as Void {
        var previous = note.state;
        note.state = "deleting";
        try {
            save();
        } catch (e) {
            note.state = previous;
            throw e;
        }
        finishRemoval(note);
    }
    function finishRemoval(note as Note) as Void {
        for (var i = 0; i < note.chunks; i++) {
            Application.Storage.deleteValue(note.id + ":" + i);
        }
        Application.Storage.deleteValue("phone:" + note.id);
        Application.Storage.deleteValue(SyncTargets.key(note));
        Application.Storage.deleteValue("sent:" + note.id);
        Application.Storage.deleteValue("upload:" + note.id);
        Application.Storage.deleteValue("retry:" + note.id);
        items.remove(note);
        save();
    }
}
