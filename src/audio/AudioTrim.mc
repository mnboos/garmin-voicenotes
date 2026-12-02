import Toybox.Audio;
import Toybox.Lang;

// Removes the start and end feedback from a finished recording in place.
module AudioTrim {
    const TRIMMED_START = 1;
    const TRIMMED_END = 2;
    const OPUS_SAMPLES_PER_MS = 48;
    const MAX_PRE_SKIP = 65535;
    const OGG_HEADER = 27;
    const OGG_FLAG_BOS = 0x02;
    const OGG_FLAG_EOS = 0x04;
    const OGG_CRC_POLY = 0x04c11db7;
    const NO_GRANULE = -1;
    const BAD_GRANULE = -2;

    var crcTable as Lang.Array<Lang.Number>? = null;

    // Drops startMs from the beginning and everything after endAtMs (when set).
    // Returns TRIMMED_START and/or TRIMMED_END for the parts that changed.
    function apply(
        store as Notes,
        note as Note,
        startMs as Lang.Number,
        endAtMs as Lang.Number?
    ) as Lang.Number {
        if (note.chunks == 0 || note.bytes == 0 || (startMs <= 0 && endAtMs == null)) {
            return 0;
        }
        var f = note.format;
        if (f.container == Audio.CONTAINER_OGG && f.codec == Audio.CODEC_OPUS) {
            return trimOpus(store, note, startMs, endAtMs);
        }
        if (f.container == Audio.CONTAINER_WAV && f.codec == Audio.CODEC_LPCM) {
            return trimWav(store, note, startMs, endAtMs);
        }
        return 0;
    }

    // Ogg Opus: raise the pre-skip in OpusHead to drop samples at the start and
    // lower the final granule position to drop samples at the end (RFC 7845).
    function trimOpus(
        store as Notes,
        note as Note,
        startMs as Lang.Number,
        endAtMs as Lang.Number?
    ) as Lang.Number {
        var first = NoteStorage.readChunk(note.id, 0);
        if (first == null) {
            return 0;
        }
        var head = opusHeadOffset(first);
        if (head == null) {
            Log.warn("Trim recording", "no OpusHead page");
            return 0;
        }
        var preSkip = u16(first, head + 10);
        var result = 0;
        if (endAtMs != null && trimOpusEnd(store, note, preSkip + endAtMs * OPUS_SAMPLES_PER_MS)) {
            result |= TRIMMED_END;
        }
        if (startMs > 0) {
            // Re-read: the end trim may have rewritten the first chunk.
            first = NoteStorage.readChunk(note.id, 0);
            if (first != null && opusHeadOffset(first) == head) {
                var raised = preSkip + startMs * OPUS_SAMPLES_PER_MS;
                if (raised > MAX_PRE_SKIP) {
                    raised = MAX_PRE_SKIP;
                }
                first[head + 10] = raised & 0xff;
                first[head + 11] = (raised >> 8) & 0xff;
                seal(first, 0, pageLength(first, 0) as Lang.Number);
                NoteStorage.writeChunk(note.id, 0, first);
                result |= TRIMMED_START;
            }
        }
        return result;
    }

    // Offset of the OpusHead packet in the first Ogg page, or null.
    function opusHeadOffset(data as Lang.ByteArray) as Lang.Number? {
        var length = pageLength(data, 0);
        if (length == null || (data[5] & OGG_FLAG_BOS) == 0) {
            return null;
        }
        var body = OGG_HEADER + data[26];
        if (length - body < 19 || !hasTag(data, body, "OpusHead")) {
            return null;
        }
        return body;
    }

