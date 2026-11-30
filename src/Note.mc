import Toybox.Application;
import Toybox.Lang;

(:background)
class NoteFormat {
    var container as Lang.Number;
    var codec as Lang.Number;
    var frequency as Lang.Number;
    var channels as Lang.Number;

    function initialize(
        container as Lang.Number,
        codec as Lang.Number,
        frequency as Lang.Number,
        channels as Lang.Number
    ) {
        self.container = container;
        self.codec = codec;
        self.frequency = frequency;
        self.channels = channels;
    }

    function toArray() as [Lang.Number, Lang.Number, Lang.Number, Lang.Number] {
        return [container, codec, frequency, channels];
    }
}

(:background)
enum NoteState {
    NOTE_DRAFT,
    NOTE_RECORDING,
    NOTE_SAVED,
    NOTE_INTERRUPTED,
    NOTE_DELETING
}

(:background)
class Note {
    var id as Lang.String;
    var created as Lang.Number;
    var state as NoteState;
    var extension as Lang.String;
    var format as NoteFormat;
    var chunks as Lang.Number = 0;
    var bytes as Lang.Number = 0;
    var seconds as Lang.Number = 0;
    var uploaded as Lang.Boolean = false;

    function initialize(
        id as Lang.String,
        created as Lang.Number,
        state as NoteState,
        extension as Lang.String,
        format as NoteFormat
    ) {
        self.id = id;
        self.created = created;
        self.state = state;
        self.extension = extension;
        self.format = format;
    }
}

(:background)
module NoteStorage {
    const CATALOGUE_KEY = "notes";

    function chunkKey(id as Lang.String, index as Lang.Number) as Lang.String {
        return id + ":" + index;
    }

    function readChunk(id as Lang.String, index as Lang.Number) as Lang.ByteArray? {
        var data = Application.Storage.getValue(chunkKey(id, index));
        return data instanceof Lang.ByteArray ? data : null;
    }

    function hasChunk(id as Lang.String, index as Lang.Number) as Lang.Boolean {
        return Application.Storage.getValue(chunkKey(id, index)) != null;
    }

    function writeChunk(id as Lang.String, index as Lang.Number, data as Lang.ByteArray) as Void {
        Application.Storage.setValue(chunkKey(id, index), data);
    }

    function deleteChunk(id as Lang.String, index as Lang.Number) as Void {
        Application.Storage.deleteValue(chunkKey(id, index));
    }

    function phoneReceiptKey(id as Lang.String) as Lang.String {
        return "phone:" + id;
    }

    function hasPhoneReceipt(id as Lang.String) as Lang.Boolean {
        return true.equals(Application.Storage.getValue(phoneReceiptKey(id)));
    }

    function savePhoneReceipt(id as Lang.String) as Void {
        Application.Storage.setValue(phoneReceiptKey(id), true);
    }

    function deletePhoneReceipt(id as Lang.String) as Void {
        Application.Storage.deleteValue(phoneReceiptKey(id));
    }

    // The catalogue and server metadata use the same state strings.
    function encodeState(state as NoteState) as Lang.String {
        switch (state) {
            case NOTE_DRAFT:
                return "draft";
            case NOTE_RECORDING:
                return "recording";
            case NOTE_SAVED:
                return "saved";
            case NOTE_INTERRUPTED:
                return "interrupted";
            case NOTE_DELETING:
                return "deleting";
        }
        throw new Lang.InvalidValueException("Invalid note state");
    }

    function decodeState(state as Lang.String) as NoteState {
        switch (state) {
            case "draft":
                return NOTE_DRAFT;
            case "recording":
                return NOTE_RECORDING;
            case "saved":
                return NOTE_SAVED;
            case "interrupted":
                return NOTE_INTERRUPTED;
            case "deleting":
                return NOTE_DELETING;
        }
        throw new Lang.InvalidValueException("Invalid note state");
    }

    function load() as Lang.Array<Note> {
        var notes = [] as Lang.Array<Note>;
        var stored = Application.Storage.getValue(CATALOGUE_KEY);
        if (stored == null) {
            return notes;
        }
        if (!(stored instanceof Lang.Array)) {
            throw new Lang.InvalidValueException("Invalid note catalogue");
        }
        for (var i = 0; i < stored.size(); i++) {
            var record = stored[i];
            if (!(record instanceof Lang.Dictionary)) {
                throw new Lang.InvalidValueException("Invalid note record");
            }
            notes.add(decode(record));
        }
        return notes;
    }

    function decode(
        record as Lang.Dictionary<Application.Storage.KeyType, Application.Storage.ValueType>
    ) as Note {
        var id = record["id"];
        var created = record["created"];
        var state = record["state"];
        var extension = record["extension"];
        var seconds = record["seconds"];
        var bytes = record["bytes"];
        var chunks = record["chunks"];
        var storedFormat = record["format"];
        if (
            !(id instanceof Lang.String) ||
            !(created instanceof Lang.Number) ||
            !(state instanceof Lang.String) ||
            !(extension instanceof Lang.String) ||
            !(seconds instanceof Lang.Number) ||
            !(bytes instanceof Lang.Number) ||
            !(chunks instanceof Lang.Number) ||
            !(storedFormat instanceof Lang.Array) ||
            storedFormat.size() != 4
        ) {
            throw new Lang.InvalidValueException("Invalid note fields");
        }
        var container = storedFormat[0];
        var codec = storedFormat[1];
        var frequency = storedFormat[2];
        var channels = storedFormat[3];
        if (
            !(container instanceof Lang.Number) ||
            !(codec instanceof Lang.Number) ||
            !(frequency instanceof Lang.Number) ||
            !(channels instanceof Lang.Number)
        ) {
            throw new Lang.InvalidValueException("Invalid note audio format");
        }
        var format = new NoteFormat(container, codec, frequency, channels);
        var note = new Note(id, created, decodeState(state), extension, format);
        note.seconds = seconds;
        note.bytes = bytes;
        note.chunks = chunks;
        var uploaded = record["uploaded"];
        note.uploaded = uploaded instanceof Lang.Boolean && uploaded;
        return note;
    }

    function save(notes as Lang.Array<Note>) as Void {
        var records = [] as Lang.Array<Application.Storage.ValueType>;
        for (var i = 0; i < notes.size(); i++) {
            var note = notes[i];
            var record =
                ({
                    "id" => note.id,
                    "created" => note.created,
                    "chunks" => note.chunks,
                    "bytes" => note.bytes,
                    "seconds" => note.seconds,
                    "state" => encodeState(note.state),
                    "extension" => note.extension,
                    "format" => note.format.toArray()
                }) as Lang.Dictionary<Application.Storage.KeyType, Application.Storage.ValueType>;
            if (note.uploaded) {
                record["uploaded"] = true;
            }
            records.add(record);
        }
        Application.Storage.setValue(CATALOGUE_KEY, records);
    }
}
