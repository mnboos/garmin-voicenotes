import Toybox.WatchUi;

class ActionsDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var note as Note;
    var list as WatchUi.Menu2;
    function initialize(owner as VoicenotesApp, selected as Note, menu as WatchUi.Menu2) {
        Menu2InputDelegate.initialize();
        app = owner;
        note = selected;
        list = menu;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == MENU_DELETE) {
            app.confirmDelete(note, list, 3);
            return;
        }
        if (id == MENU_PLAY_OR_STOP) {
            if (app.player != null) {
                app.stopPlayback();
            } else if (!app.upload.busy) {
                app.play(note);
            }
        }
        if (id == MENU_RESYNC && !app.upload.busy && app.player == null) {
            try {
                app.upload.resync(note);
            } catch (e) {
                Log.warn("Queue recording sync", e);
                app.upload.message = "Could not queue sync";
            }
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
