import Toybox.Audio;
import Toybox.Lang;

module AudioTrim {
    const TRIMMED_START = 1;
    const TRIMMED_END = 2;

    const OPUS_GRANULES_PER_MS = 48;
    const OPUS_HEAD_MIN_BYTES = 19;
    const OPUS_PRE_SKIP_OFFSET = 10;
    const MAX_PRE_SKIP = 65535;

    const OGG_HEADER_BYTES = 27;
    const OGG_CAPTURE_BYTE = 0x4f;
    const OGG_VERSION_OFFSET = 4;
    const OGG_FLAGS_OFFSET = 5;
    const OGG_GRANULE_OFFSET = 6;
    const OGG_GRANULE_HIGH_OFFSET = 10;
    const OGG_CHECKSUM_OFFSET = 22;
    const OGG_SEGMENT_COUNT_OFFSET = 26;
    const OGG_FLAG_BOS = 0x02;
    const OGG_FLAG_EOS = 0x04;
    const OGG_CRC_POLY = 0x04c11db7;
    const OGG_CRC_TABLE_SIZE = 256;
    const BITS_PER_BYTE = 8;
    const CRC_TOP_BYTE_SHIFT = 24;
    const NO_GRANULE = -1;
    const BAD_GRANULE = -2;

    const RIFF_HEADER_BYTES = 12;
    const RIFF_SIZE_OFFSET = 4;
    const RIFF_PAYLOAD_OFFSET = 8;
    const RIFF_CHUNK_HEADER_BYTES = 8;
    const RIFF_CHUNK_SIZE_OFFSET = 4;
    const WAV_FORMAT_BYTES = 16;
    const WAV_BYTE_RATE_OFFSET = 8;
    const WAV_BLOCK_ALIGN_OFFSET = 12;
    const MAX_WAV_PREFIX_BYTES = 16384;
    const UINT32_BYTES = 4;
    const MS_PER_SECOND = 1000;

    var crcTable as Lang.Array<Lang.Number>? = null;

    function durationMs(note as Note) as Lang.Number? {
        var first = NoteStorage.readChunk(note.id, 0);
        if (first == null) {
            return null;
        }
        if (note.format.container == Audio.CONTAINER_WAV) {
            var info = wavInfo(first);
            if (info != null && note.bytes >= info.dataOffset) {
                var bytes = note.bytes - info.dataOffset;
                return (
                    (bytes / info.byteRate) * MS_PER_SECOND +
                    ((bytes % info.byteRate) * MS_PER_SECOND) / info.byteRate
                );
            }
        } else if (note.format.container == Audio.CONTAINER_OGG) {
            var head = opusHeadOffset(first);
            var end = endGranule(note);
            if (head != null && end != null) {
                var preSkip = u16(first, head + OPUS_PRE_SKIP_OFFSET);
                if (end > preSkip) {
                    return (end - preSkip) / OPUS_GRANULES_PER_MS;
                }
            }
        }
        return null;
    }

    function endGranule(note as Note) as Lang.Number? {
        var tail = new OggTail(note);
        if (tail.load()) {
            var page = tail.pageEndingAt(note.bytes);
            if (page != null) {
                var granule = granuleAt(tail.data, page - tail.base);
                return granule >= 0 ? granule : null;
            }
        }
        return null;
    }

    function apply(
        store as Notes,
        note as Note,
        startMs as Lang.Number,
        endAtMs as Lang.Number?
    ) as Lang.Number {
        if (note.chunks == 0 || note.bytes == 0 || (startMs <= 0 && endAtMs == null)) {
            return 0;
        }
        var format = note.format;
        if (format.container == Audio.CONTAINER_OGG && format.codec == Audio.CODEC_OPUS) {
            return trimOpus(store, note, startMs, endAtMs);
        }
        if (format.container == Audio.CONTAINER_WAV && format.codec == Audio.CODEC_LPCM) {
            return trimWav(store, note, startMs, endAtMs);
        }
        return 0;
    }

