import Toybox.WatchUi;

class NotesDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var list as WatchUi.Menu2;
    function initialize(owner as VoicenotesApp, menu as WatchUi.Menu2) {
        Menu2InputDelegate.initialize();
        app = owner;
        list = menu;
    }
    function onBack() as Void {
        app.browsingNotes = false;
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == MENU_DIRECT_SYNC && app has :startDirectSync) {
            app.browsingNotes = false;
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            app.startDirectSync();
            return;
        }
        if (id == MENU_SYNC_NOW && app has :syncNow) {
            app.syncNow();
            app.browsingNotes = false;
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            return;
        }
        if (id == MENU_SAVE_SAMPLE && app has :saveDemoNote) {
            app.saveDemoNote();
            app.browsingNotes = false;
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            return;
        }
        if (id == MENU_SETTINGS) {
            app.showSettings();
            return;
        }
        for (var i = 0; i < app.notes.items.size(); i++) {
            var note = app.notes.items[i];
            if (note.id.equals(id)) {
                WatchUi.pushView(
                    new NoteView(app, note),
                    new NoteDelegate(app, note, list),
                    WatchUi.SLIDE_LEFT
                );
                return;
            }
        }
    }
}
