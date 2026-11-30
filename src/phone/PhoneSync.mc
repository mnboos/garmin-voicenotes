import Toybox.Communications;
import Toybox.Lang;

(:background, :companion)
typedef PhoneResponse as
    Lang.Dictionary<Communications.TransmitKeyType, Communications.TransmitType>;

(:background, :companion)
typedef PhoneReplyCallback as (Method() as Void);

(:background, :companion)
module PhoneSync {
    const BLOCK_BYTES = 4096;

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
        var request = decodeRequest(message);
        if (request == null) {
            return null;
        }
        var response = answer(request, pairing);
        response["v"] = 1;
        response["rid"] = request.requestId;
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
                return op as PhoneOperation;
        }
        return null;
    }

    function decodeRequest(message as Lang.Object?) as PhoneRequest? {
        if (!(message instanceof Lang.Dictionary)) {
            return null;
        }
        var fields = message as Lang.Dictionary<Lang.Object, Lang.Object?>;
        var rid = FieldDecode.string(fields["rid"]);
        var op = FieldDecode.string(fields["op"]);
        if (FieldDecode.number(fields["v"]) != 1 || rid == null || op == null) {
            return null;
        }
        var operation = decodeOperation(op);
        if (operation == null) {
            return null;
        }
        var request = new PhoneRequest(operation, rid);
        var sealed = fields["sealed"];
        request.id = FieldDecode.string(fields["id"]);
        request.key = FieldDecode.string(fields["key"]);
        request.offset = FieldDecode.number(fields["offset"]);
        request.sealed = sealed instanceof Lang.Boolean && sealed;
        request.bytes = FieldDecode.number(fields["bytes"]);
        request.mac = FieldDecode.string(fields["mac"]);
        return request;
    }

    function answer(request as PhoneRequest, pairing as PhonePairing?) as PhoneResponse {
        try {
            if (PHONE_PING.equals(request.operation)) {
                var response = pong();
                var keys = PhoneCrypto.keys();
                if (keys != null) {
                    response["pair"] = keys.id;
                }
                if (pairing != null && pairing.waiting()) {
                    response["pairing"] = true;
                }
                return response;
            } else if (PHONE_PAIR_START.equals(request.operation)) {
                return pairing == null
                    ? { "op" => PHONE_PAIR_UNAVAILABLE }
                    : { "op" => PHONE_PAIR_COMMIT, "commit" => pairing.start() };
            } else if (PHONE_PAIR_KEY.equals(request.operation)) {
                return pairing == null
                    ? { "op" => PHONE_PAIR_UNAVAILABLE }
                    : pairing.receive(request.key);
            } else if (PHONE_NEXT.equals(request.operation)) {
                return offer();
            } else if (PHONE_READ.equals(request.operation)) {
                return block(request.id, request.offset, request.sealed);
            } else if (PHONE_SAVED.equals(request.operation)) {
                return confirm(request.id, request.bytes, request.mac);
            }
        } catch (e) {
            Log.warn("Handle phone sync request", e);
        }
        return { "op" => PHONE_ERROR };
    }

    function pong() as PhoneResponse {
        return { "op" => PHONE_PONG, "e2e" => 1 };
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
                "op" => PHONE_OFFER,
                "id" => note.id,
                "bytes" => note.bytes,
                "ext" => note.extension,
                "created" => note.created
            };
        }
        return { "op" => PHONE_EMPTY };
    }

    // The requested note or audio does not exist. "error" means the lookup itself failed.
    function missing(id as Lang.String?) as PhoneResponse {
        return { "op" => PHONE_MISSING, "id" => id };
    }

    // The phone must pair before it gets audio or marks a note as delivered.
    function locked(id as Lang.String?) as PhoneResponse {
        return { "op" => PHONE_LOCKED, "id" => id };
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
            "op" => PHONE_BLOCK,
            "id" => id,
            "offset" => offset,
            "data" => box.data,
            "mac" => box.mac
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
        return { "op" => PHONE_CONFIRMED, "id" => note.id };
    }

    function readBlock(
        note as Note,
        offset as Lang.Number,
        limit as Lang.Number
    ) as Lang.ByteArray? {
        if (offset < 0 || offset >= note.bytes) {
            return null;
        }
        for (var i = 0; i < note.chunks; i++) {
            var data = NoteStorage.readChunk(note.id, i);
            if (data == null) {
                return null;
            }
            if (offset < data.size()) {
                var end = offset + limit;
                if (end > data.size()) {
                    end = data.size();
                }
                return data.slice(offset, end);
            }
            offset -= data.size();
        }
        return null;
    }
}

// What the watch shows after answering the phone. Not needed by the background service.
(:companion)
module PhoneStatus {
    function text(response as PhoneResponse, items as Lang.Array<Note>) as Lang.String? {
        var op = response["op"];
        if (PHONE_PONG.equals(op)) {
            return "Phone connected";
        }
        if (PHONE_CONFIRMED.equals(op)) {
            return "Sent to phone";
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
        var offset = response["offset"];
        if (PHONE_BLOCK.equals(op) && offset instanceof Lang.Number) {
            for (var i = 0; i < items.size(); i++) {
                var note = items[i];
                if (note.bytes > 0 && note.id.equals(response["id"])) {
                    return "To phone " + (offset * 100) / note.bytes + "%";
                }
            }
        }
        return null;
    }
}
