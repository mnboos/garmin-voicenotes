import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;

(:background)
typedef StoredSyncState as Lang.Dictionary<Application.Storage.KeyType, Application.Storage.ValueType>;

(:background)
class SyncProgress {
    var url as Lang.String;
    var cursor as Lang.Number;
    var manual as Lang.Boolean;
    var revision as Lang.Number;

    function initialize(url as Lang.String, cursor as Lang.Number, manual as Lang.Boolean, revision as Lang.Number) {
        self.url = url;
        self.cursor = cursor;
        self.manual = manual;
        self.revision = revision;
    }
}

(:background)
module SyncTargets {
    const COUNT = 3;
    const LEGACY_URL = "sync:legacyUrl";

    function get(slot as Lang.Number) as Lang.Array<Lang.String>? {
        var suffix = slot == 0 ? "" : (slot + 1).toString();
        var url = Application.Properties.getValue("serverUrl" + suffix);
        var token = Application.Properties.getValue("serverToken" + suffix);
        if (
            !(url instanceof Lang.String) ||
            url.length() < 9 ||
            !"https://".equals(url.substring(0, 8)) ||
            url.find("?") != null ||
            url.find("#") != null ||
            url.find("@") != null ||
            url.find(" ") != null ||
            "/".equals(url.substring(8, 9)) ||
            !(token instanceof Lang.String) ||
            token.length() == 0
        ) {
            return null;
        }
        while (url.length() > 8 && "/".equals(url.substring(url.length() - 1, url.length()))) {
            var trimmed = url.substring(0, url.length() - 1);
            if (trimmed == null) {
                return null;
            }
            url = trimmed;
        }
        return url.length() > 8 ? [url, token] : null;
    }

    function bindLegacy() as Void {
        if (Application.Storage.getValue(LEGACY_URL) == null) {
            var primary = get(0);
            Application.Storage.setValue(LEGACY_URL, primary == null ? "" : primary[0]);
        }
    }

    function key(note as Note) as Lang.String {
        return "sync:" + note.id;
    }

    function read(note as Note) as StoredSyncState {
        var state = Application.Storage.getValue(key(note));
        return state instanceof Lang.Dictionary ? state : {};
    }

    function hasPending(items as Lang.Array<Note>) as Lang.Boolean {
        var auto = (true).equals(Application.Properties.getValue("autoUpload"));
        for (var slot = 0; slot < COUNT; slot++) {
            var target = get(slot);
            if (target == null) {
                continue;
            }
            for (var i = 0; i < items.size(); i++) {
                var note = items[i];
                if (
                    note.bytes <= 0 ||
                    "deleting".equals(note.state) ||
                    "draft".equals(note.state)
                ) {
                    continue;
                }
                var entry = progress(note, read(note), slot, target[0]);
                if (entry.cursor != -1 && (auto || entry.manual)) {
                    return true;
                }
            }
        }
        return false;
    }

    function readProgress(state as StoredSyncState, slot as Lang.Number) as SyncProgress? {
        var entry = state[slot];
        if (!(entry instanceof Lang.Array) || entry.size() != 4) {
            return null;
        }
        var url = entry[0];
        var cursor = entry[1];
        var manual = entry[2];
        var revision = entry[3];
        if (url instanceof Lang.String && cursor instanceof Lang.Number &&
            manual instanceof Lang.Boolean && revision instanceof Lang.Number) {
            return new SyncProgress(url, cursor, manual, revision);
        }
        return null;
    }

    function progress(
        note as Note,
        state as StoredSyncState,
        slot as Lang.Number,
        url as Lang.String
    ) as SyncProgress {
        var entry = readProgress(state, slot);
        if (entry != null && entry.url.equals(url)) {
            return entry;
        }
        if (entry == null && slot == 0 && url.equals(Application.Storage.getValue(LEGACY_URL))) {
            if (
                note.uploaded == true ||
                (true).equals(Application.Storage.getValue("sent:" + note.id))
            ) {
                return new SyncProgress(url, -1, false, 0);
            }
            var cursor = Application.Storage.getValue("upload:" + note.id);
            if (cursor instanceof Lang.Number && cursor >= 0 && cursor <= note.chunks) {
                return new SyncProgress(url, cursor, false, 0);
            }
        }
        return new SyncProgress(url, 0, false, 0);
    }
}

