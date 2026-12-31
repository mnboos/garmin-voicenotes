import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.Test;

// Watch storage chunk size used by the recorder.
const CHUNK_BYTES = 4096;
// Larger than the 80,000-byte limit the phone sync used to have.
const LARGE_BYTES = 96044;

// The Android companion checks the same bytes in WatchRequestTest.
(:test)
function directBluetoothWire(logger as Test.Logger) as Lang.Boolean {
    var request = DirectPhoneWire.decode([
        1, 1, 0, 4, 114, 101, 97, 100, 2, 0, 2, 114, 49, 3, 0, 4, 97, 49, 45, 50,
        5, 0, 4, 0, 0, 1, 2, 6, 0, 1, 1
    ]b);
    if (request == null) {
        return false;
    }
    Test.assert(PHONE_READ.equals(request.operation) && "r1".equals(request.requestId));
    Test.assert("a1-2".equals(request.id));
    Test.assert(request.offset == 258);
    Test.assert(request.sealed);
    Test.assert(DirectPhoneWire.decode([1, 5, 0, 4, 0, 0]b) == null);
    var reply = DirectPhoneWire.encode({
        "op" => "block", "rid" => "r1", "id" => "a1-2", "offset" => 258,
        "mac" => [1, 255]b, "data" => [128, 129, 255]b
    });
    Test.assert(hex(reply).equals("01010005626c6f636b020002723103000461312d32050004000001020c000201ff1200038081ff"));
    return true;
}

function ask(op as Lang.String, extra as PhoneResponse) as PhoneResponse? {
    var request = { "v" => 1, "rid" => "r", "op" => op } as PhoneResponse;
    var keys = extra.keys();
    for (var i = 0; i < keys.size(); i++) {
        request[keys[i]] = extra[keys[i]];
    }
    return PhoneSync.reply(request, null);
}

function filled(size as Lang.Number, value as Lang.Number) as Lang.ByteArray {
    var bytes = new [size]b;
    for (var i = 0; i < size; i++) {
        bytes[i] = value;
    }
    return bytes;
}

function hex(bytes as Lang.ByteArray) as Lang.String {
    return (
        StringUtil.convertEncodedString(bytes, {
            :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_HEX
        }) as Lang.String
    ).toLower();
}

function base64(bytes as Lang.ByteArray) as Lang.String {
    return (
        StringUtil.convertEncodedString(bytes, {
            :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_BASE64
        }) as Lang.String
    );
}

// The vector tests/WatchCryptoTest.java checks in the Android companion.
function vectorKeys() as PhoneKeys {
    return PhoneCrypto.derive(filled(32, 1), filled(64, 2), filled(64, 3)).keys;
}

function pairPhone() as Void {
    PhoneCrypto.storeKeys(vectorKeys());
}

function read(id as Lang.String, offset as Lang.Number or Lang.String or Null) as PhoneResponse? {
    return ask("read", { "id" => id, "offset" => offset, "sealed" => true });
}

function save(id as Lang.String, bytes as Lang.Number) as PhoneResponse? {
    var mac = PhoneCrypto.hmac(vectorKeys().authenticationKey, [
        PhoneCrypto.text("saved\n" + id + "\n" + bytes + "\n")
    ]);
    return ask("saved", { "id" => id, "bytes" => bytes, "mac" => base64(mac) });
}

function op(reply as PhoneResponse?) as Lang.String? {
    return reply == null ? null : reply["op"] as Lang.String;
}

