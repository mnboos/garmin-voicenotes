import Toybox.Activity;
import Toybox.Lang;
import Toybox.System;

// Which physical button starts and stops a recording on the home screen.
module RecordButton {
    // The lower left button exists on five-button watches, where it is DOWN.
    // Touch-first watches (Venu, vivoactive) only have buttons on the right.
    function bottomLeftAvailable() as Lang.Boolean {
        if (!(Rez.Styles has :system_loc__hint_button_left_bottom)) {
            return false;
        }
        var settings = System.getDeviceSettings();
        if (!(settings has :inputButtons)) {
            return false;
        }
        return (settings.inputButtons & System.BUTTON_INPUT_DOWN) != 0;
    }

    // A ride counts until it is saved or discarded, including while paused.
    function cyclingActivityRunning() as Lang.Boolean {
        if (!(Activity has :getProfileInfo)) {
            return false;
        }
        var timerState = Activity.getActivityInfo().timerState;
        if (timerState == null || timerState == Activity.TIMER_STATE_OFF) {
            return false;
        }
        var sport = Activity.getProfileInfo().sport;
        return sport == Activity.SPORT_CYCLING || sport == Activity.SPORT_E_BIKING;
    }

    function bottomLeft() as Lang.Boolean {
        var position = Settings.recordButton();
        if (position == Settings.RECORD_BUTTON_BOTTOM_LEFT) {
            return bottomLeftAvailable();
        }
        if (position == Settings.RECORD_BUTTON_AUTO) {
            return bottomLeftAvailable() && cyclingActivityRunning();
        }
        return false;
    }

    function label(position as Lang.Number) as Lang.String {
        if (position == Settings.RECORD_BUTTON_AUTO) {
            return "Auto (bottom left on bike)";
        }
        return position == Settings.RECORD_BUTTON_BOTTOM_LEFT ? "Bottom left" : "Top right";
    }

    function name() as Lang.String {
        return bottomLeft() ? "Down" : "Start";
    }
}
