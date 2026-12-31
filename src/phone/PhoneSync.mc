import Toybox.Communications;
import Toybox.Lang;

(:background, :companion)
typedef PhoneResponse as
    Lang.Dictionary<Communications.TransmitKeyType, Communications.TransmitType>;

(:background, :companion)
typedef PhoneReplyCallback as (Method() as Void);

(:background, :companion)
module PhoneSync {
    const PROTOCOL_VERSION = 1;
    const BLOCK_BYTES = 4096;

    // Where the last block began. Chunk sizes vary, so finding an offset from the start of a long
    // note takes longer with every block. Keeping the start also makes a repeated request fast.
    var lastNoteId as Lang.String? = null;
    var lastPosition as ChunkPosition? = null;

    // Sync to the Android companion can be turned off in the settings.
    function enabled() as Lang.Boolean {
        return Settings.phoneSync();
    }

    // Audio leaves the watch only encrypted for a paired phone. Pairing needs the app open, so
    // the background service passes no pairing.
    function reply(message as Lang.Object?, pairing as PhonePairing?) as PhoneResponse? {
        if (!enabled()) {
            return null;
        }
        return replyTo(decodeRequest(message), pairing);
    }

    function replyTo(request as PhoneRequest?, pairing as PhonePairing?) as PhoneResponse? {
        if (!enabled() || request == null) {
            return null;
        }
        var response = answer(request, pairing);
        response[PHONE_FIELD_VERSION] = PROTOCOL_VERSION;
        response[PHONE_FIELD_REQUEST_ID] = request.requestId;
        return response;
    }

    function decodeOperation(op as Lang.String) as PhoneOperation? {
        switch (op) {
            case PHONE_PING:
            case PHONE_PAIR_START:
            case PHONE_PAIR_KEY:
            case PHONE_NEXT:
            case PHONE_READ:
            case PHONE_SAVED:
            case PHONE_DELETE:
                return op as PhoneOperation;
        }
        return null;
    }

    function decodeRequest(message as Lang.Object?) as PhoneRequest? {
        if (!(message instanceof Lang.Dictionary)) {
            return null;
        }
        var fields = message as Lang.Dictionary<Lang.Object, Lang.Object?>;
        var rid = FieldDecode.string(fields[PHONE_FIELD_REQUEST_ID]);
        var op = FieldDecode.string(fields[PHONE_FIELD_OPERATION]);
        if (
            FieldDecode.number(fields[PHONE_FIELD_VERSION]) != PROTOCOL_VERSION ||
            rid == null ||
            op == null
        ) {
            return null;
        }
        var operation = decodeOperation(op);
        if (operation == null) {
            return null;
        }
        var request = new PhoneRequest(operation, rid);
        var sealed = fields[PHONE_FIELD_SEALED];
        request.id = FieldDecode.string(fields[PHONE_FIELD_NOTE_ID]);
        request.key = FieldDecode.string(fields[PHONE_FIELD_KEY]);
        request.offset = FieldDecode.number(fields[PHONE_FIELD_OFFSET]);
        request.sealed = sealed instanceof Lang.Boolean && sealed;
        request.bytes = FieldDecode.number(fields[PHONE_FIELD_BYTES]);
        request.mac = FieldDecode.string(fields[PHONE_FIELD_MAC]);
        return request;
    }

