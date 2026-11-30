import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.WatchUi;

(:background, :companion)
typedef PhoneResponse as Lang.Dictionary<Communications.TransmitKeyType, Communications.TransmitType>;

(:background, :companion)
typedef PhoneReplyCallback as Method() as Void;

(:background, :companion)
module PhoneSync {
    const BLOCK_BYTES = 4096;

    // Sync to the Android companion can be turned off in the settings.
    function enabled() as Lang.Boolean {
        return !(false).equals(Application.Properties.getValue("phoneSync"));
    }

    // Audio leaves the watch only encrypted for a paired phone. Pairing needs the app open, so
    // the background service passes no pairing.
    function reply(request as Lang.Object?, pairing as PhonePairing?) as PhoneResponse? {
        if (!(request instanceof Lang.Dictionary) || !enabled()) {
            return null;
        }
        var version = request["v"];
        var rid = request["rid"];
        var op = request["op"];
        if (!(version instanceof Lang.Number) || version != 1 ||
            !(rid instanceof Lang.String) || !(op instanceof Lang.String)) {
            return null;
        }
        var response = answer(request, pairing, op);
        if (response != null) {
            response["v"] = 1;
            response["rid"] = rid;
        }
        return response;
    }

    function answer(request as Lang.Dictionary, pairing as PhonePairing?, op as Lang.String) as PhoneResponse? {
        try {
            if (op.equals("ping")) {
                var response = pong();
                var keys = PhoneCrypto.keys();
                if (keys != null) {
                    response["pair"] = keys[0];
                }
                if (pairing != null && pairing.waiting()) {
                    response["pairing"] = true;
                }
                return response;
            } else if (op.equals("pair-start")) {
                return
                    pairing == null
                        ? { "op" => "pair-unavailable" }
                        : { "op" => "pair-commit", "commit" => pairing.start() };
            } else if (op.equals("pair-key")) {
                var key = request["key"];
                return
                    pairing == null
                        ? { "op" => "pair-unavailable" }
                        : pairing.receive(key instanceof Lang.String ? key : null);
            } else if (op.equals("next")) {
                return offer();
            }
            var value = request["id"];
            var id = value instanceof Lang.String ? value : null;
            if (op.equals("read")) {
                var offset = request["offset"];
                var sealed = request["sealed"];
                return block(id, offset instanceof Lang.Number ? offset : null,
                    sealed instanceof Lang.Boolean ? sealed : false);
            }
            if (op.equals("saved")) {
                var bytes = request["bytes"];
                var mac = request["mac"];
                return confirm(id, bytes instanceof Lang.Number ? bytes : null,
                    mac instanceof Lang.String ? mac : null);
            }
        } catch (e) {
            return { "op" => "error" };
        }
        return null;
    }

    function pong() as PhoneResponse {
        return { "op" => "pong", "e2e" => 1 };
    }

    function catalogue() as Lang.Array<Note> {
        return NoteStorage.load();
    }

    function sendable(note as Note) as Lang.Boolean {
        return (
            !"deleting".equals(note.state) &&
            !"recording".equals(note.state) &&
            !"draft".equals(note.state) &&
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
            if (!sendable(note) || (true).equals(Application.Storage.getValue("phone:" + note.id))) {
                continue;
            }
            return {
                "op" => "offer",
                "id" => note.id,
                "bytes" => note.bytes,
                "ext" => note.extension,
                "created" => note.created
            };
        }
        return { "op" => "empty" };
    }

    // The requested note or audio does not exist. "error" means the lookup itself failed.
    function missing(id as Lang.String?) as PhoneResponse {
        return { "op" => "missing", "id" => id };
    }

    // The phone must pair before it gets audio or marks a note as delivered.
    function locked(id as Lang.String?) as PhoneResponse {
        return { "op" => "locked", "id" => id };
    }

    function block(id as Lang.String?, offset as Lang.Number?, sealed as Lang.Boolean) as PhoneResponse {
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
            "op" => "block",
            "id" => id,
            "offset" => offset,
            "data" => box[0],
            "mac" => box[1]
        };
    }

    function confirm(id as Lang.String?, bytes as Lang.Number?, mac as Lang.String?) as PhoneResponse {
        var keys = PhoneCrypto.keys();
        if (keys == null || !PhoneCrypto.savedBy(keys, id, bytes, mac)) {
            return locked(id);
        }
        var note = find(id);
        if (note == null || bytes != note.bytes) {
            return missing(id);
        }
        Application.Storage.setValue("phone:" + note.id, true);
        return { "op" => "confirmed", "id" => note.id };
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
            var data = Application.Storage.getValue(note.id + ":" + i);
            if (!(data instanceof Lang.ByteArray)) {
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
        if ("pong".equals(op)) {
            return "Phone connected";
        }
        if ("confirmed".equals(op)) {
            return "Sent to phone";
        }
        if ("missing".equals(op)) {
            return "Note unavailable";
        }
        if ("error".equals(op)) {
            return "Phone sync failed";
        }
        if ("locked".equals(op)) {
            return "Pair phone to sync";
        }
        if ("pair-commit".equals(op)) {
            return "Pairing with phone";
        }
        var offset = response["offset"];
        if ("block".equals(op) && offset instanceof Lang.Number) {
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

(:background, :companion)
class PhoneReply extends Communications.ConnectionListener {
    var finished as PhoneReplyCallback?;
    function initialize(callback as PhoneReplyCallback?) {
        ConnectionListener.initialize();
        finished = callback;
    }
    function onComplete() as Void {
        if (finished != null) {
            finished.invoke();
        }
    }
    function onError() as Void {
        onComplete();
    }
}

// Reports whether the opening message reached the phone.
(:companion)
class PhoneHello extends Communications.ConnectionListener {
    var app as VoicenotesApp;
    function initialize(owner as VoicenotesApp) {
        ConnectionListener.initialize();
        app = owner;
    }
    function onComplete() as Void {
        app.phoneLink(true);
    }
    function onError() as Void {
        app.phoneLink(false);
    }
}

// Stores the phone's keys only if the person accepts the code shown with this attempt.
(:companion)
class PairingDelegate extends WatchUi.ConfirmationDelegate {
    var app as VoicenotesApp;
    var attempt as Lang.Number;
    function initialize(owner as VoicenotesApp, shown as Lang.Number) {
        ConfirmationDelegate.initialize();
        app = owner;
        attempt = shown;
    }
    function onResponse(response as WatchUi.Confirm) as Lang.Boolean {
        app.pairingAnswered(response == WatchUi.CONFIRM_YES, attempt);
        return true;
    }
}
