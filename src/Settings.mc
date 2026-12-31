import Toybox.Application;
import Toybox.Lang;

(:background)
enum ToggleSetting {
    SETTING_AUTO_UPLOAD = "autoUpload",
    SETTING_PHONE_SYNC = "phoneSync",
    SETTING_BACKGROUND_PHONE_SYNC = "backgroundPhoneSync",
    SETTING_AUTO_RECORD = "autoRecord",
    SETTING_AUTO_SAVE = "autoSave",
    SETTING_NOISE_FILTER = "noiseFilter",
    SETTING_VIBRATE_ON_RECORD = "vibrateOnRecord",
    SETTING_VIBRATE_ON_STOP = "vibrateOnStop",
    SETTING_SOUND_ON_START = "soundOnStart",
    SETTING_SOUND_ON_STOP = "soundOnStop",
    SETTING_WARN_BEFORE_END = "warnBeforeEnd",
    SETTING_KAROO_REMOTE = "karooRemote"
}

(:background)
module Settings {
    const MAX_SECONDS = "maxSeconds";
    const SERVER_URL = "serverUrl";
    const SERVER_TOKEN = "serverToken";
    const RETENTION_DAYS = "retentionDays";
    const RECORD_BUTTON = "recordButton";
    const RECORD_BUTTON_TOP_RIGHT = 0;
    const RECORD_BUTTON_BOTTOM_LEFT = 1;
    const RECORD_BUTTON_AUTO = 2;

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

    function retentionDays() as Lang.Number {
        var value = Application.Properties.getValue(RETENTION_DAYS);
        return value instanceof Lang.Number ? value : -1;
    }

    function setRetentionDays(days as Lang.Number) as Void {
        Application.Properties.setValue(RETENTION_DAYS, days);
    }

    function recordButton() as Lang.Number {
        var value = Application.Properties.getValue(RECORD_BUTTON);
        if (
            value instanceof Lang.Number &&
            (value == RECORD_BUTTON_BOTTOM_LEFT || value == RECORD_BUTTON_AUTO)
        ) {
            return value;
        }
        return RECORD_BUTTON_TOP_RIGHT;
    }

    function setRecordButton(position as Lang.Number) as Void {
        Application.Properties.setValue(RECORD_BUTTON, position);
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
