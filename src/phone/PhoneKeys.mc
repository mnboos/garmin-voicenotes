import Toybox.Lang;

(:background, :companion)
class PhoneKeys {
    var id as Lang.String;
    var encryptionKey as Lang.ByteArray;
    var authenticationKey as Lang.ByteArray;

    function initialize(
        id as Lang.String,
        encryptionKey as Lang.ByteArray,
        authenticationKey as Lang.ByteArray
    ) {
        self.id = id;
        self.encryptionKey = encryptionKey;
        self.authenticationKey = authenticationKey;
    }
}
