import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.StringUtil;

// End-to-end encryption between the watch and the Android inbox. Garmin Connect only relays
// ciphertext. The companion's src/sync/WatchCrypto.kt describes the protocol; both sides must
// produce the same bytes, and tests/phone/PhoneSyncTest.mc checks a vector the phone shares.
(:background, :companion)
module PhoneCrypto {
    const STORE = "e2e:pairing";
    const LABEL = "voicenotes-e2e-1";
    const KEY_BYTES = 64;
    const SYMMETRIC_KEY_BYTES = 32;

    // Keep the stored [pairing ID, AES-256 key, HMAC key] format.
    function keys() as PhoneKeys? {
        var stored = Application.Storage.getValue(STORE);
        if (stored instanceof Lang.Array && stored.size() == 3) {
            var id = stored[0];
            var encryption = stored[1];
            var authentication = stored[2];
            if (
                id instanceof Lang.String &&
                encryption instanceof Lang.ByteArray &&
                authentication instanceof Lang.ByteArray &&
                encryption.size() == SYMMETRIC_KEY_BYTES &&
                authentication.size() == SYMMETRIC_KEY_BYTES
            ) {
                return new PhoneKeys(id, encryption, authentication);
            }
        }
        return null;
    }

    function storeKeys(keys as PhoneKeys) as Void {
        Application.Storage.setValue(STORE, [keys.id, keys.encryptionKey, keys.authenticationKey]);
    }

    function text(value as Lang.String) as Lang.ByteArray {
        var bytes = StringUtil.convertEncodedString(value, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        });
        if (!(bytes instanceof Lang.ByteArray)) {
            throw new Lang.InvalidValueException("Could not encode text");
        }
        return bytes;
    }

    function fromBase64(value as Lang.String?) as Lang.ByteArray? {
        if (value == null) {
            return null;
        }
        try {
            var bytes = StringUtil.convertEncodedString(value, {
                :fromRepresentation => StringUtil.REPRESENTATION_STRING_BASE64,
                :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
            });
            return bytes instanceof Lang.ByteArray ? bytes : null;
        } catch (e) {
            Log.warn("Decode base64 phone data", e);
            return null;
        }
    }

    function hmac(key as Lang.ByteArray, parts as Lang.Array<Lang.ByteArray>) as Lang.ByteArray {
        var mac = new Cryptography.HashBasedMessageAuthenticationCode({
            :algorithm => Cryptography.HASH_SHA256,
            :key => key
        });
        for (var i = 0; i < parts.size(); i++) {
            mac.update(parts[i]);
        }
        return mac.digest();
    }

    function sha256(data as Lang.ByteArray) as Lang.ByteArray {
        var hash = new Cryptography.Hash({ :algorithm => Cryptography.HASH_SHA256 });
        hash.update(data);
        return hash.digest();
    }

    // The same steps as WatchCrypto.derive on the phone.
    function derive(
        secret as Lang.ByteArray,
        phoneKey as Lang.ByteArray,
        watchKey as Lang.ByteArray
    ) as PairingCandidate {
        var root = hmac(secret, [text(LABEL), phoneKey, watchKey]);
        var id = StringUtil.convertEncodedString(hmac(root, [text("id")]).slice(0, 8), {
            :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_HEX
        });
        var c = hmac(root, [text("code")]);
        var number = ((c[0] & 0x7f) << 24) | (c[1] << 16) | (c[2] << 8) | c[3];
        if (!(id instanceof Lang.String)) {
            throw new Lang.InvalidValueException("Invalid pairing ID");
        }
        var keys = new PhoneKeys(id, hmac(root, [text("enc")]), hmac(root, [text("mac")]));
        return new PairingCandidate(keys, (number % 1000000).format("%06d"));
    }

    function watchTag(keys as PhoneKeys) as Lang.ByteArray {
        return hmac(keys.authenticationKey, [text("pair-watch")]);
    }

    // AES-256-CBC with a random IV and PKCS#7 padding, then HMAC-SHA256 over the note, its size,
    // the offset, and IV plus ciphertext.
    function seal(
        keys as PhoneKeys,
        id as Lang.String,
        size as Lang.Number,
        offset as Lang.Number,
        audio as Lang.ByteArray
    ) as SealedBlock {
        var iv = Cryptography.randomBytes(16);
        // Cipher does not pad by itself.
        var padded = audio.slice(0, null);
        var pad = 16 - (audio.size() % 16);
        for (var i = 0; i < pad; i++) {
            padded.add(pad);
        }
        var cipher = new Cryptography.Cipher({
            :algorithm => Cryptography.CIPHER_AES256,
            :mode => Cryptography.MODE_CBC,
            :key => keys.encryptionKey,
            :iv => iv
        });
        var sealed = iv.slice(0, null);
        sealed.addAll(cipher.encrypt(padded));
        var header = text("block\n" + id + "\n" + size + "\n" + offset + "\n");
        return new SealedBlock(sealed, hmac(keys.authenticationKey, [header, sealed]));
    }

    // Only the paired phone may mark a note as delivered.
    function savedBy(
        keys as PhoneKeys,
        id as Lang.String?,
        bytes as Lang.Number?,
        mac as Lang.String?
    ) as Lang.Boolean {
        var received = fromBase64(mac);
        if (received == null || id == null || bytes == null) {
            return false;
        }
        var expected = hmac(keys.authenticationKey, [text("saved\n" + id + "\n" + bytes + "\n")]);
        return received.equals(expected);
    }

    // Proves that the paired phone asks the watch to delete note id.
    function deletedBy(keys as PhoneKeys, id as Lang.String?, mac as Lang.String?) as Lang.Boolean {
        var received = fromBase64(mac);
        if (received == null || id == null) {
            return false;
        }
        return received.equals(hmac(keys.authenticationKey, [text("delete\n" + id + "\n")]));
    }
}