    function answer(request as PhoneRequest, pairing as PhonePairing?) as PhoneResponse {
        try {
            if (PHONE_PING.equals(request.operation)) {
                var response = pong();
                var keys = PhoneCrypto.keys();
                if (keys != null) {
                    response[PHONE_FIELD_PAIR_ID] = keys.id;
                }
                if (pairing != null && pairing.waiting()) {
                    response[PHONE_FIELD_PAIRING] = true;
                }
                return response;
            } else if (PHONE_PAIR_START.equals(request.operation)) {
                return pairing == null
                    ? { PHONE_FIELD_OPERATION => PHONE_PAIR_UNAVAILABLE }
                    : {
                          PHONE_FIELD_OPERATION => PHONE_PAIR_COMMIT,
                          PHONE_FIELD_COMMITMENT => pairing.start()
                      };
            } else if (PHONE_PAIR_KEY.equals(request.operation)) {
                return pairing == null
                    ? { PHONE_FIELD_OPERATION => PHONE_PAIR_UNAVAILABLE }
                    : pairing.receive(request.key);
            } else if (PHONE_NEXT.equals(request.operation)) {
                return offer();
            } else if (PHONE_READ.equals(request.operation)) {
                return block(request.id, request.offset, request.sealed);
            } else if (PHONE_SAVED.equals(request.operation)) {
                return confirm(request.id, request.bytes, request.mac);
            } else if (PHONE_DELETE.equals(request.operation)) {
                return remove(request.id, request.mac);
            }
        } catch (e) {
            Log.warn("Handle phone sync request", e);
        }
        return { PHONE_FIELD_OPERATION => PHONE_ERROR };
    }

    function pong() as PhoneResponse {
        return { PHONE_FIELD_OPERATION => PHONE_PONG, PHONE_FIELD_ENCRYPTED => 1 };
    }

    function catalogue() as Lang.Array<Note> {
        return NoteStorage.load();
    }

    function sendable(note as Note) as Lang.Boolean {
        return (
            !note.isState(NOTE_DELETING) &&
            !note.isState(NOTE_RECORDING) &&
            !note.isState(NOTE_DRAFT) &&
            note.bytes > 0
        );
    }

    function find(id as Lang.String?) as Note? {
        if (id == null) {
            return null;
        }
        var items = catalogue();
        for (var i = 0; i < items.size(); i++) {
            var note = items[i];
            if (id.equals(note.id) && sendable(note)) {
                return note;
            }
        }
        return null;
    }

    function offer() as PhoneResponse {
        var items = catalogue();
        for (var i = 0; i < items.size(); i++) {
            var note = items[i];
            if (!sendable(note) || NoteStorage.hasPhoneReceipt(note.id)) {
                continue;
            }
            return {
                PHONE_FIELD_OPERATION => PHONE_OFFER,
                PHONE_FIELD_NOTE_ID => note.id,
                PHONE_FIELD_BYTES => note.bytes,
                PHONE_FIELD_EXTENSION => note.extension,
                PHONE_FIELD_CREATED => note.created
            };
        }
        return { PHONE_FIELD_OPERATION => PHONE_EMPTY };
    }

    // The requested note or audio does not exist. "error" means the lookup itself failed.
    function missing(id as Lang.String?) as PhoneResponse {
        return { PHONE_FIELD_OPERATION => PHONE_MISSING, PHONE_FIELD_NOTE_ID => id };
    }

    // The phone must pair before it gets audio or marks a note as delivered.
    function locked(id as Lang.String?) as PhoneResponse {
        return { PHONE_FIELD_OPERATION => PHONE_LOCKED, PHONE_FIELD_NOTE_ID => id };
    }

    function block(
        id as Lang.String?,
        offset as Lang.Number?,
        sealed as Lang.Boolean
    ) as PhoneResponse {
        var keys = PhoneCrypto.keys();
        if (!sealed || keys == null) {
            return locked(id);
        }
        var note = find(id);
        if (note == null || offset == null) {
            return missing(id);
        }
        var data = readBlock(note, offset, BLOCK_BYTES);
        if (data == null) {
            return missing(id);
        }
        var box = PhoneCrypto.seal(keys, note.id, note.bytes, offset, data);
        return {
            PHONE_FIELD_OPERATION => PHONE_BLOCK,
            PHONE_FIELD_NOTE_ID => id,
            PHONE_FIELD_OFFSET => offset,
            PHONE_FIELD_AUDIO => box.data,
            PHONE_FIELD_MAC => box.mac
        };
    }

    function confirm(
        id as Lang.String?,
        bytes as Lang.Number?,
        mac as Lang.String?
    ) as PhoneResponse {
        var keys = PhoneCrypto.keys();
        if (keys == null || !PhoneCrypto.savedBy(keys, id, bytes, mac)) {
            return locked(id);
        }
        var note = find(id);
        if (note == null || bytes != note.bytes) {
            return missing(id);
        }
        NoteStorage.savePhoneReceipt(note.id);
        return { PHONE_FIELD_OPERATION => PHONE_CONFIRMED, PHONE_FIELD_NOTE_ID => note.id };
    }