    function trimOpusEnd(store as Notes, note as Note, target as Lang.Number) as Lang.Boolean {
        var tail = new OggTail(note);
        if (!tail.load()) {
            return false;
        }
        // Positions are absolute file offsets.
        var end = note.bytes;
        var lastStart = tail.pageEndingAt(end);
        if (lastStart == null) {
            Log.warn("Trim recording", "no final Ogg page");
            return false;
        }
        while (true) {
            var granule = granuleAt(tail.data, lastStart - tail.base);
            if (granule < 0 || target >= granule) {
                // Nothing to cut, or the stream does not allow it.
                return false;
            }
            var previousStart = tail.pageEndingAt(lastStart);
            if (previousStart == null) {
                return false;
            }
            var previousGranule = granuleAt(tail.data, previousStart - tail.base);
            if (previousGranule < 0) {
                return false;
            }
            if (target >= previousGranule) {
                // End trimming within the final page.
                setGranule(tail.data, lastStart - tail.base, target);
                break;
            }
            // The target lies before this page: drop it and end on the previous one.
            end = lastStart;
            lastStart = previousStart;
        }
        var at = lastStart - tail.base;
        tail.data[at + 5] = tail.data[at + 5] | OGG_FLAG_EOS;
        seal(tail.data, at, end - lastStart);
        var count = note.chunks;
        tail.store(end);
        commit(store, note, count);
        return true;
    }

    // WAV: cut whole samples. The start is cut from the first window and any
    // remainder in later windows is silenced, so window indices stay stable.
    function trimWav(
        store as Notes,
        note as Note,
        startMs as Lang.Number,
        endAtMs as Lang.Number?
    ) as Lang.Number {
        var first = NoteStorage.readChunk(note.id, 0);
        if (first == null) {
            return 0;
        }
        var info = wavInfo(first);
        if (info == null) {
            Log.warn("Trim recording", "unknown WAV header");
            return 0;
        }
        var dataOffset = info[0];
        var byteRate = info[1];
        var block = info[2];
        var silence = info[3];
        var startBytes = alignDown(bytesFor(startMs, byteRate), block);
        var available = note.bytes - dataOffset;
        var endBytes = available;
        if (endAtMs != null) {
            endBytes = alignDown(bytesFor(endAtMs, byteRate), block);
            if (endBytes > available) {
                endBytes = available;
            }
        }
        if (endBytes <= startBytes) {
            return 0;
        }
        var oldBytes = note.bytes;
        var oldCount = note.chunks;
        var result = 0;
        if (endBytes < available) {
            truncate(note, dataOffset + endBytes);
            result |= TRIMMED_END;
        }
        // Re-read: truncation may have rewritten the first window.
        first = NoteStorage.readChunk(note.id, 0);
        if (first == null) {
            return result;
        }
        if (startBytes > 0) {
            var cut = alignDown(first.size() - dataOffset, block);
            if (cut > startBytes) {
                cut = startBytes;
            }
            var rest = first.slice(dataOffset + cut, null);
            first = first.slice(0, dataOffset);
            first.addAll(rest);
            note.bytes -= cut;
            silenceFrom(note, 1, startBytes - cut, silence);
            result |= TRIMMED_START;
        }
        updateSize(first, 4, oldBytes - 8, note.bytes - 8);
        updateSize(first, dataOffset - 4, oldBytes - dataOffset, note.bytes - dataOffset);
        NoteStorage.writeChunk(note.id, 0, first);
        commit(store, note, oldCount);
        return result;
    }

    // [data offset, byte rate, block align, silence byte] from a RIFF header.
    function wavInfo(data as Lang.ByteArray) as Lang.Array<Lang.Number>? {
        if (data.size() < 12 || !hasTag(data, 0, "RIFF") || !hasTag(data, 8, "WAVE")) {
            return null;
        }
        var byteRate = 0;
        var block = 0;
        var bits = 0;
        var at = 12;
        while (at + 8 <= data.size()) {
            var size = u32(data, at + 4);
            if (hasTag(data, at, "fmt ") && at + 24 <= data.size()) {
                byteRate = u32(data, at + 16);
                block = u16(data, at + 20);
                bits = u16(data, at + 22);
            } else if (hasTag(data, at, "data")) {
                if (byteRate <= 0 || block <= 0) {
                    return null;
                }
                return [at + 8, byteRate, block, bits == 8 ? 0x80 : 0] as Lang.Array<Lang.Number>;
            }
            if (size < 0) {
                return null;
            }
            at += 8 + size + (size & 1);
        }
        return null;
    }

