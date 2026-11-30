import Toybox.Lang;
import Toybox.WatchUi;

// Stores the phone's keys only if the person accepts the code shown with this attempt.
(:companion)
class PairingDelegate extends WatchUi.ConfirmationDelegate {
    var app as VoicenotesApp;
    var attempt as Lang.Number;
    function initialize(owner as VoicenotesApp, shown as Lang.Number) {
        ConfirmationDelegate.initialize();
        app = owner;
        attempt = shown;
    }
    function onResponse(response as WatchUi.Confirm) as Lang.Boolean {
        app.pairingAnswered(response == WatchUi.CONFIRM_YES, attempt);
        return true;
    }
}
