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

    // [pairing ID, AES-256 key, HMAC key] once a phone is paired.
    function keys() as Lang.Array? {
        var stored = Application.Storage.getValue(STORE);
        if (stored instanceof Lang.Array && stored.size() == 3) {
            return stored;
        }
        return null;
    }

    function text(value as Lang.String) as Lang.ByteArray {
        return (
            StringUtil.convertEncodedString(value, {
                :fromRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT,
                :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
            }) as Lang.ByteArray
        );
    }

    function fromBase64(value) as Lang.ByteArray? {
        if (!(value instanceof Lang.String)) {
            return null;
        }
        try {
            return (
                StringUtil.convertEncodedString(value, {
                    :fromRepresentation => StringUtil.REPRESENTATION_STRING_BASE64,
                    :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
                }) as Lang.ByteArray
            );
        } catch (e) {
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

    // The same steps as WatchCrypto.derive on the phone. Returns [keys, six-digit code].
    function derive(
        secret as Lang.ByteArray,
        phoneKey as Lang.ByteArray,
        watchKey as Lang.ByteArray
    ) as Lang.Array {
        var root = hmac(secret, [text(LABEL), phoneKey, watchKey]);
        var id = StringUtil.convertEncodedString(hmac(root, [text("id")]).slice(0, 8), {
            :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_HEX
        });
        var c = hmac(root, [text("code")]);
        var number = ((c[0] & 0x7f) << 24) | (c[1] << 16) | (c[2] << 8) | c[3];
        var keys = [id, hmac(root, [text("enc")]), hmac(root, [text("mac")])];
        return [keys, (number % 1000000).format("%06d")];
    }

    function watchTag(keys as Lang.Array) as Lang.ByteArray {
        return hmac(keys[2] as Lang.ByteArray, [text("pair-watch")]);
    }

    // AES-256-CBC with a random IV and PKCS#7 padding, then HMAC-SHA256 over the note, its size,
    // the offset, and IV plus ciphertext. Returns [IV and ciphertext, MAC].
    function seal(
        keys as Lang.Array,
        id as Lang.String,
        size as Lang.Number,
        offset as Lang.Number,
        audio as Lang.ByteArray
    ) as Lang.Array<Lang.ByteArray> {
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
            :key => keys[1] as Lang.ByteArray,
            :iv => iv
        });
        var sealed = iv.slice(0, null);
        sealed.addAll(cipher.encrypt(padded));
        var header = text("block\n" + id + "\n" + size + "\n" + offset + "\n");
        return [sealed, hmac(keys[2] as Lang.ByteArray, [header, sealed])];
    }

    // Only the paired phone may mark a note as delivered.
    function savedBy(keys as Lang.Array, id, bytes, mac) as Lang.Boolean {
        var received = fromBase64(mac);
        if (received == null || !(id instanceof Lang.String) || !(bytes instanceof Lang.Number)) {
            return false;
        }
        var expected = hmac(keys[2] as Lang.ByteArray, [
            text("saved\n" + id + "\n" + bytes + "\n")
        ]);
        return received.equals(expected);
    }
}

// One pairing with the phone, kept in memory while the app is open.
// 1. "pair-start": commit to a fresh key by sending its SHA-256.
// 2. "pair-key": take the phone's key, reveal ours, and show the code to compare.
// 3. The person accepts the code on both devices; only then are the keys stored.
(:background, :companion)
class PhonePairing {
    var pair = null;
    var own = null;
    var candidate = null;
    var attempt = 0;

    function initialize() {}

    function start() as Lang.ByteArray {
        pair = new Cryptography.KeyPair({
            :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1
        });
        own = (pair as Cryptography.KeyPair).getPublicKey().getBytes();
        candidate = null;
        attempt++;
        return PhoneCrypto.sha256(own as Lang.ByteArray);
    }

    function receive(phoneKey) as Lang.Dictionary {
        var key = PhoneCrypto.fromBase64(phoneKey);
        if (pair == null || key == null || key.size() != PhoneCrypto.KEY_BYTES) {
            return { "op" => "error" };
        }
        var agreement = new Cryptography.KeyAgreement({
            :protocol => Cryptography.KEY_AGREEMENT_ECDH,
            :privateKey => (pair as Cryptography.KeyPair).getPrivateKey()
        });
        // The parameter is declared as a HashAlgorithm but takes a KEY_PAIR_* value.
        agreement.addKey(
            Cryptography.createPublicKey(
                Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 as Cryptography.HashAlgorithm,
                key
            )
        );
        candidate = PhoneCrypto.derive(agreement.generateSecret(), key, own as Lang.ByteArray);
        pair = null;
        attempt++;
        return {
            "op" => "pair-key",
            "key" => own,
            "tag" => PhoneCrypto.watchTag((candidate as Lang.Array)[0] as Lang.Array)
        };
    }

    function waiting() as Lang.Boolean {
        return candidate != null;
    }

    function code() as Lang.String? {
        return candidate == null ? null : (candidate as Lang.Array)[1] as Lang.String;
    }

    // An answer counts only for the code it was given for.
    function finish(accepted as Lang.Boolean, shown as Lang.Number) as Lang.Boolean {
        if (shown != attempt || candidate == null) {
            return false;
        }
        if (accepted) {
            Application.Storage.setValue(PhoneCrypto.STORE, (candidate as Lang.Array)[0]);
        }
        candidate = null;
        return accepted;
    }
}
