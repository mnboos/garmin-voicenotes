import Toybox.Lang;
import Toybox.WatchUi;

class AfterSyncDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var parent as WatchUi.MenuItem;
    function initialize(owner as VoicenotesApp, item as WatchUi.MenuItem) {
        Menu2InputDelegate.initialize();
        app = owner;
        parent = item;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var days = item.getId();
        if (!(days instanceof Lang.Number)) {
            return;
        }
        Settings.setAfterSync(days);
        parent.setSubLabel(app.afterSyncLabel(days));
        // Apply the new choice on the next tick.
        app.cleanupAt = null;
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
