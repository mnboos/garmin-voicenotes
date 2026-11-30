import Toybox.Lang;

(:background, :companion)
class SealedBlock {
    var data as Lang.ByteArray;
    var mac as Lang.ByteArray;

    function initialize(data as Lang.ByteArray, mac as Lang.ByteArray) {
        self.data = data;
        self.mac = mac;
    }
}
