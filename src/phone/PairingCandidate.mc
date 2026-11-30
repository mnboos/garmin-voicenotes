import Toybox.Lang;

(:background, :companion)
class PairingCandidate {
    var keys as PhoneKeys;
    var code as Lang.String;

    function initialize(keys as PhoneKeys, code as Lang.String) {
        self.keys = keys;
        self.code = code;
    }
}
