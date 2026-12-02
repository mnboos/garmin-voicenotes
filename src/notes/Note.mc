import Toybox.Application;
import Toybox.Lang;

(:background)
typedef StoredNoteRecord as
    Lang.Dictionary<Application.Storage.KeyType, Application.Storage.ValueType>;

(:background)
enum NoteState {
    NOTE_DRAFT = "draft",
    NOTE_RECORDING = "recording",
    NOTE_SAVED = "saved",
    NOTE_INTERRUPTED = "interrupted",
    NOTE_DELETING = "deleting"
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
    var durationMs as Lang.Number? = null;
    var uploaded as Lang.Boolean = false;
    var synced as Lang.Number = 0;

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

    function isState(expected as NoteState) as Lang.Boolean {
        // Storage can return a different string object for the same state.
        return expected.equals(state);
    }

    function setDurationMs(length as Lang.Number) as Void {
        durationMs = length;
        seconds = length / 1000;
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

    function decodeState(state as Lang.String) as NoteState {
        switch (state) {
            case NOTE_DRAFT:
            case NOTE_RECORDING:
            case NOTE_SAVED:
            case NOTE_INTERRUPTED:
            case NOTE_DELETING:
                return state as NoteState;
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

    function requiredString(record as StoredNoteRecord, key as Lang.String) as Lang.String {
        var value = FieldDecode.string(record[key]);
        if (value != null) {
            return value;
        }
        throw new Lang.InvalidValueException("Expected string in note field " + key);
    }

    function requiredNumber(record as StoredNoteRecord, key as Lang.String) as Lang.Number {
        var value = FieldDecode.number(record[key]);
        if (value != null) {
            return value;
        }
        throw new Lang.InvalidValueException("Expected number in note field " + key);
    }

    function decodeFormat(storedFormat as Application.Storage.ValueType) as NoteFormat {
        if (!(storedFormat instanceof Lang.Array) || storedFormat.size() != 4) {
            throw new Lang.InvalidValueException("Invalid note audio format");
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
        return new NoteFormat(container, codec, frequency, channels);
    }

    function decode(record as StoredNoteRecord) as Note {
        var note = new Note(
            requiredString(record, "id"),
            requiredNumber(record, "created"),
            decodeState(requiredString(record, "state")),
            requiredString(record, "extension"),
            decodeFormat(record["format"])
        );
        note.seconds = requiredNumber(record, "seconds");
        note.durationMs = FieldDecode.number(record["durationMs"]);
        note.bytes = requiredNumber(record, "bytes");
        note.chunks = requiredNumber(record, "chunks");
        var uploaded = record["uploaded"];
        note.uploaded = uploaded instanceof Lang.Boolean && uploaded;
        var synced = FieldDecode.number(record["synced"]);
        note.synced = synced != null ? synced : 0;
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
                    "synced" => note.synced,
                    "uploaded" => note.uploaded,
                    "state" => note.state,
                    "extension" => note.extension,
                    "format" => note.format.toArray()
                }) as StoredNoteRecord;
            var duration = note.durationMs;
            if (duration != null) {
                record["durationMs"] = duration;
            }
            records.add(record);
        }
        Application.Storage.setValue(CATALOGUE_KEY, records);
    }
}
