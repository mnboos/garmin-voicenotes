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

    function bottomLeft() as Lang.Boolean {
        return (
            Settings.recordButton() == Settings.RECORD_BUTTON_BOTTOM_LEFT && bottomLeftAvailable()
        );
    }

    function label(position as Lang.Number) as Lang.String {
        return position == Settings.RECORD_BUTTON_BOTTOM_LEFT ? "Bottom left" : "Top right";
    }

    function name() as Lang.String {
        return bottomLeft() ? "Down" : "Start";
    }
}
