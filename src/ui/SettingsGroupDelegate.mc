import Toybox.WatchUi;

class SettingsGroupDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    function initialize(owner as VoicenotesApp) {
        Menu2InputDelegate.initialize();
        app = owner;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == MENU_GROUP_RECORDING) {
            app.showRecordingSettings();
        } else if (id == MENU_GROUP_ALERTS) {
            app.showAlertSettings();
        } else if (id == MENU_GROUP_SYNC) {
            app.showSyncSettings();
        }
    }
}
