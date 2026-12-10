import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

class HomeDelegate extends WatchUi.BehaviorDelegate {
    var app as VoicenotesApp;
    function initialize(owner as VoicenotesApp) {
        BehaviorDelegate.initialize();
        app = owner;
    }
    // With the record button on the lower left, START and DOWN swap roles.
    // The swap lives in the behaviors because START reaches onSelect on the
    // watch even when onKey is overridden.
    function onSelect() as Lang.Boolean {
        if (RecordButton.bottomLeft()) {
            app.showNotes();
        } else {
            recordAction();
        }
        return true;
    }
    function onNextPage() as Lang.Boolean {
        if (RecordButton.bottomLeft()) {
            recordAction();
        } else {
            app.showNotes();
        }
        return true;
    }
    // A swipe up also arrives as onNextPage, so keep it opening the notes.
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
            app.toggle();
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
