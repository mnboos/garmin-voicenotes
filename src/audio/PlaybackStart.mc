import Toybox.Lang;

// Where a note's stream begins. The prefix replaces the stored bytes before the start chunk offset.
class PlaybackStart {
    var prefix as Lang.ByteArray?;
    var chunk as ChunkPosition;
    var offset as Lang.Number;
    var positionMs as Lang.Number;

    function initialize(
        header as Lang.ByteArray?,
        startChunk as ChunkPosition,
        chunkOffset as Lang.Number,
        startMs as Lang.Number
    ) {
        prefix = header;
        chunk = startChunk;
        offset = chunkOffset;
        positionMs = startMs;
    }
}
