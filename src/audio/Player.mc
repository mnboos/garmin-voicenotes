import Toybox.Audio;
import Toybox.Lang;
import Toybox.WatchUi;

class NoteAudio extends Audio.Output.StreamingAudioSource {
    var note as Note;
    // A decoder can take a short first buffer for the end of the stream.
    const MIN_FIRST_BYTES = 4096;
    var startMs as Lang.Number;
    var chunk as ChunkPosition;
    var offset as Lang.Number;
    var chunkBytes as Lang.Number = 0;
    var pending as Lang.ByteArray? = null;
    var owner as VoicenotesApp;
    var durationMs as Lang.Number;
    var started as Lang.Boolean = false;
    function initialize(
        notes as Notes,
        selected as Note,
        app as VoicenotesApp,
        from as PlaybackStart,
        length as Lang.Number
    ) {
        StreamingAudioSource.initialize({ :format => notes.format(selected), :bufferSize => 8192 });
        note = selected;
        owner = app;
        startMs = from.positionMs;
        durationMs = length;
        chunk = new ChunkPosition(from.chunk.index, from.chunk.firstByte);
        offset = from.offset;
        var prefix = from.prefix;
        if (prefix != null) {
            pending = firstBuffer(prefix);
            offset = 0;
        }
    }
    function firstBuffer(prefix as Lang.ByteArray) as Lang.ByteArray {
        var buffer = prefix.slice(0, null);
        appendChunk(buffer, offset);
        while (buffer.size() < MIN_FIRST_BYTES && chunk.index + 1 < note.chunks) {
            advanceChunk();
            appendChunk(buffer, 0);
        }
        return buffer;
    }
    function appendChunk(buffer as Lang.ByteArray, from as Lang.Number) as Void {
        var data = NoteStorage.readChunk(note.id, chunk.index);
        if (data == null) {
            throw new Lang.InvalidValueException("Missing note audio");
        }
        chunkBytes = data.size();
        buffer.addAll(data.slice(from, null));
    }
    function advanceChunk() as Void {
        chunk.index++;
        chunk.firstByte += chunkBytes;
    }
    function positionMs() as Lang.Number {
        // The output can still report the previous stream until this one starts.
        var position = startMs + (started ? Audio.Output.getPosition() : 0);
        return position > durationMs ? durationMs : position;
    }
    function onReadyForData(freeSpace as Lang.Number) as Void {
        while (freeSpace > 0 && chunk.index < note.chunks) {
            if (pending == null) {
                pending = NoteStorage.readChunk(note.id, chunk.index);
                if (pending == null) {
                    onError(Audio.Output.OUTPUT_ERROR_DECODING);
                    end();
                    return;
                }
                chunkBytes = pending.size();
            }
            var count = pending.size() - offset;
            if (count > freeSpace) {
                count = freeSpace;
            }
            var accepted = append(pending.slice(offset, offset + count));
            if (accepted == 0) {
                return;
            }
            offset += accepted;
            freeSpace -= accepted;
            if (offset == pending.size()) {
                advanceChunk();
                offset = 0;
                pending = null;
            }
        }
        if (chunk.index == note.chunks) {
            end();
        }
    }
    function onError(error as Audio.Output.Error) as Void {
        if (owner.player != self) {
            return;
        }
        owner.recorder.message = "Playback failed " + error;
        WatchUi.requestUpdate();
    }
}
