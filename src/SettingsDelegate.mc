import Toybox.Lang;
import Toybox.WatchUi;

class SettingsDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    function initialize(owner as VoicenotesApp) {
        Menu2InputDelegate.initialize();
        app = owner;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var key = item.getId();
        if (Settings.MAX_SECONDS.equals(key)) {
            app.showLengths(item);
            return;
        }
        if (item instanceof WatchUi.ToggleMenuItem && key instanceof Lang.String) {
            Settings.setToggle(key, item.isEnabled());
            if (Settings.PHONE_SYNC.equals(key) && app has :phoneSyncChanged) {
                app.phoneSyncChanged();
            }
        }
    }
}
