import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.WatchUi;

(:background, :companion)
module PhoneSync {
    const BLOCK_BYTES = 4096;

    // Sync to the Android companion can be turned off in the settings.
    function enabled() as Lang.Boolean {
        return Application.Properties.getValue("phoneSync") != false;
    }

    // Audio leaves the watch only encrypted for a paired phone. Pairing needs the app open, so
    // the background service passes no pairing.
    function reply(request as Lang.Dictionary, pairing) as Lang.Dictionary? {
        if (!enabled()) {
            return null;
        }
        var rid = request["rid"];
        var op = request["op"];
        if (request["v"] != 1 || !(rid instanceof Lang.String) || !(op instanceof Lang.String)) {
            return null;
        }
        var response = null;
        try {
            if (op.equals("ping")) {
                response = { "op" => "pong", "e2e" => 1 };
                var keys = PhoneCrypto.keys();
                if (keys != null) {
                    response["pair"] = keys[0];
                }
                if (pairing != null && pairing.waiting()) {
                    response["pairing"] = true;
                }
            } else if (op.equals("pair-start")) {
                response =
                    pairing == null
                        ? { "op" => "pair-unavailable" }
                        : { "op" => "pair-commit", "commit" => pairing.start() };
            } else if (op.equals("pair-key")) {
                response =
                    pairing == null
                        ? { "op" => "pair-unavailable" }
                        : pairing.receive(request["key"]);
            } else if (op.equals("next")) {
                response = offer();
            } else if (op.equals("read")) {
                response = block(request["id"], request["offset"], request["sealed"] == true);
            } else if (op.equals("saved")) {
                response = confirm(request["id"], request["bytes"], request["mac"]);
            }
        } catch (e) {
            response = { "op" => "error" };
        }
        if (response != null) {
            response["v"] = 1;
            response["rid"] = rid;
        }
        return response;
    }

    function catalogue() as Lang.Array<Lang.Dictionary> {
        var items = Application.Storage.getValue("notes") as Lang.Array<Lang.Dictionary>?;
        return items == null ? [] as Lang.Array<Lang.Dictionary> : items;
    }

    function sendable(note as Lang.Dictionary) as Lang.Boolean {
        return (
            !"deleting".equals(note["state"]) &&
            !"recording".equals(note["state"]) &&
            !"draft".equals(note["state"]) &&
            note["bytes"] > 0
        );
    }

    function find(id) as Lang.Dictionary? {
        if (!(id instanceof Lang.String)) {
            return null;
        }
        var items = catalogue();
        for (var i = 0; i < items.size(); i++) {
            var note = items[i] as Lang.Dictionary;
            if (id.equals(note["id"]) && sendable(note)) {
                return note;
            }
        }
        return null;
    }

    function offer() as Lang.Dictionary {
        var items = catalogue();
        for (var i = 0; i < items.size(); i++) {
            var note = items[i] as Lang.Dictionary;
            if (!sendable(note) || Application.Storage.getValue("phone:" + note["id"]) == true) {
                continue;
            }
            return {
                "op" => "offer",
                "id" => note["id"],
                "bytes" => note["bytes"],
                "ext" => note["extension"],
                "created" => note["created"]
            };
        }
        return { "op" => "empty" };
    }

    // The requested note or audio does not exist. "error" means the lookup itself failed.
    function missing(id) as Lang.Dictionary {
        return { "op" => "missing", "id" => id };
    }

    // The phone must pair before it gets audio or marks a note as delivered.
    function locked(id) as Lang.Dictionary {
        return { "op" => "locked", "id" => id };
    }

    function block(id, offset, sealed as Lang.Boolean) as Lang.Dictionary {
        var keys = PhoneCrypto.keys();
        if (!sealed || keys == null) {
            return locked(id);
        }
        var note = find(id);
        if (note == null || !(offset instanceof Lang.Number)) {
            return missing(id);
        }
        var data = readBlock(note, offset, BLOCK_BYTES);
        if (data == null) {
            return missing(id);
        }
        var box = PhoneCrypto.seal(keys, id as Lang.String, note["bytes"], offset, data);
        return {
            "op" => "block",
            "id" => id,
            "offset" => offset,
            "data" => box[0],
            "mac" => box[1]
        };
    }

    function confirm(id, bytes, mac) as Lang.Dictionary {
        var keys = PhoneCrypto.keys();
        if (keys == null || !PhoneCrypto.savedBy(keys, id, bytes, mac)) {
            return locked(id);
        }
        var note = find(id);
        if (note == null || bytes != note["bytes"]) {
            return missing(id);
        }
        Application.Storage.setValue("phone:" + id, true);
        return { "op" => "confirmed", "id" => id };
    }

    function readBlock(
        note as Lang.Dictionary,
        offset as Lang.Number,
        limit as Lang.Number
    ) as Lang.ByteArray? {
        if (offset < 0 || offset >= note["bytes"]) {
            return null;
        }
        for (var i = 0; i < note["chunks"]; i++) {
            var data = Application.Storage.getValue(note["id"] + ":" + i);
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
    function text(response as Lang.Dictionary, items as Lang.Array) as Lang.String? {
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
        if ("block".equals(op)) {
            for (var i = 0; i < items.size(); i++) {
                var note = items[i] as Lang.Dictionary;
                if (note["id"].equals(response["id"])) {
                    return "To phone " + (response["offset"] * 100) / note["bytes"] + "%";
                }
            }
        }
        return null;
    }
}

(:background, :companion)
class PhoneReply extends Communications.ConnectionListener {
    var finished as Lang.Method?;
    function initialize(callback as Lang.Method?) {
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
