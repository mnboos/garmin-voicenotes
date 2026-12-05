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
        if (key == MENU_MAX_LENGTH) {
            app.showLengths(item);
            return;
        }
        if (key == MENU_RETENTION) {
            app.showRetention(item);
            return;
        }
        var setting = toggleForId(key);
        if (item instanceof WatchUi.ToggleMenuItem && setting != null) {
            Settings.setToggle(setting, item.isEnabled());
            if (SETTING_PHONE_SYNC.equals(setting) && app has :phoneSyncChanged) {
                app.phoneSyncChanged();
            } else if (SETTING_KAROO_REMOTE.equals(setting)) {
                app.karooRemoteChanged();
            }
        }
    }

    function toggleForId(id as Lang.Object?) as ToggleSetting? {
        if (!(id instanceof Lang.String)) {
            return null;
        }
        switch (id) {
            case SETTING_AUTO_RECORD:
            case SETTING_AUTO_SAVE:
            case SETTING_NOISE_FILTER:
            case SETTING_VIBRATE_ON_RECORD:
            case SETTING_VIBRATE_ON_STOP:
            case SETTING_SOUND_ON_START:
            case SETTING_SOUND_ON_STOP:
            case SETTING_WARN_BEFORE_END:
            case SETTING_PHONE_SYNC:
            case SETTING_KAROO_REMOTE:
                return id as ToggleSetting;
        }
        return null;
    }
}