(:background)
class SyncTransfer {
    var note as Note;
    var slot as Lang.Number;
    var target as Lang.Array<Lang.String>;
    var cursor as Lang.Number;
    var manual as Lang.Boolean;
    var revision as Lang.Number;
    var deadline as Lang.Number?;
    var finished as Method(error as Lang.String?) as Void;

    function initialize(
        selected as Note,
        destination as Lang.Number,
        settings as Lang.Array<Lang.String>,
        progress as SyncProgress,
        stopAt as Lang.Number?,
        callback as Method(error as Lang.String?) as Void
    ) {
        note = selected;
        slot = destination;
        target = settings;
        cursor = progress.cursor;
        manual = progress.manual;
        revision = progress.revision;
        deadline = stopAt;
        finished = callback;
    }

    function targetStillConfigured() as Lang.Boolean {
        var settings = SyncTargets.get(slot);
        return settings != null && target[0].equals(settings[0]) && target[1].equals(settings[1]);
    }

    function send() as Void {
        if (deadline != null && System.getTimer() >= deadline) {
            finished.invoke(null);
            return;
        }
        if (!manual && !(true).equals(Application.Properties.getValue("autoUpload"))) {
            finished.invoke("Automatic sync is off");
            return;
        }
        if (!targetStillConfigured()) {
            finished.invoke("Settings changed");
            return;
        }
        var path = "/api/notes/" + note.id;
        var options = {
            :method => Communications.HTTP_REQUEST_METHOD_PUT,
            :headers => {
                "Authorization" => "Bearer " + target[1],
                "Content-Type" => "application/octet-stream"
            },
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        };
        var metadata = null;
        if (cursor < note.chunks) {
            var chunk = Application.Storage.getValue(note.id + ":" + cursor);
            if (!(chunk instanceof Lang.ByteArray)) {
                finished.invoke("Missing audio");
                return;
            }
            options[:body] = chunk;
            path += "/chunks/" + cursor;
        } else {
            options[:method] = Communications.HTTP_REQUEST_METHOD_POST;
            options[:headers] = {
                "Authorization" => "Bearer " + target[1],
                "Content-Type" => "application/json"
            };
            path += "/complete";
            metadata = {
                "id" => note.id,
                "created" => note.created,
                "seconds" => note.seconds,
                "state" => note.state,
                "chunks" => note.chunks,
                "bytes" => note.bytes,
                "extension" => note.extension,
                "format" => note.format
            };
        }
        try {
            Communications.makeWebRequest(target[0] + path, metadata, options, method(:response));
        } catch (e) {
            finished.invoke("Connection unavailable");
        }
    }

    function response(code as Lang.Number, data as Communications.ContentType?) as Void {
        if (!targetStillConfigured()) {
            finished.invoke("Settings changed");
            return;
        }
        var error = acknowledge(code, data);
        if (error != null || cursor == -1) {
            finished.invoke(error);
        } else {
            send();
        }
    }

    function acknowledge(code as Lang.Number, data as Communications.ContentType?) as Lang.String? {
        var error = null;
        try {
            // Re-read state to preserve other targets' progress. A deleted recording has no first chunk.
            if (Application.Storage.getValue(note.id + ":0") == null) {
                return "Recording deleted";
            }
            var state = SyncTargets.read(note);
            var progress = SyncTargets.progress(note, state, slot, target[0]);
            if (progress.cursor != cursor || progress.manual != manual || progress.revision != revision) {
                return "Sync queue changed";
            }
            var ok = data instanceof Lang.Dictionary ? data["ok"] : null;
            if (code == 200 && ok instanceof Lang.Boolean && ok) {
                var complete = cursor == note.chunks;
                cursor = complete ? -1 : cursor + 1;
                state[slot] = [target[0], cursor, !complete && manual, revision];
                Application.Storage.setValue(SyncTargets.key(note), state);
            } else {
                if (code == 409) {
                    state[slot] = [target[0], 0, manual, revision];
                    Application.Storage.setValue(SyncTargets.key(note), state);
                }
                error = "Sync error " + code;
            }
        } catch (e) {
            error = "Could not save sync progress";
        }
        return error;
    }
}
