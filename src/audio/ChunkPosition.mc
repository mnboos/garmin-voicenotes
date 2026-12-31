import Toybox.Lang;

// A stored chunk and the note byte at which it begins.
(:background)
class ChunkPosition {
    var index as Lang.Number;
    var firstByte as Lang.Number;

    function initialize(chunkIndex as Lang.Number, startByte as Lang.Number) {
        index = chunkIndex;
        firstByte = startByte;
    }
}
