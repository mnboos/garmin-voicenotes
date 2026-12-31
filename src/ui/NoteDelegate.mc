import Toybox.Lang;
import Toybox.System;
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
    // Taps also trigger onSelect, so START is handled here to keep tap coordinates available.
    function onKey(event as WatchUi.KeyEvent) as Lang.Boolean {
        var key = event.getKey();
        if (key == WatchUi.KEY_ENTER || (WatchUi has :KEY_START && key == WatchUi.KEY_START)) {
            togglePlay();
            return true;
        }
        if (app.player == null) {
            return false;
        }
        if (key == WatchUi.KEY_UP) {
            seek(SeekButtons.STEP_MS);
            return true;
        }
        if (key == WatchUi.KEY_DOWN) {
            seek(-SeekButtons.STEP_MS);
            return true;
        }
        return false;
    }
    function seek(deltaMs as Lang.Number) as Void {
        app.seekBy(deltaMs);
        WatchUi.requestUpdate();
    }
    function onTap(event as WatchUi.ClickEvent) as Lang.Boolean {
        if (app.player != null) {
            var point = event.getCoordinates();
            var settings = System.getDeviceSettings();
            var delta = SeekButtons.deltaAt(
                point[0].toFloat() / settings.screenWidth,
                point[1].toFloat() / settings.screenHeight,
                SeekButtons.besideKeys()
            );
            if (delta != 0) {
                seek(delta);
                return true;
            }
        }
        togglePlay();
        return true;
    }
    function onSwipe(event as WatchUi.SwipeEvent) as Lang.Boolean {
        if (event.getDirection() == WatchUi.SWIPE_LEFT) {
            app.confirmDelete(note, list, 2);
            return true;
        }
        if (event.getDirection() == WatchUi.SWIPE_UP && app.player != null) {
            showActions();
            return true;
        }
        return false;
    }
    function onMenu() as Lang.Boolean {
        showActions();
        return true;
    }
    function onNextPage() as Lang.Boolean {
        if (app.player != null) {
            // Let onKey and onSwipe tell DOWN from a swipe.
            return false;
        }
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
