import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;

(:background)
typedef StoredSyncState as
    Lang.Dictionary<Application.Storage.KeyType, Application.Storage.ValueType>;

(:background)
module SyncTargets {
    const COUNT = 3;
    const COMPLETE = -1;
    const LEGACY_URL = "sync:legacyUrl";
    const PROGRESS_PREFIX = "sync:";
    const LEGACY_SENT_PREFIX = "sent:";
    const LEGACY_UPLOAD_PREFIX = "upload:";
    const LEGACY_RETRY_PREFIX = "retry:";
    const NEXT_SLOT_KEY = "sync:nextSlot";
    const NEXT_NOTE_PREFIX = "sync:nextNote:";
    const HTTPS_PREFIX = "https://";

    function get(slot as Lang.Number) as SyncTarget? {
        var url = Settings.serverUrl(slot);
        var token = Settings.serverToken(slot);
        var hostStart = HTTPS_PREFIX.length();
        if (
            url == null ||
            url.length() <= hostStart ||
            !HTTPS_PREFIX.equals(url.substring(0, hostStart)) ||
            url.find("?") != null ||
            url.find("#") != null ||
            url.find("@") != null ||
            url.find(" ") != null ||
            "/".equals(url.substring(hostStart, hostStart + 1)) ||
            token == null ||
            token.length() == 0
        ) {
            return null;
        }
        while (
            url.length() > hostStart &&
            "/".equals(url.substring(url.length() - 1, url.length()))
        ) {
            var trimmed = url.substring(0, url.length() - 1);
            if (trimmed == null) {
                return null;
            }
            url = trimmed;
        }
        return url.length() > hostStart ? new SyncTarget(url, token) : null;
    }

    function bindLegacy() as Void {
        if (Application.Storage.getValue(LEGACY_URL) == null) {
            var primary = get(0);
            Application.Storage.setValue(LEGACY_URL, primary == null ? "" : primary.url);
        }
    }

    function key(note as Note) as Lang.String {
        return PROGRESS_PREFIX + note.id;
    }

    function legacySentKey(note as Note) as Lang.String {
        return LEGACY_SENT_PREFIX + note.id;
    }

    function legacyUploadKey(note as Note) as Lang.String {
        return LEGACY_UPLOAD_PREFIX + note.id;
    }

    function nextSlot() as Lang.Number {
        var slot = Application.Storage.getValue(NEXT_SLOT_KEY);
        return slot instanceof Lang.Number && slot >= 0 && slot < COUNT ? slot : 0;
    }

    function nextNote(slot as Lang.Number) as Lang.Number {
        var index = Application.Storage.getValue(NEXT_NOTE_PREFIX + slot);
        return index instanceof Lang.Number && index >= 0 ? index : 0;
    }

    function saveRotation(
        nextSlot as Lang.Number,
        slot as Lang.Number,
        nextNote as Lang.Number
    ) as Void {
        Application.Storage.setValue(NEXT_SLOT_KEY, nextSlot);
        Application.Storage.setValue(NEXT_NOTE_PREFIX + slot, nextNote);
    }

    function save(note as Note, state as StoredSyncState) as Void {
        Application.Storage.setValue(key(note), state);
    }

    function clear(note as Note) as Void {
        Application.Storage.deleteValue(key(note));
        Application.Storage.deleteValue(legacySentKey(note));
        Application.Storage.deleteValue(legacyUploadKey(note));
        Application.Storage.deleteValue(LEGACY_RETRY_PREFIX + note.id);
    }

    function read(note as Note) as StoredSyncState {
        var state = Application.Storage.getValue(key(note));
        return state instanceof Lang.Dictionary ? state : {};
    }

    function hasPending(items as Lang.Array<Note>) as Lang.Boolean {
        var auto = Settings.autoUpload();
        for (var slot = 0; slot < COUNT; slot++) {
            var target = get(slot);
            if (target == null) {
                continue;
            }
            for (var i = 0; i < items.size(); i++) {
                var note = items[i];
                if (note.bytes <= 0 || note.isState(NOTE_DELETING) || note.isState(NOTE_DRAFT)) {
                    continue;
                }
                var entry = progress(note, read(note), slot, target.url);
                if (entry.cursor != COMPLETE && (auto || entry.manual)) {
                    return true;
                }
            }
        }
        return false;
    }

    function delivered(note as Note) as Lang.Boolean {
        if (note.bytes <= 0 || note.isState(NOTE_DELETING) || note.isState(NOTE_DRAFT)) {
            return false;
        }
        var received = NoteStorage.hasPhoneReceipt(note.id);
        var auto = Settings.autoUpload();
        var state = read(note);
        for (var slot = 0; slot < COUNT; slot++) {
            var target = get(slot);
            if (target == null) {
                continue;
            }
            var entry = progress(note, state, slot, target.url);
            if (entry.cursor == COMPLETE) {
                received = true;
            } else if (auto || entry.manual) {
                return false;
            }
        }
        return received;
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
        if (
            url instanceof Lang.String &&
            cursor instanceof Lang.Number &&
            manual instanceof Lang.Boolean &&
            revision instanceof Lang.Number
        ) {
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
                true.equals(Application.Storage.getValue(legacySentKey(note)))
            ) {
                return new SyncProgress(url, COMPLETE, false, 0);
            }
            var cursor = Application.Storage.getValue(legacyUploadKey(note));
            if (cursor instanceof Lang.Number && cursor >= 0 && cursor <= note.chunks) {
                return new SyncProgress(url, cursor, false, 0);
            }
        }
        return new SyncProgress(url, 0, false, 0);
    }
}

