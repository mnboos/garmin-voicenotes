import Toybox.Lang;
import Toybox.WatchUi;

class DeleteDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var note as Note;
    var list as WatchUi.Menu2;
    var depth as Lang.Number;
    function initialize(
        owner as VoicenotesApp,
        selected as Note,
        menu as WatchUi.Menu2,
        count as Lang.Number
    ) {
        Menu2InputDelegate.initialize();
        app = owner;
        note = selected;
        list = menu;
        depth = count;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        if (item.getId() != MENU_CONFIRM_DELETE || !app.isIdle()) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            return;
        }
        app.phoneMessage = "";
        try {
            app.notes.remove(note);
            app.upload.message = "";
            app.recorder.message = "Deleted";
            var index = list.findItemById(note.id);
            if (index >= 0) {
                list.deleteItem(index);
            }
        } catch (e) {
            Log.warn("Delete recording", e);
            app.recorder.message = "Delete failed";
        }
        for (var i = 0; i < depth; i++) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
    }
}
