import Toybox.WatchUi;

// Sync choices opened from Saved notes. Both return to the home screen to show progress.
class SyncDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    function initialize(owner as VoicenotesApp) {
        Menu2InputDelegate.initialize();
        app = owner;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == MENU_SYNC_NOW && app has :syncNow) {
            app.syncNow();
            returnHome();
            return;
        }
        if (id == MENU_DIRECT_SYNC && app has :startDirectSync) {
            returnHome();
            app.startDirectSync();
        }
    }
    function returnHome() as Void {
        app.browsingNotes = false;
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
