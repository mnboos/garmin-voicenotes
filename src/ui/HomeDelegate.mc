import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

class HomeDelegate extends WatchUi.BehaviorDelegate {
    var app as VoicenotesApp;
    var heldRecordKey as WatchUi.Key? = null;
    var handledRecordKey as WatchUi.Key? = null;
    function initialize(owner as VoicenotesApp) {
        BehaviorDelegate.initialize();
        app = owner;
    }
    function onSelect() as Lang.Boolean {
        if (RecordButton.bottomLeft()) {
            app.showNotes();
            return true;
        }
        return false;
    }
    function onNextPage() as Lang.Boolean {
        if (RecordButton.bottomLeft()) {
            return false;
        }
        app.showNotes();
        return true;
    }
    function isRecordKey(key as WatchUi.Key) as Lang.Boolean {
        return RecordButton.bottomLeft()
            ? key == WatchUi.KEY_DOWN
            : key == WatchUi.KEY_ENTER || (WatchUi has :KEY_START && key == WatchUi.KEY_START);
    }
    function onKeyPressed(event as WatchUi.KeyEvent) as Lang.Boolean {
        var key = event.getKey();
        if (!isRecordKey(key)) {
            return false;
        }
        if (heldRecordKey != key) {
            heldRecordKey = key;
            handledRecordKey = key;
            recordAction();
        }
        return true;
    }
    function onKeyReleased(event as WatchUi.KeyEvent) as Lang.Boolean {
        var key = event.getKey();
        if (heldRecordKey == key) {
            heldRecordKey = null;
            return true;
        }
        return handledRecordKey == key;
    }
    function onKey(event as WatchUi.KeyEvent) as Lang.Boolean {
        var key = event.getKey();
        if (handledRecordKey == key) {
            handledRecordKey = null;
            return true;
        }
        if (heldRecordKey == key) {
            return true;
        }
        if (event.getType() == WatchUi.PRESS_TYPE_ACTION && isRecordKey(key)) {
            recordAction();
            return true;
        }
        return false;
    }
    function onSwipe(event as WatchUi.SwipeEvent) as Lang.Boolean {
        if (event.getDirection() == WatchUi.SWIPE_UP && RecordButton.bottomLeft()) {
            app.showNotes();
            return true;
        }
        return false;
    }
    function recordAction() as Void {
        if (app has :saveDemoNote) {
            app.saveDemoNote();
        } else {
            app.toggle();
        }
    }
    function onMenu() as Lang.Boolean {
        app.showSettings();
        return true;
    }
    function onTap(event as WatchUi.ClickEvent) as Lang.Boolean {
        var point = event.getCoordinates();
        var height = System.getDeviceSettings().screenHeight;
        if (app.recorder.awaitingDecision) {
            if (point[1] >= height * 0.45 && point[1] < height * 0.62) {
                app.toggle();
            } else if (point[1] >= height * 0.63 && point[1] < height * 0.81) {
                app.recorder.resolveDraft(false);
            }
        } else if (point[1] > height * 0.72) {
            app.showNotes();
        } else {
            recordAction();
        }
        return true;
    }
    function onBack() as Lang.Boolean {
        if (app.recorder.awaitingDecision) {
            app.recorder.resolveDraft(false);
            return true;
        }
        if (app.recorder.active) {
            app.recorder.stop();
            return true;
        }
        if (app.player != null) {
            app.stopPlayback();
            return true;
        }
        return false;
    }
}
