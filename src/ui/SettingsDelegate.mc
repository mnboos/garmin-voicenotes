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
        if (key == MENU_RECORD_BUTTON) {
            var position =
                Settings.recordButton() == Settings.RECORD_BUTTON_BOTTOM_LEFT
                    ? Settings.RECORD_BUTTON_TOP_RIGHT
                    : Settings.RECORD_BUTTON_BOTTOM_LEFT;
            Settings.setRecordButton(position);
            item.setSubLabel(RecordButton.label(position));
            WatchUi.requestUpdate();
            return;
        }
        var setting = toggleForId(key);
        if (item instanceof WatchUi.ToggleMenuItem && setting != null) {
            Settings.setToggle(setting, item.isEnabled());
            if (SETTING_PHONE_SYNC.equals(setting) && app has :phoneSyncChanged) {
                app.phoneSyncChanged();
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
                return id as ToggleSetting;
        }
        return null;
    }
}