    // The paired phone deleted its copy and asks the watch to delete the recording too. A note
    // the watch no longer has is "missing", which the phone takes as done.
    function remove(id as Lang.String?, mac as Lang.String?) as PhoneResponse {
        var keys = PhoneCrypto.keys();
        if (keys == null || !PhoneCrypto.deletedBy(keys, id, mac)) {
            return locked(id);
        }
        var items = catalogue();
        for (var i = 0; i < items.size(); i++) {
            var note = items[i];
            if (!note.id.equals(id)) {
                continue;
            }
            // The phone only knows sent recordings. Keep one that is still being captured.
            if (note.isState(NOTE_RECORDING) || note.isState(NOTE_DRAFT)) {
                return { PHONE_FIELD_OPERATION => PHONE_ERROR };
            }
            NoteRemoval.remove(items, note);
            return { PHONE_FIELD_OPERATION => PHONE_DELETED, PHONE_FIELD_NOTE_ID => note.id };
        }
        return missing(id);
    }

    // Answers a request the app cannot carry out now. The phone keeps a deletion for later.
    function busy(request as PhoneRequest) as PhoneResponse {
        return {
            PHONE_FIELD_VERSION => PROTOCOL_VERSION,
            PHONE_FIELD_REQUEST_ID => request.requestId,
            PHONE_FIELD_OPERATION => PHONE_ERROR
        };
    }

    // Reads up to limit bytes at offset, across as many stored chunks as needed.
    function readBlock(
        note as Note,
        offset as Lang.Number,
        limit as Lang.Number
    ) as Lang.ByteArray? {
        if (offset < 0 || offset >= note.bytes) {
            return null;
        }
        var index = 0;
        var firstByte = 0;
        var known = lastPosition;
        if (known != null && note.id.equals(lastNoteId) && offset >= known.firstByte) {
            index = known.index;
            firstByte = known.firstByte;
        }
        var block = []b;
        while (index < note.chunks && block.size() < limit) {
            var chunk = NoteStorage.readChunk(note.id, index);
            if (chunk == null) {
                break;
            }
            var start = offset + block.size() - firstByte;
            if (start < chunk.size()) {
                if (block.size() == 0) {
                    lastNoteId = note.id;
                    lastPosition = new ChunkPosition(index, firstByte);
                }
                var end = start + limit - block.size();
                if (end > chunk.size()) {
                    end = chunk.size();
                }
                block.addAll(chunk.slice(start, end));
            }
            firstByte += chunk.size();
            index++;
        }
        return block.size() > 0 ? block : null;
    }
}

// What the watch shows after answering the phone. Not needed by the background service.
(:companion)
module PhoneStatus {
    function text(response as PhoneResponse, items as Lang.Array<Note>) as Lang.String? {
        var op = response[PHONE_FIELD_OPERATION];
        if (PHONE_PONG.equals(op)) {
            return "Phone connected";
        }
        if (PHONE_CONFIRMED.equals(op)) {
            return "Sent to phone";
        }
        if (PHONE_DELETED.equals(op)) {
            return "Deleted by phone";
        }
        if (PHONE_MISSING.equals(op)) {
            return "Note unavailable";
        }
        if (PHONE_ERROR.equals(op)) {
            return "Phone sync failed";
        }
        if (PHONE_LOCKED.equals(op)) {
            return "Pair phone to sync";
        }
        if (PHONE_PAIR_COMMIT.equals(op)) {
            return "Pairing with phone";
        }
        var offset = response[PHONE_FIELD_OFFSET];
        if (PHONE_BLOCK.equals(op) && offset instanceof Lang.Number) {
            for (var i = 0; i < items.size(); i++) {
                var note = items[i];
                if (note.bytes > 0 && note.id.equals(response[PHONE_FIELD_NOTE_ID])) {
                    return "To phone " + (offset * 100) / note.bytes + "%";
                }
            }
        }
        return null;
    }
}