    // RFC 7845 uses OpusHead pre-skip and the final granule position to trim playback.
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
        var preSkip = u16(first, head + OPUS_PRE_SKIP_OFFSET);
        var raised = preSkip + startMs * OPUS_GRANULES_PER_MS;
        var end = endGranule(note);
        var target = endAtMs != null ? preSkip + endAtMs * OPUS_GRANULES_PER_MS : null;
        if (
            end == null ||
            raised >= end ||
            raised > MAX_PRE_SKIP ||
            (target != null && raised >= target)
        ) {
            return 0;
        }
        var result = 0;
        if (target != null && target < end && trimOpusEnd(store, note, target)) {
            result |= TRIMMED_END;
        }
        if (startMs > 0) {
            // End trimming can rewrite the first chunk.
            first = NoteStorage.readChunk(note.id, 0);
            if (first != null && opusHeadOffset(first) == head) {
                var preSkipAt = head + OPUS_PRE_SKIP_OFFSET;
                first[preSkipAt] = raised & 0xff;
                first[preSkipAt + 1] = (raised >> BITS_PER_BYTE) & 0xff;
                seal(first, 0, pageLength(first, 0) as Lang.Number);
                NoteStorage.writeChunk(note.id, 0, first);
                result |= TRIMMED_START;
            }
        }
        return result;
    }

    function opusHeadOffset(data as Lang.ByteArray) as Lang.Number? {
        var length = pageLength(data, 0);
        if (length == null || (data[OGG_FLAGS_OFFSET] & OGG_FLAG_BOS) == 0) {
            return null;
        }
        var body = OGG_HEADER_BYTES + data[OGG_SEGMENT_COUNT_OFFSET];
        if (length - body < OPUS_HEAD_MIN_BYTES || !hasTag(data, body, "OpusHead")) {
            return null;
        }
        return body;
    }

    function trimOpusEnd(store as Notes, note as Note, target as Lang.Number) as Lang.Boolean {
        var tail = new OggTail(note);
        if (!tail.load()) {
            return false;
        }
        var end = note.bytes;
        var lastStart = tail.pageEndingAt(end);
        if (lastStart == null) {
            Log.warn("Trim recording", "no final Ogg page");
            return false;
        }
        while (true) {
            var granule = granuleAt(tail.data, lastStart - tail.base);
            if (granule < 0 || target >= granule) {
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
                setGranule(tail.data, lastStart - tail.base, target);
                break;
            }
            end = lastStart;
            lastStart = previousStart;
        }
        var at = lastStart - tail.base;
        tail.data[at + OGG_FLAGS_OFFSET] |= OGG_FLAG_EOS;
        seal(tail.data, at, end - lastStart);
        var count = note.chunks;
        tail.storeThrough(end);
        saveAndDeleteTrailingChunks(store, note, count);
        return true;
    }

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
        var dataOffset = info.dataOffset;
        var byteRate = info.byteRate;
        var block = info.blockAlign;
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
        var firstCapacity = alignDown(first.size() - dataOffset, block);
        var prefix = first;
        var prefixCount = 1;
        var startOffset = dataOffset + startBytes;
        var endOffset = dataOffset + endBytes;
        while (
            prefix.size() < endOffset &&
            prefix.size() - startOffset < (prefixCount - 1) * block
        ) {
            var next = NoteStorage.readChunk(note.id, prefixCount);
            if (next == null || prefix.size() + next.size() > MAX_WAV_PREFIX_BYTES) {
                return 0;
            }
            prefix.addAll(next);
            prefixCount += 1;
        }
        var prefixEnd = prefix.size() < endOffset ? prefix.size() : endOffset;
        var keptPrefixBytes = prefixEnd - startOffset;
        if (keptPrefixBytes < 0) {
            return 0;
        }
        var extraChunks = keptPrefixBytes / block;
        if (extraChunks >= prefixCount) {
            extraChunks = prefixCount - 1;
        }
        var result = 0;
        if (endBytes < available) {
            if (!truncate(note, endOffset)) {
                return 0;
            }
            result |= TRIMMED_END;
        }
        first = prefix.slice(0, dataOffset);
        var firstEnd = prefixEnd - extraChunks * block;
        if (extraChunks > 0 && firstEnd > startOffset + firstCapacity) {
            firstEnd = startOffset + firstCapacity;
        }
        first.addAll(prefix.slice(startOffset, firstEnd));
        if (startBytes > 0) {
            // Retain the existing indices by distributing whole frames across the affected chunks.
            for (var index = 1; index <= extraChunks; index++) {
                var at = firstEnd + (index - 1) * block;
                var stop = index == extraChunks ? prefixEnd : at + block;
                NoteStorage.writeChunk(note.id, index, prefix.slice(at, stop));
            }
            if (prefixEnd == endOffset) {
                note.chunks = extraChunks + 1;
            }
            note.bytes -= startBytes;
            result |= TRIMMED_START;
        }
        updateFinalizedSize(
            first,
            RIFF_SIZE_OFFSET,
            oldBytes - RIFF_PAYLOAD_OFFSET,
            note.bytes - RIFF_PAYLOAD_OFFSET
        );
        updateFinalizedSize(
            first,
            dataOffset - UINT32_BYTES,
            oldBytes - dataOffset,
            note.bytes - dataOffset
        );
        NoteStorage.writeChunk(note.id, 0, first);
        saveAndDeleteTrailingChunks(store, note, oldCount);
        return result;
    }

    function wavInfo(data as Lang.ByteArray) as WavInfo? {
        if (
            data.size() < RIFF_HEADER_BYTES ||
            !hasTag(data, 0, "RIFF") ||
            !hasTag(data, RIFF_PAYLOAD_OFFSET, "WAVE")
        ) {
            return null;
        }
        var byteRate = 0;
        var block = 0;
        var at = RIFF_HEADER_BYTES;
        while (at + RIFF_CHUNK_HEADER_BYTES <= data.size()) {
            var body = at + RIFF_CHUNK_HEADER_BYTES;
            var size = u32(data, at + RIFF_CHUNK_SIZE_OFFSET);
            if (hasTag(data, at, "fmt ") && body + WAV_FORMAT_BYTES <= data.size()) {
                byteRate = u32(data, body + WAV_BYTE_RATE_OFFSET);
                block = u16(data, body + WAV_BLOCK_ALIGN_OFFSET);
            } else if (hasTag(data, at, "data")) {
                if (byteRate <= 0 || block <= 0) {
                    return null;
                }
                return new WavInfo(body, byteRate, block);
            }
            if (size < 0) {
                return null;
            }
            at = body + size + (size & 1);
        }
        return null;
    }

    function truncate(note as Note, total as Lang.Number) as Lang.Boolean {
        var position = note.bytes;
        for (var index = note.chunks - 1; index >= 0; index--) {
            var chunk = NoteStorage.readChunk(note.id, index);
            if (chunk == null) {
                return false;
            }
            position -= chunk.size();
            if (position < total) {
                NoteStorage.writeChunk(note.id, index, chunk.slice(0, total - position));
                note.chunks = index + 1;
                note.bytes = total;
                return true;
            }
        }
        return false;
    }

    function saveAndDeleteTrailingChunks(
        store as Notes,
        note as Note,
        oldCount as Lang.Number
    ) as Void {
        store.save();
        for (var index = note.chunks; index < oldCount; index++) {
            NoteStorage.deleteChunk(note.id, index);
        }
    }

    function updateFinalizedSize(
        data as Lang.ByteArray,
        offset as Lang.Number,
        expected as Lang.Number,
        value as Lang.Number
    ) as Void {
        if (offset >= 0 && offset + UINT32_BYTES <= data.size() && u32(data, offset) == expected) {
            put32(data, offset, value);
        }
    }

    function bytesFor(ms as Lang.Number, byteRate as Lang.Number) as Lang.Number {
        return (ms / MS_PER_SECOND) * byteRate + ((ms % MS_PER_SECOND) * byteRate) / MS_PER_SECOND;
    }

    function alignDown(value as Lang.Number, block as Lang.Number) as Lang.Number {
        return value <= 0 ? 0 : value - (value % block);
    }

    function pageEndingAt(
        data as Lang.ByteArray,
        end as Lang.Number,
        highest as Lang.Number
    ) as Lang.Number? {
        for (var at = highest; at >= 0; at--) {
            if (data[at] == OGG_CAPTURE_BYTE && pageLength(data, at) == end - at) {
                return at;
            }
        }
        return null;
    }

    function pageLength(data as Lang.ByteArray, at as Lang.Number) as Lang.Number? {
        if (
            at + OGG_HEADER_BYTES > data.size() ||
            !hasTag(data, at, "OggS") ||
            data[at + OGG_VERSION_OFFSET] != 0
        ) {
            return null;
        }
        var segments = data[at + OGG_SEGMENT_COUNT_OFFSET];
        var header = OGG_HEADER_BYTES + segments;
        if (at + header > data.size()) {
            return null;
        }
        var length = header;
        for (var i = 0; i < segments; i++) {
            length += data[at + OGG_HEADER_BYTES + i];
        }
        return at + length <= data.size() ? length : null;
    }

    function granuleAt(data as Lang.ByteArray, at as Lang.Number) as Lang.Number {
        var low = u32(data, at + OGG_GRANULE_OFFSET);
        var high = u32(data, at + OGG_GRANULE_HIGH_OFFSET);
        if (low == -1 && high == -1) {
            return NO_GRANULE;
        }
        return high == 0 && low >= 0 ? low : BAD_GRANULE;
    }

    function setGranule(data as Lang.ByteArray, at as Lang.Number, value as Lang.Number) as Void {
        put32(data, at + OGG_GRANULE_OFFSET, value);
        put32(data, at + OGG_GRANULE_HIGH_OFFSET, 0);
    }

    function seal(data as Lang.ByteArray, at as Lang.Number, length as Lang.Number) as Void {
        var checksumAt = at + OGG_CHECKSUM_OFFSET;
        put32(data, checksumAt, 0);
        put32(data, checksumAt, crc(data, at, length));
    }

    function crc(data as Lang.ByteArray, at as Lang.Number, length as Lang.Number) as Lang.Number {
        var table = crcTable;
        if (table == null) {
            table = new [OGG_CRC_TABLE_SIZE] as Lang.Array<Lang.Number>;
            for (var i = 0; i < OGG_CRC_TABLE_SIZE; i++) {
                var r = i << CRC_TOP_BYTE_SHIFT;
                for (var bit = 0; bit < BITS_PER_BYTE; bit++) {
                    r = r < 0 ? (r << 1) ^ OGG_CRC_POLY : r << 1;
                }
                table[i] = r;
            }
            crcTable = table;
        }
        var value = 0;
        for (var i = at; i < at + length; i++) {
            value =
                (value << BITS_PER_BYTE) ^ table[((value >> CRC_TOP_BYTE_SHIFT) ^ data[i]) & 0xff];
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
        return prependChunk() > 0;
    }

    function prependChunk() as Lang.Number {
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

    function pageEndingAt(endOffset as Lang.Number) as Lang.Number? {
        var at = AudioTrim.pageEndingAt(
            data,
            endOffset - base,
            endOffset - base - AudioTrim.OGG_HEADER_BYTES
        );
        while (at == null) {
            var added = prependChunk();
            if (added == 0) {
                return null;
            }
            var highest = endOffset - base - AudioTrim.OGG_HEADER_BYTES;
            if (highest > added - 1) {
                highest = added - 1;
            }
            at = AudioTrim.pageEndingAt(data, endOffset - base, highest);
        }
        return (at as Lang.Number) + base;
    }

    function storeThrough(endOffset as Lang.Number) as Void {
        var position = base;
        var count = first;
        for (var i = 0; i < sizes.size() && position < endOffset; i++) {
            var stop = position + sizes[i];
            if (stop > endOffset) {
                stop = endOffset;
            }
            NoteStorage.writeChunk(note.id, first + i, data.slice(position - base, stop - base));
            position = stop;
            count = first + i + 1;
        }
        note.chunks = count;
        note.bytes = endOffset;
    }
}
