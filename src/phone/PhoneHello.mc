import Toybox.Communications;

// Reports whether the opening message reached the phone.
(:companion)
class PhoneHello extends Communications.ConnectionListener {
    var app as VoicenotesApp;
    function initialize(owner as VoicenotesApp) {
        ConnectionListener.initialize();
        app = owner;
    }
    function onComplete() as Void {
        app.phoneLink(true);
    }
    function onError() as Void {
        app.phoneLink(false);
    }
}
