import Toybox.Communications;

(:background, :companion)
class PhoneReply extends Communications.ConnectionListener {
    var finished as PhoneReplyCallback?;
    function initialize(callback as PhoneReplyCallback?) {
        ConnectionListener.initialize();
        finished = callback;
    }
    function onComplete() as Void {
        if (finished != null) {
            finished.invoke();
        }
    }
    function onError() as Void {
        onComplete();
    }
}
