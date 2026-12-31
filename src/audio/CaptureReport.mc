import Toybox.Lang;
import Toybox.System;

// Explains why a recording ended when nobody asked it to, or when it holds no audio.
class CaptureReport {
    var started as Lang.Number;
    var reason as Lang.String? = null;
    var endedMs as Lang.Number = 0;
    var requested as Lang.Boolean = false;
    var error as Lang.String? = null;
    var blocks as Lang.Number = 0;
    var bytes as Lang.Number = 0;
    var firstDataMs as Lang.Number? = null;
    var lateBlocks as Lang.Number = 0;
    var format as Lang.String = "";
    var silent as Lang.Boolean = false;
    // Phone activity shortly before and during the recording.
    var sinceReplyMs as Lang.Number? = null;
    var phoneRequests as Lang.Number = 0;
    var bluetoothReads as Lang.Number = 0;
    var visible as Lang.Boolean = false;

    function initialize() {
        started = System.getTimer();
    }

    // The first cause counts. Later callbacks only follow from it.
    function end(cause as Lang.String, wanted as Lang.Boolean) as Void {
        if (reason == null) {
            reason = cause;
            requested = wanted;
            endedMs = System.getTimer() - started;
        }
    }

    function fail(cause as Lang.String, exception as Lang.Exception) as Void {
        end(cause, false);
        if (error == null) {
            var text = exception.getErrorMessage();
            error = text != null ? text : exception.toString();
        }
    }

    // Counts every callback, including empty blocks and blocks the recorder no longer accepts.
    function received(size as Lang.Number, accepted as Lang.Boolean) as Void {
        if (!accepted) {
            lateBlocks++;
            return;
        }
        if (firstDataMs == null) {
            firstDataMs = System.getTimer() - started;
        }
        blocks++;
        bytes += size;
    }

    function finish(savedBytes as Lang.Number) as Void {
        visible = !requested || savedBytes == 0 || silent;
        if (visible) {
            Log.warn("Recording ended", text());
        }
    }

    function text() as Lang.String {
        var cause = reason;
        var lines = (cause != null ? cause : "Unknown end") + "\nafter " + seconds(endedMs);
        var failure = error;
        if (failure != null) {
            lines += "\n" + failure;
        }
        lines += "\n" + format + " " + blocks + " blocks, " + bytes + " B";
        if (silent && bytes > 0) {
            lines += "\nHeader only, no sound";
        }
        var first = firstDataMs;
        if (first != null) {
            lines += "\nfirst at " + seconds(first);
        }
        if (lateBlocks > 0) {
            lines += "\n" + lateBlocks + " blocks too late";
        }
        var reply = sinceReplyMs;
        if (reply != null) {
            lines += "\nPhone reply " + seconds(reply) + " before";
        }
        if (phoneRequests + bluetoothReads > 0) {
            lines += "\nPhone " + phoneRequests + ", Bluetooth " + bluetoothReads;
        }
        var firmware = System.getDeviceSettings().firmwareVersion;
        return lines + "\nFirmware " + firmware[0] + "." + firmware[1].format("%02d");
    }

    function seconds(ms as Lang.Number) as Lang.String {
        return (ms / 1000.0).format("%.1f") + " s";
    }
}