    // Keeps the first total bytes of the note.
    function truncate(note as Note, total as Lang.Number) as Void {
        var position = note.bytes;
        for (var index = note.chunks - 1; index >= 0; index--) {
            var chunk = NoteStorage.readChunk(note.id, index);
            if (chunk == null) {
                return;
            }
            position -= chunk.size();
            if (position < total) {
                NoteStorage.writeChunk(note.id, index, chunk.slice(0, total - position));
                note.chunks = index + 1;
                note.bytes = total;
                return;
            }
        }
    }

    function silenceFrom(
        note as Note,
        index as Lang.Number,
        count as Lang.Number,
        value as Lang.Number
    ) as Void {
        while (count > 0 && index < note.chunks) {
            var chunk = NoteStorage.readChunk(note.id, index);
            if (chunk == null) {
                return;
            }
            var size = chunk.size() < count ? chunk.size() : count;
            for (var i = 0; i < size; i++) {
                chunk[i] = value;
            }
            NoteStorage.writeChunk(note.id, index, chunk);
            count -= size;
            index++;
        }
    }

    // Saves the catalogue, then removes windows past the new end.
    function commit(store as Notes, note as Note, oldCount as Lang.Number) as Void {
        store.save();
        for (var index = note.chunks; index < oldCount; index++) {
            NoteStorage.deleteChunk(note.id, index);
        }
    }

    // Size fields hold real values only when the header was finalized.
    function updateSize(
        data as Lang.ByteArray,
        offset as Lang.Number,
        expected as Lang.Number,
        value as Lang.Number
    ) as Void {
        if (offset >= 0 && offset + 4 <= data.size() && u32(data, offset) == expected) {
            put32(data, offset, value);
        }
    }

    function bytesFor(ms as Lang.Number, byteRate as Lang.Number) as Lang.Number {
        return (ms / 1000) * byteRate + ((ms % 1000) * byteRate) / 1000;
    }

    function alignDown(value as Lang.Number, block as Lang.Number) as Lang.Number {
        return value <= 0 ? 0 : value - (value % block);
    }

    // Start of the Ogg page that ends exactly at end, searching backwards from
    // the offset highest, or null.
    function pageEndingAt(
        data as Lang.ByteArray,
        end as Lang.Number,
        highest as Lang.Number
    ) as Lang.Number? {
        for (var at = highest; at >= 0; at--) {
            if (data[at] == 0x4f && pageLength(data, at) == end - at) {
                return at;
            }
        }
        return null;
    }

    function pageLength(data as Lang.ByteArray, at as Lang.Number) as Lang.Number? {
        if (at + OGG_HEADER > data.size() || !hasTag(data, at, "OggS") || data[at + 4] != 0) {
            return null;
        }
        var segments = data[at + 26];
        var header = OGG_HEADER + segments;
        if (at + header > data.size()) {
            return null;
        }
        var length = header;
        for (var i = 0; i < segments; i++) {
            length += data[at + OGG_HEADER + i];
        }
        return at + length <= data.size() ? length : null;
    }

    // Granule position, NO_GRANULE when no packet ends on the page, or
    // BAD_GRANULE when it does not fit a Number.
    function granuleAt(data as Lang.ByteArray, at as Lang.Number) as Lang.Number {
        var low = u32(data, at + 6);
        var high = u32(data, at + 10);
        if (low == -1 && high == -1) {
            return NO_GRANULE;
        }
        return high == 0 && low >= 0 ? low : BAD_GRANULE;
    }

    function setGranule(data as Lang.ByteArray, at as Lang.Number, value as Lang.Number) as Void {
        put32(data, at + 6, value);
        put32(data, at + 10, 0);
    }

    // Recomputes the page checksum after an edit.
    function seal(data as Lang.ByteArray, at as Lang.Number, length as Lang.Number) as Void {
        put32(data, at + 22, 0);
        put32(data, at + 22, crc(data, at, length));
    }

