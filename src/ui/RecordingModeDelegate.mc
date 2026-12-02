import Toybox.Audio;
import Toybox.WatchUi;

class RecordingModeDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var parent as WatchUi.MenuItem;

    function initialize(owner as VoicenotesApp, item as WatchUi.MenuItem) {
        Menu2InputDelegate.initialize();
        app = owner;
        parent = item;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var mode = item.getId() == Audio.CHANNEL_STEREO ? Audio.CHANNEL_STEREO : Audio.CHANNEL_MONO;
        Settings.setRecordingMode(mode);
        parent.setSubLabel(app.recordingModeLabel(mode));
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
