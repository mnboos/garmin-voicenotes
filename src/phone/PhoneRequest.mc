import Toybox.Lang;

(:background, :companion)
class PhoneRequest {
    var operation as PhoneOperation;
    var requestId as Lang.String;
    var id as Lang.String? = null;
    var key as Lang.String? = null;
    var offset as Lang.Number? = null;
    var sealed as Lang.Boolean = false;
    var bytes as Lang.Number? = null;
    var mac as Lang.String? = null;

    function initialize(operation as PhoneOperation, requestId as Lang.String) {
        self.operation = operation;
        self.requestId = requestId;
    }
}
