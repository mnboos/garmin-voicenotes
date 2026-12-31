import Toybox.Audio;
import Toybox.Lang;

// Streams have no rewind, and the simulator ignores the start position of Audio.Output.play().
// Seeking therefore builds a new stream that begins at the requested audio.
module AudioSeek {
    // Opus decoders need about 80 ms of audio to settle after a jump (RFC 7845).
    const OPUS_PREROLL_GRANULES = 3840;
    const MAX_HEADER_CHUNKS = 4;

    function targetMs(
        positionMs as Lang.Number,
        deltaMs as Lang.Number,
        durationMs as Lang.Number
    ) as Lang.Number {
        var target = positionMs + deltaMs;
        if (target < 0) {
            return 0;
        }
        return target > durationMs ? durationMs : target;
    }

    function durationMs(note as Note) as Lang.Number {
        var duration = note.durationMs;
        if (duration == null) {
            duration = AudioTrim.durationMs(note);
        }
        return duration != null ? duration : note.seconds * AudioTrim.MS_PER_SECOND;
    }

    function beginning() as PlaybackStart {
        return new PlaybackStart(null, new ChunkPosition(0, 0), 0, 0);
    }

    // Searches from a nearby chunk, so the work depends on the distance and not on the note length.
    function locate(note as Note, target as Lang.Number, near as ChunkPosition) as PlaybackStart? {
        if (target <= 0) {
            return beginning();
        }
        var first = NoteStorage.readChunk(note.id, 0);
        if (first == null) {
            return null;
        }
        if (note.format.container == Audio.CONTAINER_WAV) {
            return locateWav(note, first, target, near);
        }
        if (note.format.container == Audio.CONTAINER_OGG) {
            return locateOpus(note, first, target, near.index);
        }
        return null;
    }

    function locateWav(
        note as Note,
        first as Lang.ByteArray,
        target as Lang.Number,
        near as ChunkPosition
    ) as PlaybackStart? {
        var info = AudioTrim.wavInfo(first);
        if (info == null) {
            return null;
        }
        var skipped = AudioTrim.alignDown(
            AudioTrim.bytesFor(target, info.byteRate),
            info.blockAlign
        );
        var wanted = info.dataOffset + skipped;
        if (wanted >= note.bytes) {
            return null;
        }
        var index = near.index;
        var firstByte = near.firstByte;
        while (wanted < firstByte) {
            index--;
            var previous = NoteStorage.readChunk(note.id, index);
            if (previous == null) {
                return null;
            }
            firstByte -= previous.size();
        }
        while (true) {
            var data = NoteStorage.readChunk(note.id, index);
            if (data == null) {
                return null;
            }
            if (wanted < firstByte + data.size()) {
                break;
            }
            firstByte += data.size();
            index++;
        }
        var header = first.slice(0, info.dataOffset);
        AudioTrim.updateFinalizedSize(
            header,
            AudioTrim.RIFF_SIZE_OFFSET,
            note.bytes - AudioTrim.RIFF_PAYLOAD_OFFSET,
            note.bytes - skipped - AudioTrim.RIFF_PAYLOAD_OFFSET
        );
        AudioTrim.updateFinalizedSize(
            header,
            info.dataOffset - AudioTrim.UINT32_BYTES,
            note.bytes - info.dataOffset,
            note.bytes - info.dataOffset - skipped
        );
        return new PlaybackStart(
            header,
            new ChunkPosition(index, firstByte),
            wanted - firstByte,
            target
        );
    }

    // Begins at the page holding the target and lets pre-skip drop the audio before it.
    function locateOpus(
        note as Note,
        first as Lang.ByteArray,
        target as Lang.Number,
        nearIndex as Lang.Number
    ) as PlaybackStart? {
        var head = AudioTrim.opusHeadOffset(first);
        var headLength = AudioTrim.pageLength(first, 0);
        if (head == null || headLength == null) {
            return null;
        }
        var tagsLength = AudioTrim.pageLength(first, headLength);
        // The recorder decides the chunk sizes, so the tags can continue in later chunks.
        for (var i = 1; tagsLength == null && i < MAX_HEADER_CHUNKS && i < note.chunks; i++) {
            var more = NoteStorage.readChunk(note.id, i);
            if (more == null) {
                return null;
            }
            first.addAll(more);
            tagsLength = AudioTrim.pageLength(first, headLength);
        }
        if (tagsLength == null) {
            return null;
        }
        var audioOffset = headLength + tagsLength;
        var preSkipAt = head + AudioTrim.OPUS_PRE_SKIP_OFFSET;
        var preSkip = AudioTrim.u16(first, preSkipAt);
        var wanted = preSkip + target * AudioTrim.OPUS_GRANULES_PER_MS;

        var pages = new OggPages(note);
        var index = nearIndex < note.chunks ? nearIndex : note.chunks - 1;
        while (index > 0 && !(pages.findFrom(index) && pages.endsBy(wanted))) {
            index--;
        }
        if (index <= 0 && !pages.moveTo(0, audioOffset)) {
            return null;
        }
        var pageStart = 0;
        while (pages.endsBy(wanted) || pages.granule == AudioTrim.NO_GRANULE) {
            if (pages.granule >= 0) {
                pageStart = pages.granule;
            }
            if (!pages.next()) {
                return null;
            }
        }
        if (pages.granule < 0) {
            return null;
        }
        var skip = wanted - pageStart;
        if (pageStart == 0) {
            skip = wanted;
        } else if (skip < OPUS_PREROLL_GRANULES) {
            skip = OPUS_PREROLL_GRANULES;
        }
        if (skip > AudioTrim.MAX_PRE_SKIP) {
            skip = AudioTrim.MAX_PRE_SKIP;
        }
        var header = first.slice(0, audioOffset);
        header[preSkipAt] = skip & 0xff;
        header[preSkipAt + 1] = (skip >> AudioTrim.BITS_PER_BYTE) & 0xff;
        AudioTrim.seal(header, 0, headLength);
        var positionMs = (pageStart + skip - preSkip) / AudioTrim.OPUS_GRANULES_PER_MS;
        // Opus searches use only the chunk index.
        return new PlaybackStart(
            header,
            new ChunkPosition(pages.index, 0),
            pages.offset,
            positionMs > 0 ? positionMs : 0
        );
    }
}
