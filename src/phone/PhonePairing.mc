import Toybox.Cryptography;
import Toybox.Lang;

// One pairing with the phone, kept in memory while the app is open.
// 1. "pair-start": commit to a fresh key by sending its SHA-256.
// 2. "pair-key": take the phone's key, reveal ours, and show the code to compare.
// 3. The person accepts the code on both devices; only then are the keys stored.
(:background, :companion)
class PhonePairing {
    var pair as Cryptography.KeyPair? = null;
    var own as Lang.ByteArray? = null;
    var candidate as PairingCandidate? = null;
    var attempt as Lang.Number = 0;

    function initialize() {}

    function start() as Lang.ByteArray {
        var keyPair = new Cryptography.KeyPair({
            :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1
        });
        var publicKey = keyPair.getPublicKey().getBytes();
        if (publicKey == null) {
            throw new Lang.InvalidValueException("Missing public key");
        }
        pair = keyPair;
        own = publicKey;
        candidate = null;
        attempt++;
        return PhoneCrypto.sha256(publicKey);
    }

    function receive(phoneKey as Lang.String?) as PhoneResponse {
        var key = PhoneCrypto.fromBase64(phoneKey);
        if (pair == null || own == null || key == null || key.size() != PhoneCrypto.KEY_BYTES) {
            return { PHONE_FIELD_OPERATION => PHONE_ERROR };
        }
        var agreement = new Cryptography.KeyAgreement({
            :protocol => Cryptography.KEY_AGREEMENT_ECDH,
            :privateKey => pair.getPrivateKey()
        });
        // The parameter is declared as a HashAlgorithm but takes a KEY_PAIR_* value.
        agreement.addKey(
            Cryptography.createPublicKey(
                Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 as Cryptography.HashAlgorithm,
                key
            )
        );
        var derived = PhoneCrypto.derive(agreement.generateSecret(), key, own);
        candidate = derived;
        pair = null;
        attempt++;
        return {
            PHONE_FIELD_OPERATION => PHONE_PAIR_KEY_REPLY,
            PHONE_FIELD_KEY => own,
            PHONE_FIELD_PAIRING_PROOF => PhoneCrypto.watchTag(derived.keys)
        };
    }

    function waiting() as Lang.Boolean {
        return candidate != null;
    }

    function cancel() as Void {
        pair = null;
        own = null;
        candidate = null;
        attempt++;
    }

    function code() as Lang.String? {
        return candidate == null ? null : candidate.code;
    }

    // An answer counts only for the code it was given for.
    function finish(accepted as Lang.Boolean, shown as Lang.Number) as Lang.Boolean {
        if (shown != attempt || candidate == null) {
            return false;
        }
        if (accepted) {
            PhoneCrypto.storeKeys(candidate.keys);
        }
        candidate = null;
        return accepted;
    }
}
