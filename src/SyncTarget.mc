import Toybox.Lang;

(:background)
class SyncTarget {
    var url as Lang.String;
    var token as Lang.String;

    function initialize(url as Lang.String, token as Lang.String) {
        self.url = url;
        self.token = token;
    }
}
