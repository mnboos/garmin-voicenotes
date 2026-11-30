import Toybox.Lang;

(:background)
class SyncProgress {
    var url as Lang.String;
    var cursor as Lang.Number;
    var manual as Lang.Boolean;
    var revision as Lang.Number;

    function initialize(
        url as Lang.String,
        cursor as Lang.Number,
        manual as Lang.Boolean,
        revision as Lang.Number
    ) {
        self.url = url;
        self.cursor = cursor;
        self.manual = manual;
        self.revision = revision;
    }

    function toArray() as [Lang.String, Lang.Number, Lang.Boolean, Lang.Number] {
        return [url, cursor, manual, revision];
    }
}
