import Toybox.Lang;
import Toybox.WatchUi;

class LengthDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var parent as WatchUi.MenuItem;
    function initialize(owner as VoicenotesApp, item as WatchUi.MenuItem) {
        Menu2InputDelegate.initialize();
        app = owner;
        parent = item;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var seconds = item.getId();
        if (!(seconds instanceof Lang.Number)) {
            return;
        }
        Settings.setMaxSeconds(seconds);
        parent.setSubLabel(app.lengthLabel(seconds));
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
