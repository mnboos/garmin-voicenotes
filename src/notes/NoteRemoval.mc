import Toybox.Lang;

// Removes a note from a loaded catalogue and its stored audio. The background service uses it
// too, because the phone can ask for a deletion while the app is closed.
(:background)
module NoteRemoval {
    // Marks the note first, so a restart finishes a removal that was cut short.
    function remove(items as Lang.Array<Note>, note as Note) as Void {
        var previous = note.state;
        note.state = NOTE_DELETING;
        try {
            NoteStorage.save(items);
        } catch (e) {
            note.state = previous;
            throw e;
        }
        finish(items, note);
    }

    function finish(items as Lang.Array<Note>, note as Note) as Void {
        for (var i = 0; i < note.chunks; i++) {
            NoteStorage.deleteChunk(note.id, i);
        }
        NoteStorage.deletePhoneReceipt(note.id);
        SyncTargets.clear(note);
        items.remove(note);
        NoteStorage.save(items);
    }
}
