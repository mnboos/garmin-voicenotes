import Toybox.Application;
import Toybox.Lang;

(:background)
enum ToggleSetting {
    SETTING_AUTO_UPLOAD = "autoUpload",
    SETTING_PHONE_SYNC = "phoneSync",
    SETTING_BACKGROUND_PHONE_SYNC = "backgroundPhoneSync",
    SETTING_AUTO_RECORD = "autoRecord",
    SETTING_AUTO_SAVE = "autoSave",
    SETTING_VIBRATE_ON_RECORD = "vibrateOnRecord",
    SETTING_VIBRATE_ON_STOP = "vibrateOnStop",
    SETTING_SOUND_ON_START = "soundOnStart",
    SETTING_SOUND_ON_STOP = "soundOnStop",
    SETTING_WARN_BEFORE_END = "warnBeforeEnd"
}

(:background)
module Settings {
    const MAX_SECONDS = "maxSeconds";
    const SERVER_URL = "serverUrl";
    const SERVER_TOKEN = "serverToken";
    const AFTER_SYNC = "afterSync";
    // Values for AFTER_SYNC: keep synced notes, or delete them after this many days.
    const KEEP_AFTER_SYNC = -1;
    const AFTER_SYNC_CHOICES = [KEEP_AFTER_SYNC, 0, 30];

    function readToggle(key as ToggleSetting) as Lang.Boolean {
        var value = Application.Properties.getValue(key);
        if (value instanceof Lang.Boolean) {
            return value;
        }
        return (
            key.equals(SETTING_PHONE_SYNC) ||
            key.equals(SETTING_AUTO_SAVE) ||
            key.equals(SETTING_WARN_BEFORE_END)
        );
    }

    function setToggle(key as ToggleSetting, enabled as Lang.Boolean) as Void {
        Application.Properties.setValue(key, enabled);
    }

    function autoUpload() as Lang.Boolean {
        return readToggle(SETTING_AUTO_UPLOAD);
    }

    function phoneSync() as Lang.Boolean {
        return readToggle(SETTING_PHONE_SYNC);
    }

    function backgroundPhoneSync() as Lang.Boolean {
        return readToggle(SETTING_BACKGROUND_PHONE_SYNC);
    }

    function maxSeconds() as Lang.Number {
        var value = Application.Properties.getValue(MAX_SECONDS);
        return value instanceof Lang.Number && value > 0 ? value : 0;
    }

    function setMaxSeconds(seconds as Lang.Number) as Void {
        Application.Properties.setValue(MAX_SECONDS, seconds);
    }

    function afterSync() as Lang.Number {
        var value = Application.Properties.getValue(AFTER_SYNC);
        return value instanceof Lang.Number && value >= 0 ? value : KEEP_AFTER_SYNC;
    }

    function setAfterSync(days as Lang.Number) as Void {
        Application.Properties.setValue(AFTER_SYNC, days);
    }

    function serverUrl(slot as Lang.Number) as Lang.String? {
        return serverProperty(SERVER_URL, slot);
    }

    function serverToken(slot as Lang.Number) as Lang.String? {
        return serverProperty(SERVER_TOKEN, slot);
    }

    function serverProperty(key as Lang.String, slot as Lang.Number) as Lang.String? {
        var suffix = slot == 0 ? "" : (slot + 1).toString();
        var value = Application.Properties.getValue(key + suffix);
        return value instanceof Lang.String ? value : null;
    }
}
