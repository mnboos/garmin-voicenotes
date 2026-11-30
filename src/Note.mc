import Toybox.Application;
import Toybox.Lang;

(:background)
typedef NoteFormat as [Lang.Number, Lang.Number, Lang.Number, Lang.Number];

(:background)
class Note {
    var id as Lang.String;
    var created as Lang.Number;
    var state as Lang.String;
    var extension as Lang.String;
    var format as NoteFormat;
    var chunks as Lang.Number = 0;
    var bytes as Lang.Number = 0;
    var seconds as Lang.Number = 0;
    var uploaded as Lang.Boolean = false;

    function initialize(
        id as Lang.String,
        created as Lang.Number,
        state as Lang.String,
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
    function load() as Lang.Array<Note> {
        var notes = [] as Lang.Array<Note>;
        var stored = Application.Storage.getValue("notes");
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

    function decode(record as Lang.Dictionary<Application.Storage.KeyType, Application.Storage.ValueType>) as Note {
        var id = record["id"];
        var created = record["created"];
        var state = record["state"];
        var extension = record["extension"];
        var seconds = record["seconds"];
        var bytes = record["bytes"];
        var chunks = record["chunks"];
        var storedFormat = record["format"];
        if (
            !(id instanceof Lang.String) || !(created instanceof Lang.Number) ||
            !(state instanceof Lang.String) || !(extension instanceof Lang.String) ||
            !(seconds instanceof Lang.Number) || !(bytes instanceof Lang.Number) ||
            !(chunks instanceof Lang.Number) || !(storedFormat instanceof Lang.Array) ||
            storedFormat.size() != 4
        ) {
            throw new Lang.InvalidValueException("Invalid note fields");
        }
        var container = storedFormat[0];
        var codec = storedFormat[1];
        var frequency = storedFormat[2];
        var channels = storedFormat[3];
        if (
            !(container instanceof Lang.Number) || !(codec instanceof Lang.Number) ||
            !(frequency instanceof Lang.Number) || !(channels instanceof Lang.Number)
        ) {
            throw new Lang.InvalidValueException("Invalid note audio format");
        }
        var note = new Note(id, created, state, extension, [container, codec, frequency, channels]);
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
            var record = {
                "id" => note.id,
                "created" => note.created,
                "chunks" => note.chunks,
                "bytes" => note.bytes,
                "seconds" => note.seconds,
                "state" => note.state,
                "extension" => note.extension,
                "format" => note.format
            } as Lang.Dictionary<Application.Storage.KeyType, Application.Storage.ValueType>;
            if (note.uploaded) {
                record["uploaded"] = true;
            }
            records.add(record);
        }
        Application.Storage.setValue("notes", records);
    }
}
