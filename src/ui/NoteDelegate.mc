import Toybox.Lang;
import Toybox.WatchUi;

class NoteDelegate extends WatchUi.BehaviorDelegate {
    var app as VoicenotesApp;
    var note as Note;
    var list as WatchUi.Menu2;
    function initialize(owner as VoicenotesApp, selected as Note, menu as WatchUi.Menu2) {
        BehaviorDelegate.initialize();
        app = owner;
        note = selected;
        list = menu;
    }
    function togglePlay() as Void {
        if (app.player != null) {
            app.stopPlayback();
        } else if (!app.upload.busy) {
            app.upload.message = "";
            app.play(note);
        }
        WatchUi.requestUpdate();
    }
    function onSelect() as Lang.Boolean {
        togglePlay();
        return true;
    }
    function onTap(event as WatchUi.ClickEvent) as Lang.Boolean {
        togglePlay();
        return true;
    }
    function onSwipe(event as WatchUi.SwipeEvent) as Lang.Boolean {
        if (event.getDirection() == WatchUi.SWIPE_LEFT) {
            app.confirmDelete(note, list, 2);
            return true;
        }
        return false;
    }
    function onMenu() as Lang.Boolean {
        showActions();
        return true;
    }
    function onNextPage() as Lang.Boolean {
        showActions();
        return true;
    }
    function onBack() as Lang.Boolean {
        if (app.player != null) {
            app.stopPlayback();
        }
        return false;
    }
    function showActions() as Void {
        if (app.recorder.active) {
            return;
        }
        var menu = new WatchUi.Menu2({ :title => "Note" });
        menu.addItem(
            new WatchUi.MenuItem(
                app.player != null ? "Stop" : "Play",
                null,
                MENU_PLAY_OR_STOP,
                null
            )
        );
        menu.addItem(new WatchUi.MenuItem("Resync", "Send to all targets", MENU_RESYNC, null));
        menu.addItem(new WatchUi.MenuItem("Delete", "Remove from watch", MENU_DELETE, null));
        WatchUi.pushView(menu, new ActionsDelegate(app, note, list), WatchUi.SLIDE_UP);
    }
}