// Byte p of every stored test note is p % 256, so any block can be checked from its offset.
function storeNote(
    id as Lang.String,
    bytes as Lang.Number,
    state as NoteState
) as Lang.Dictionary<Application.Storage.KeyType, Application.Storage.ValueType> {
    var pattern = new [256]b;
    for (var i = 0; i < 256; i++) {
        pattern[i] = i;
    }
    var chunks = 0;
    for (var start = 0; start < bytes; start += CHUNK_BYTES) {
        var size = bytes - start < CHUNK_BYTES ? bytes - start : CHUNK_BYTES;
        var data = new [0]b;
        while (data.size() + 256 <= size) {
            data.addAll(pattern);
        }
        data.addAll(pattern.slice(0, size - data.size()));
        NoteStorage.writeChunk(id, chunks, data);
        chunks++;
    }
    return {
        "id" => id,
        "state" => state,
        "bytes" => bytes,
        "chunks" => chunks,
        "extension" => "wav",
        "created" => 1,
        "seconds" => 0,
        "format" => [0, 0, 0, 0]
    };
}

// What the phone does: check the MAC, decrypt, and remove the padding.
function decode(reply as PhoneResponse, size as Lang.Number) as Lang.ByteArray {
    var keys = vectorKeys();
    var sealed = reply["data"] as Lang.ByteArray;
    var header = PhoneCrypto.text(
        "block\n" + reply["id"] + "\n" + size + "\n" + reply["offset"] + "\n"
    );
    Test.assert(PhoneCrypto.hmac(keys.authenticationKey, [header, sealed]).equals(reply["mac"]));
    var cipher = new Cryptography.Cipher({
        :algorithm => Cryptography.CIPHER_AES256,
        :mode => Cryptography.MODE_CBC,
        :key => keys.encryptionKey,
        :iv => sealed.slice(0, 16)
    });
    var plain = cipher.decrypt(sealed.slice(16, null));
    var pad = plain[plain.size() - 1];
    Test.assert(pad >= 1 && pad <= 16);
    return plain.slice(0, plain.size() - pad);
}

function checkBlock(
    reply as PhoneResponse?,
    offset as Lang.Number,
    total as Lang.Number
) as Lang.Number {
    if (reply == null) {
        throw new Lang.InvalidValueException("Expected a block response");
    }
    Test.assertEqual("block", reply["op"]);
    Test.assertEqual(offset, reply["offset"]);
    var data = decode(reply, total);
    var size = data.size();
    Test.assert(size > 0 && size <= PhoneSync.BLOCK_BYTES);
    // Every block but the last is full, whatever the size of the stored chunks.
    var left = total - offset;
    Test.assertEqual(left < PhoneSync.BLOCK_BYTES ? left : PhoneSync.BLOCK_BYTES, size);
    Test.assertEqual(offset % 256, data[0]);
    Test.assertEqual((offset + size - 1) % 256, data[size - 1]);
    return size;
}