(:background)
module ReceiverResponse {
    function parseAcknowledgement(data as Communications.ContentType?) as Lang.Boolean? {
        if (!(data instanceof Lang.Dictionary)) {
            return null;
        }
        var ok = data["ok"];
        return ok instanceof Lang.Boolean ? ok : null;
    }
}

(:background)
enum UploadContentType {
    UPLOAD_CONTENT_AUDIO = "application/octet-stream",
    UPLOAD_CONTENT_JSON = "application/json"
}

(:background)
class SyncTransfer {
    const AUTHORIZATION_HEADER = "Authorization";
    const CONTENT_TYPE_HEADER = "Content-Type";
    const BEARER_PREFIX = "Bearer ";
    const HTTP_OK = 200;
    const HTTP_CONFLICT = 409;

    var note as Note;
    var slot as Lang.Number;
    var target as SyncTarget;
    var cursor as Lang.Number;
    var manual as Lang.Boolean;
    var revision as Lang.Number;
    var deadline as Lang.Number?;
    var finished as (Method(error as Lang.String?) as Void);

    function initialize(
        selected as Note,
        destination as Lang.Number,
        settings as SyncTarget,
        progress as SyncProgress,
        stopAt as Lang.Number?,
        callback as (Method(error as Lang.String?) as Void)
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
        return (
            settings != null &&
            target.url.equals(settings.url) &&
            target.token.equals(settings.token)
        );
    }

    function requestHeaders(
        contentType as UploadContentType
    ) as Lang.Dictionary<Lang.String, Lang.String> {
        return {
            AUTHORIZATION_HEADER => BEARER_PREFIX + target.token,
            CONTENT_TYPE_HEADER => contentType
        };
    }

    function send() as Void {
        if (deadline != null && System.getTimer() >= deadline) {
            finished.invoke(null);
            return;
        }
        if (!manual && !Settings.autoUpload()) {
            finished.invoke("Automatic sync is off");
            return;
        }
        if (!targetStillConfigured()) {
            finished.invoke("Settings changed");
            return;
        }
        var path = "/api/notes/" + note.id;
        var sendingAudio = cursor < note.chunks;
        var options = {
            :method => sendingAudio
                ? Communications.HTTP_REQUEST_METHOD_PUT
                : Communications.HTTP_REQUEST_METHOD_POST,
            :headers => requestHeaders(sendingAudio ? UPLOAD_CONTENT_AUDIO : UPLOAD_CONTENT_JSON),
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        };
        var metadata = null;
        if (sendingAudio) {
            var chunk = NoteStorage.readChunk(note.id, cursor);
            if (chunk == null) {
                finished.invoke("Missing audio");
                return;
            }
            options[:body] = chunk;
            path += "/chunks/" + cursor;
        } else {
            path += "/complete";
            metadata = {
                "id" => note.id,
                "created" => note.created,
                "seconds" => note.seconds,
                "state" => note.state,
                "chunks" => note.chunks,
                "bytes" => note.bytes,
                "extension" => note.extension,
                "format" => note.format.toArray()
            };
        }
        try {
            Communications.makeWebRequest(target.url + path, metadata, options, method(:response));
        } catch (e) {
            Log.warn("Send recording to server", e);
            finished.invoke("Connection unavailable");
        }
    }

    function response(code as Lang.Number, data as Communications.ContentType?) as Void {
        if (!targetStillConfigured()) {
            finished.invoke("Settings changed");
            return;
        }
        var error = acknowledge(code, data);
        if (error != null || cursor == SyncTargets.COMPLETE) {
            finished.invoke(error);
        } else {
            send();
        }
    }

    function acknowledge(code as Lang.Number, data as Communications.ContentType?) as Lang.String? {
        var error = null;
        try {
            // Re-read state to preserve other targets' progress. A deleted recording has no first chunk.
            if (!NoteStorage.hasChunk(note.id, 0)) {
                return "Recording deleted";
            }
            var state = SyncTargets.read(note);
            var progress = SyncTargets.progress(note, state, slot, target.url);
            if (
                progress.cursor != cursor ||
                progress.manual != manual ||
                progress.revision != revision
            ) {
                return "Sync queue changed";
            }
            var ok = code == HTTP_OK ? ReceiverResponse.parseAcknowledgement(data) : null;
            if (code == HTTP_OK && ok == null) {
                System.println("WARN Invalid receiver acknowledgement");
                return "Invalid receiver acknowledgement";
            }
            if (ok == true) {
                var complete = cursor == note.chunks;
                cursor = complete ? SyncTargets.COMPLETE : cursor + 1;
                state[slot] = (
                    new SyncProgress(target.url, cursor, !complete && manual, revision)
                ).toArray();
                SyncTargets.save(note, state);
            } else {
                if (code == HTTP_CONFLICT) {
                    state[slot] = (new SyncProgress(target.url, 0, manual, revision)).toArray();
                    SyncTargets.save(note, state);
                }
                error = "Sync error " + code;
            }
        } catch (e) {
            Log.warn("Save server sync progress", e);
            error = "Could not save sync progress";
        }
        return error;
    }
}
