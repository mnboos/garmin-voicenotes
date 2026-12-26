import Toybox.Lang;

// Steps through the Ogg pages of a note. Pages and their headers can span stored chunks.
class OggPages {
    var note as Note;
    var index as Lang.Number = 0;
    var offset as Lang.Number = 0;
    var granule as Lang.Number = AudioTrim.NO_GRANULE;
    var length as Lang.Number = 0;
    var data as Lang.ByteArray = []b;

    function initialize(owner as Note) {
        note = owner;
    }

    function endsBy(target as Lang.Number) as Lang.Boolean {
        return granule >= 0 && granule <= target;
    }

    // Finds the first page that begins in this chunk.
    function findFrom(chunk as Lang.Number) as Lang.Boolean {
        var chunkData = NoteStorage.readChunk(note.id, chunk);
        if (chunkData == null) {
            return false;
        }
        // indexOf runs natively. A byte loop could exceed the watchdog limit.
        var at = 0;
        while (at < chunkData.size()) {
            var ahead = chunkData.slice(at, null).indexOf(AudioTrim.OGG_CAPTURE_BYTE);
            if (ahead < 0) {
                return false;
            }
            at += ahead;
            if (moveTo(chunk, at)) {
                return true;
            }
            at++;
        }
        return false;
    }

    function next() as Lang.Boolean {
        return moveTo(index, offset + length);
    }

    function moveTo(chunk as Lang.Number, at as Lang.Number) as Lang.Boolean {
        if (chunk != index || data.size() == 0) {
            if (!load(chunk)) {
                return false;
            }
        }
        while (at >= data.size()) {
            at -= data.size();
            if (!load(index + 1)) {
                return false;
            }
        }
        offset = at;
        var header = headerBytes();
        if (
            header == null ||
            !AudioTrim.hasTag(header, 0, "OggS") ||
            header[AudioTrim.OGG_VERSION_OFFSET] != 0
        ) {
            return false;
        }
        granule = AudioTrim.granuleAt(header, 0);
        length = header.size();
        for (var i = AudioTrim.OGG_HEADER_BYTES; i < header.size(); i++) {
            length += header[i];
        }
        return true;
    }

    function load(chunk as Lang.Number) as Lang.Boolean {
        var chunkData = chunk < note.chunks ? NoteStorage.readChunk(note.id, chunk) : null;
        if (chunkData == null || chunkData.size() == 0) {
            return false;
        }
        index = chunk;
        data = chunkData;
        return true;
    }

    function headerBytes() as Lang.ByteArray? {
        var fixed = bytesAt(AudioTrim.OGG_HEADER_BYTES);
        if (fixed == null) {
            return null;
        }
        return bytesAt(AudioTrim.OGG_HEADER_BYTES + fixed[AudioTrim.OGG_SEGMENT_COUNT_OFFSET]);
    }

    function bytesAt(count as Lang.Number) as Lang.ByteArray? {
        var end = offset + count;
        if (end <= data.size()) {
            return data.slice(offset, end);
        }
        var bytes = data.slice(offset, null);
        var following = index + 1;
        while (bytes.size() < count) {
            var more = following < note.chunks ? NoteStorage.readChunk(note.id, following) : null;
            if (more == null || more.size() == 0) {
                return null;
            }
            var missing = count - bytes.size();
            bytes.addAll(missing < more.size() ? more.slice(0, missing) : more);
            following++;
        }
        return bytes;
    }
}