(:test)
function phoneProtocolBasics(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        Test.assertEqual("pong", op(ask("ping", {})));
        Test.assertEqual("empty", op(ask("next", {})));
        Test.assert(ask("bogus", {}) == null);
        Test.assert(PhoneSync.reply({ "v" => 2, "rid" => "r", "op" => "ping" }, null) == null);
        Test.assert(PhoneSync.reply({ "v" => 1, "op" => "ping" }, null) == null);
        Test.assert(PhoneSync.reply({ "v" => "1", "rid" => "r", "op" => "ping" }, null) == null);
        Test.assert(PhoneSync.reply({ "v" => 1, "rid" => "r", "op" => true }, null) == null);
        var reply = ask("ping", {}) as PhoneResponse;
        Test.assertEqual("r", reply["rid"]);
        Test.assertEqual(1, reply["v"]);
        Test.assertEqual(1, reply["e2e"]);
        Test.assert(reply["pair"] == null);
        pairPhone();
        Test.assertEqual(vectorKeys().id, (ask("ping", {}) as PhoneResponse)["pair"]);
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function phoneSkipsUnsendableNotes(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        Application.Storage.setValue(NoteStorage.CATALOGUE_KEY, [
            storeNote("deleting", 10, NOTE_DELETING),
            storeNote("recording", 10, NOTE_RECORDING),
            storeNote("draft", 10, NOTE_DRAFT),
            storeNote("empty", 0, NOTE_INTERRUPTED),
            storeNote("sent", 10, NOTE_SAVED),
            storeNote("partial", 20, NOTE_INTERRUPTED)
        ]);
        NoteStorage.savePhoneReceipt("sent");
        var offer = ask("next", {}) as PhoneResponse;
        Test.assertEqual("offer", offer["op"]);
        Test.assertEqual("partial", offer["id"]);
        Test.assertEqual(20, offer["bytes"]);
        Test.assertEqual("wav", offer["ext"]);
        pairPhone();
        Test.assertEqual("missing", op(read("deleting", 0)));
        Test.assertEqual("missing", op(read("recording", 0)));
        Test.assertEqual("missing", op(save("deleting", 10)));
        Test.assertEqual("missing", op(read("draft", 0)));
        Test.assertEqual("missing", op(save("draft", 10)));
        Test.assert(!NoteStorage.hasPhoneReceipt("draft"));
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function phoneReportsMissingAudio(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        var note = storeNote("gap", 3 * CHUNK_BYTES, NOTE_SAVED);
        Application.Storage.setValue(NoteStorage.CATALOGUE_KEY, [note]);
        NoteStorage.deleteChunk("gap", 1);
        pairPhone();
        Test.assertEqual("block", op(read("gap", 0)));
        Test.assertEqual("missing", op(read("gap", CHUNK_BYTES)));
        Test.assertEqual("missing", op(read("gap", -1)));
        Test.assertEqual("missing", op(read("gap", 3 * CHUNK_BYTES)));
        Test.assertEqual("missing", op(read("gap", "0")));
        Test.assertEqual("missing", op(read("gap", null)));
        Test.assertEqual("missing", op(read("nope", 0)));
        Test.assertEqual("missing", op(ask("read", { "offset" => 0, "sealed" => true })));
        Test.assertEqual("missing", op(save("gap", 1)));
        var missing = save("gap", 1);
        Test.assertEqual("gap", missing == null ? null : missing["id"]);
        Test.assert(!NoteStorage.hasPhoneReceipt("gap"));
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function phoneReportsFailure(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        var incomplete = storeNote("bad", 10, NOTE_SAVED);
        incomplete.remove("seconds");
        Application.Storage.setValue(NoteStorage.CATALOGUE_KEY, [incomplete]);
        pairPhone();
        Test.assertEqual("error", op(ask("next", {})));
        Test.assertEqual("error", op(read("bad", 0)));
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function phoneSendsLargeNote(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        Application.Storage.setValue(NoteStorage.CATALOGUE_KEY, [storeNote("big", LARGE_BYTES, NOTE_SAVED)]);
        pairPhone();
        var offer = ask("next", {}) as PhoneResponse;
        Test.assertEqual("offer", offer["op"]);
        Test.assertEqual(LARGE_BYTES, offer["bytes"]);

        var offset = 0;
        var blocks = 0;
        while (offset < LARGE_BYTES) {
            offset += checkBlock(read("big", offset), offset, LARGE_BYTES);
            blocks++;
        }
        Test.assertEqual(LARGE_BYTES, offset);
        logger.debug("large note sent in " + blocks + " blocks");

        Test.assertEqual("confirmed", op(save("big", LARGE_BYTES)));
        Test.assertEqual("empty", op(ask("next", {})));
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function phoneResumesMidTransfer(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        var total = 3 * CHUNK_BYTES;
        Application.Storage.setValue(NoteStorage.CATALOGUE_KEY, [storeNote("resume", total, NOTE_SAVED)]);
        pairPhone();
        Test.assertEqual(CHUNK_BYTES, checkBlock(read("resume", CHUNK_BYTES), CHUNK_BYTES, total));
        // Mid-chunk, near a chunk end, and inside a later chunk.
        Test.assertEqual(CHUNK_BYTES, checkBlock(read("resume", 1000), 1000, total));
        Test.assertEqual(CHUNK_BYTES, checkBlock(read("resume", 3996), 3996, total));
        Test.assertEqual(3 * CHUNK_BYTES - 9001, checkBlock(read("resume", 9001), 9001, total));
        Test.assertEqual(1, checkBlock(read("resume", 12287), 12287, total));
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function phoneFillsBlocksFromSmallChunks(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        var total = 10000;
        var note = storeNote("small", total, NOTE_SAVED);
        var whole = new [0]b;
        for (var i = 0; i < 3; i++) {
            whole.addAll(NoteStorage.readChunk("small", i) as Lang.ByteArray);
        }
        // Chunks of 700 bytes, with a shorter one at the end.
        var chunks = 0;
        for (var start = 0; start < total; start += 700) {
            var end = start + 700 < total ? start + 700 : total;
            NoteStorage.writeChunk("small", chunks, whole.slice(start, end));
            chunks++;
        }
        note["chunks"] = chunks;
        Application.Storage.setValue(NoteStorage.CATALOGUE_KEY, [note]);
        pairPhone();
        Test.assertEqual(4096, checkBlock(read("small", 0), 0, total));
        Test.assertEqual(4096, checkBlock(read("small", 4096), 4096, total));
        // A repeated request gets the same block.
        Test.assertEqual(4096, checkBlock(read("small", 4096), 4096, total));
        Test.assertEqual(1808, checkBlock(read("small", 8192), 8192, total));
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function phoneContinuesWithoutRereading(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        var total = 4 * CHUNK_BYTES;
        Application.Storage.setValue(NoteStorage.CATALOGUE_KEY, [storeNote("ahead", total, NOTE_SAVED)]);
        pairPhone();
        checkBlock(read("ahead", CHUNK_BYTES), CHUNK_BYTES, total);
        // Only a lookup from the start of the note needs the first chunk.
        NoteStorage.deleteChunk("ahead", 0);
        checkBlock(read("ahead", CHUNK_BYTES), CHUNK_BYTES, total);
        checkBlock(read("ahead", 2 * CHUNK_BYTES), 2 * CHUNK_BYTES, total);
        checkBlock(read("ahead", 3 * CHUNK_BYTES), 3 * CHUNK_BYTES, total);
        Test.assertEqual("missing", op(read("ahead", 0)));
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function phoneStatusTexts(logger as Test.Logger) as Lang.Boolean {
    var note = new Note("n", 0, NOTE_SAVED, "wav", new NoteFormat(0, 0, 0, 0));
    note.bytes = 2000;
    var items = [note];
    Test.assertEqual("Phone connected", PhoneStatus.text({ "op" => "pong" }, items));
    Test.assertEqual("Sent to phone", PhoneStatus.text({ "op" => "confirmed" }, items));
    Test.assertEqual("Deleted by phone", PhoneStatus.text({ "op" => "deleted" }, items));
    Test.assertEqual("Note unavailable", PhoneStatus.text({ "op" => "missing" }, items));
    Test.assertEqual("Phone sync failed", PhoneStatus.text({ "op" => "error" }, items));
    Test.assertEqual("Pair phone to sync", PhoneStatus.text({ "op" => "locked" }, items));
    Test.assertEqual(
        "To phone 50%",
        PhoneStatus.text({ "op" => "block", "id" => "n", "offset" => 1000 }, items)
    );
    Test.assert(PhoneStatus.text({ "op" => "block", "id" => "x", "offset" => 0 }, items) == null);
    Test.assert(PhoneStatus.text({ "op" => "offer" }, items) == null);
    return true;
}

// Must match tests/WatchCryptoTest.java in the Android companion byte for byte.
(:test)
function phoneCryptoMatchesCompanion(logger as Test.Logger) as Lang.Boolean {
    var derived = PhoneCrypto.derive(filled(32, 1), filled(64, 2), filled(64, 3));
    var keys = derived.keys;
    Test.assertEqual("39b7aa647c599c38", keys.id.toLower());
    Test.assertEqual("301993", derived.code);
    Test.assertEqual(
        "f6a563b9549cc520b7318f56e1148b97a7a5497231261d627e73e622eb665c5d",
        hex(PhoneCrypto.watchTag(keys))
    );
    Test.assertEqual(
        "6858c241d539dae4225f6229d0ac7a5b5b94a2d3e54a474488a2770debbe6155",
        hex(PhoneCrypto.hmac(keys.authenticationKey, [PhoneCrypto.text("saved\na1-2\n4097\n")]))
    );
    Test.assertEqual(
        "b230f98e039eeef6a30574db21383e86dd9c8e0c97f037a5d6318944ccadf8a3",
        hex(PhoneCrypto.hmac(keys.authenticationKey, [PhoneCrypto.text("delete\na1-2\n")]))
    );
    return true;
}

function deleteMac(id as Lang.String) as Lang.String {
    var mac = PhoneCrypto.hmac(vectorKeys().authenticationKey, [
        PhoneCrypto.text("delete\n" + id + "\n")
    ]);
    return base64(mac);
}

function deleteOnWatch(id as Lang.String) as PhoneResponse? {
    return ask("delete", { "id" => id, "mac" => deleteMac(id) });
}

(:test)
function phoneDeletesNotes(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        Application.Storage.setValue(NoteStorage.CATALOGUE_KEY, [
            storeNote("gone", 5000, NOTE_SAVED),
            storeNote("kept", 100, NOTE_SAVED),
            storeNote("live", 100, NOTE_RECORDING)
        ]);
        NoteStorage.savePhoneReceipt("gone");
        // Only the paired phone may delete, with a MAC for this note.
        Test.assertEqual("locked", op(deleteOnWatch("gone")));
        pairPhone();
        Test.assertEqual("locked", op(ask("delete", { "id" => "gone" })));
        Test.assertEqual("locked", op(ask("delete", { "id" => "gone", "mac" => deleteMac("kept") })));
        Test.assertEqual(3, NoteStorage.load().size());

        var reply = deleteOnWatch("gone") as PhoneResponse;
        Test.assertEqual("deleted", op(reply));
        Test.assertEqual("gone", reply["id"]);
        var items = NoteStorage.load();
        Test.assertEqual(2, items.size());
        Test.assertEqual("kept", items[0].id);
        Test.assert(!NoteStorage.hasChunk("gone", 0) && !NoteStorage.hasChunk("gone", 1));
        Test.assert(!NoteStorage.hasPhoneReceipt("gone"));
        Test.assert(NoteStorage.hasChunk("kept", 0));

        // A repeated request finds nothing, which the phone takes as done.
        Test.assertEqual("missing", op(deleteOnWatch("gone")));
        // A recording still being captured stays.
        Test.assertEqual("error", op(deleteOnWatch("live")));
        Test.assertEqual(2, NoteStorage.load().size());
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function storedPairingRequiresFullKeys(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        var keys = vectorKeys();
        Application.Storage.setValue(PhoneCrypto.STORE, [keys.id, keys.encryptionKey, keys.authenticationKey]);
        var loaded = PhoneCrypto.keys();
        Test.assert(loaded != null);
        if (loaded != null) {
            Test.assertEqual(keys.id, loaded.id);
            Test.assert(keys.encryptionKey.equals(loaded.encryptionKey));
            Test.assert(keys.authenticationKey.equals(loaded.authenticationKey));
        }
        Application.Storage.setValue(PhoneCrypto.STORE, [keys.id, [1]b, keys.authenticationKey]);
        Test.assert(PhoneCrypto.keys() == null);
        Application.Storage.setValue(PhoneCrypto.STORE, [keys.id, keys.encryptionKey, [1]b]);
        Test.assert(PhoneCrypto.keys() == null);
        return true;
    } finally {
        Application.Storage.clearValues();
    }
}

(:test)
function phoneRefusesPlainTransfers(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        Application.Storage.setValue(NoteStorage.CATALOGUE_KEY, [storeNote("n", 100, NOTE_SAVED)]);
        // Without a pairing nothing leaves the watch.
        Test.assertEqual("locked", op(read("n", 0)));
        Test.assertEqual("locked", op(save("n", 100)));
        pairPhone();
        Test.assertEqual("locked", op(ask("read", { "id" => "n", "offset" => 0 })));
        Test.assertEqual(
            "locked",
            op(ask("read", { "id" => "n", "offset" => 0, "binary" => true }))
        );
        Test.assertEqual("locked", op(ask("saved", { "id" => "n", "bytes" => 100 })));
        Test.assertEqual(
            "locked",
            op(ask("saved", { "id" => "n", "bytes" => 100, "mac" => base64(filled(32, 0)) }))
        );
        Test.assert(!NoteStorage.hasPhoneReceipt("n"));
        var block = read("n", 0) as PhoneResponse;
        var audio = NoteStorage.readChunk("n", 0);
        Test.assert(!(block["data"] as Lang.ByteArray).slice(16, 116).equals(audio));
        Test.assertEqual(100, checkBlock(block, 0, 100));
        Test.assertEqual("confirmed", op(save("n", 100)));
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}

(:test)
function phonePairsInTheForeground(logger as Test.Logger) as Lang.Boolean {
    Application.Storage.clearValues();
    try {
        Test.assertEqual("pair-unavailable", op(ask("pair-start", {})));
        var pairing = new PhonePairing();
        var request = { "v" => 1, "rid" => "r", "op" => "pair-start" };
        var commit = PhoneSync.reply(request, pairing) as PhoneResponse;
        Test.assertEqual("pair-commit", commit["op"]);

        // Play the phone with a second key pair.
        var phone = new Cryptography.KeyPair({
            :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1
        });
        var phoneKey = phone.getPublicKey().getBytes();
        if (phoneKey == null) {
            return false;
        }
        request = { "v" => 1, "rid" => "r", "op" => "pair-key", "key" => base64(phoneKey) };
        var answer = PhoneSync.reply(request, pairing) as PhoneResponse;
        Test.assertEqual("pair-key", answer["op"]);
        var watchKey = answer["key"] as Lang.ByteArray;
        Test.assert(PhoneCrypto.sha256(watchKey).equals(commit["commit"]));
        Test.assert(pairing.waiting());
        var ping = PhoneSync.reply({ "v" => 1, "rid" => "r", "op" => "ping" }, pairing);
        Test.assertEqual(true, ping == null ? null : ping["pairing"]);

        var agreement = new Cryptography.KeyAgreement({
            :protocol => Cryptography.KEY_AGREEMENT_ECDH,
            :privateKey => phone.getPrivateKey()
        });
        agreement.addKey(
            Cryptography.createPublicKey(
                Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 as Cryptography.HashAlgorithm,
                watchKey
            )
        );
        var derived = PhoneCrypto.derive(agreement.generateSecret(), phoneKey, watchKey);
        Test.assert(PhoneCrypto.watchTag(derived.keys).equals(answer["tag"]));
        Test.assertEqual(derived.code, pairing.code());

        // A stale answer does not store anything; the matching one does.
        Test.assert(!pairing.finish(true, pairing.attempt - 1));
        Test.assert(PhoneCrypto.keys() == null);
        Test.assert(pairing.finish(true, pairing.attempt));
        var storedKeys = PhoneCrypto.keys();
        Test.assertEqual(derived.keys.id, storedKeys == null ? null : storedKeys.id);
        Test.assert(!pairing.waiting());
        logger.debug("pairing code " + derived.code);
    } finally {
        Application.Storage.clearValues();
    }
    return true;
}
