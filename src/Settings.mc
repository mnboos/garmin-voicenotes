import Toybox.Application;
import Toybox.Lang;

(:background)
module Settings {
    const AUTO_UPLOAD = "autoUpload";
    const PHONE_SYNC = "phoneSync";
    const BACKGROUND_PHONE_SYNC = "backgroundPhoneSync";
    const AUTO_RECORD = "autoRecord";
    const AUTO_SAVE = "autoSave";
    const VIBRATE_ON_RECORD = "vibrateOnRecord";
    const VIBRATE_ON_STOP = "vibrateOnStop";
    const SOUND_ON_START = "soundOnStart";
    const SOUND_ON_STOP = "soundOnStop";
    const MAX_SECONDS = "maxSeconds";
    const WARN_BEFORE_END = "warnBeforeEnd";
    const SERVER_URL = "serverUrl";
    const SERVER_TOKEN = "serverToken";

    function readToggle(key as Lang.String) as Lang.Boolean {
        var value = Application.Properties.getValue(key);
        if (value instanceof Lang.Boolean) {
            return value;
        }
        return key.equals(PHONE_SYNC) || key.equals(AUTO_SAVE) || key.equals(WARN_BEFORE_END);
    }

    function setToggle(key as Lang.String, enabled as Lang.Boolean) as Void {
        Application.Properties.setValue(key, enabled);
    }

    function autoUpload() as Lang.Boolean {
        return readToggle(AUTO_UPLOAD);
    }

    function phoneSync() as Lang.Boolean {
        return readToggle(PHONE_SYNC);
    }

    function backgroundPhoneSync() as Lang.Boolean {
        return readToggle(BACKGROUND_PHONE_SYNC);
    }

    function maxSeconds() as Lang.Number {
        var value = Application.Properties.getValue(MAX_SECONDS);
        return value instanceof Lang.Number && value > 0 ? value : 0;
    }

    function setMaxSeconds(seconds as Lang.Number) as Void {
        Application.Properties.setValue(MAX_SECONDS, seconds);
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