    function crc(data as Lang.ByteArray, at as Lang.Number, length as Lang.Number) as Lang.Number {
        var table = crcTable;
        if (table == null) {
            table = new [256] as Lang.Array<Lang.Number>;
            for (var i = 0; i < 256; i++) {
                var r = i << 24;
                for (var bit = 0; bit < 8; bit++) {
                    r = r < 0 ? (r << 1) ^ OGG_CRC_POLY : r << 1;
                }
                table[i] = r;
            }
            crcTable = table;
        }
        var value = 0;
        for (var i = at; i < at + length; i++) {
            value = (value << 8) ^ table[((value >> 24) ^ data[i]) & 0xff];
        }
        return value;
    }

    function hasTag(data as Lang.ByteArray, at as Lang.Number, tag as Lang.String) as Lang.Boolean {
        var chars = tag.toUtf8Array();
        if (at < 0 || at + chars.size() > data.size()) {
            return false;
        }
        for (var i = 0; i < chars.size(); i++) {
            if (data[at + i] != chars[i]) {
                return false;
            }
        }
        return true;
    }

    function u16(data as Lang.ByteArray, at as Lang.Number) as Lang.Number {
        return data[at] | (data[at + 1] << 8);
    }

    function u32(data as Lang.ByteArray, at as Lang.Number) as Lang.Number {
        return data[at] | (data[at + 1] << 8) | (data[at + 2] << 16) | (data[at + 3] << 24);
    }

    function put32(data as Lang.ByteArray, at as Lang.Number, value as Lang.Number) as Void {
        data[at] = value & 0xff;
        data[at + 1] = (value >> 8) & 0xff;
        data[at + 2] = (value >> 16) & 0xff;
        data[at + 3] = (value >> 24) & 0xff;
    }
}

// The trailing windows of an Ogg note, loaded backwards as far as needed.
class OggTail {
    const MAX_BYTES = 32768;
    var note as Note;
    var data as Lang.ByteArray = []b;
    var first as Lang.Number = 0;
    var base as Lang.Number = 0;
    var sizes as Lang.Array<Lang.Number> = [] as Lang.Array<Lang.Number>;

    function initialize(owner as Note) {
        note = owner;
        first = owner.chunks;
        base = owner.bytes;
    }

    function load() as Lang.Boolean {
        return extend() > 0;
    }

    // Prepends the previous window and returns its size, or 0 at the start,
    // the size cap or a missing window.
    function extend() as Lang.Number {
        if (first == 0 || data.size() >= MAX_BYTES) {
            return 0;
        }
        var older = NoteStorage.readChunk(note.id, first - 1);
        if (older == null) {
            return 0;
        }
        var size = older.size();
        older.addAll(data);
        data = older;
        first -= 1;
        base -= size;
        var grown = [size] as Lang.Array<Lang.Number>;
        grown.addAll(sizes);
        sizes = grown;
        return size;
    }

    // Absolute start of the page that ends at the absolute offset end.
    function pageEndingAt(end as Lang.Number) as Lang.Number? {
        var at = AudioTrim.pageEndingAt(data, end - base, end - base - AudioTrim.OGG_HEADER);
        while (at == null) {
            var added = extend();
            if (added == 0) {
                return null;
            }
            // Only the newly loaded bytes still need a look.
            var highest = end - base - AudioTrim.OGG_HEADER;
            if (highest > added - 1) {
                highest = added - 1;
            }
            at = AudioTrim.pageEndingAt(data, end - base, highest);
        }
        return (at as Lang.Number) + base;
    }

    // Writes the loaded windows back, keeping bytes before the absolute end.
    function store(end as Lang.Number) as Void {
        var position = base;
        var count = first;
        for (var i = 0; i < sizes.size() && position < end; i++) {
            var stop = position + sizes[i];
            if (stop > end) {
                stop = end;
            }
            NoteStorage.writeChunk(note.id, first + i, data.slice(position - base, stop - base));
            position = stop;
            count = first + i + 1;
        }
        note.chunks = count;
        note.bytes = end;
    }
}
