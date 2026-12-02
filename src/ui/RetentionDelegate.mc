import Toybox.Lang;
import Toybox.WatchUi;

class RetentionDelegate extends WatchUi.Menu2InputDelegate {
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
        Settings.setRetentionDays(days);
        parent.setSubLabel(app.retentionLabel(days));
        app.cleanupTicks = 0;
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
