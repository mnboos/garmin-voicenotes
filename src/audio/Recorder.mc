import Toybox.Attention;
import Toybox.Audio;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class Recorder {
    const VIBRATION_MS = 200;
    const VIBRATION_SETTLE_MS = 150;
    const TONE_MS = 150;
    const START_TONE_HZ = 1800;
    const STOP_TONE_HZ = 1000;
    const MS_PER_SECOND = 1000;
    const REDRAW_MS = 100;
    const MAX_HEADER_ONLY_BYTES = 4096;
    const MIN_SOUND_MS = 100;
    var store as Notes;
    var note as Note? = null;
    var active as Lang.Boolean = false;
    var redrawTimer as Timer.Timer? = null;
    var awaitingDecision as Lang.Boolean = false;
    var closing as Lang.Boolean = false;
    var feedbackEndsAt as Lang.Number? = null;
    var trimStartMs as Lang.Number = 0;
    var trimEndAtMs as Lang.Number? = null;
    var partial as Lang.Boolean = false;
    var finishing as Lang.Boolean = false;
    var started as Lang.Number = 0;
    var stoppedMs as Lang.Number? = null;
    var lastData as Lang.Number = 0;
    var message as Lang.String = "Ready to record";
    var limit as Lang.Number = 0;
    var warnAt as Lang.Number = -1;
    var warned as Lang.Boolean = false;
    var draftChecked as Lang.Boolean = false;
    var report as CaptureReport = new CaptureReport();
    var lastPhoneReply as Lang.Number? = null;
    function initialize(notes as Notes) {
        store = notes;
    }
    function restoreDraft() as Void {
        if (draftChecked) {
            return;
        }
        var items = store.list();
        draftChecked = true;
        for (var i = 0; i < items.size(); i++) {
            var draft = items[i];
            if (draft.isState(NOTE_DRAFT)) {
                note = draft;
                awaitingDecision = true;
                message = "Keep this recording?";
                break;
            }
        }
    }
    function start() as Void {
        if (active || awaitingDecision) {
            return;
        }
        trimStartMs = 0;
        trimEndAtMs = null;
        report = new CaptureReport();
        var replied = lastPhoneReply;
        if (replied != null) {
            report.sinceReplyMs = report.started - replied;
        }
        feedback(SETTING_VIBRATE_ON_RECORD, SETTING_SOUND_ON_START, START_TONE_HZ);
        note = null;
        partial = false;
        try {
            var format = supportedFormat();
            if (format == null) {
                message = "Microphone unavailable";
                WatchUi.requestUpdate();
                return;
            }
            Audio.Capture.initializeAudioCapture(self, {
                :format => format,
                :windowSize => 4096,
                :windowFilledBehavior => Audio.Capture.WINDOW_FILLED_CONTINUE,
                :filters => captureFilters()
            });
            var state = !Settings.readToggle(SETTING_AUTO_SAVE) ? NOTE_DRAFT : NOTE_RECORDING;
            var ext = format[:containerFormat] == Audio.CONTAINER_OGG ? "ogg" : "wav";
            note = store.create(format, ext, state);
            readLimit();
            started = System.getTimer();
            report.started = started;
            var cueEnd = feedbackEndsAt;
            if (cueEnd != null && cueEnd > started) {
                trimStartMs = cueEnd - started;
            }
            stoppedMs = null;
            lastData = started;
            active = true;
            message = "Recording";
            Audio.Capture.start();
            startRedraw();
        } catch (e) {
            Log.warn("Start recording", e);
            report.fail("Start failed", e);
            report.finish(0);
            active = false;
            finishing = false;
            message = "Cannot record / storage full";
            markInterrupted();
        }
        WatchUi.requestUpdate();
    }
    function captureFilters() as Lang.Array<Audio.Capture.Filter> {
        var noiseReduction = Audio.Capture.FILTER_NREC;
        if (
            Settings.readToggle(SETTING_NOISE_FILTER) &&
            Audio.Capture.getSupportedFilters().indexOf(noiseReduction) >= 0
        ) {
            return [noiseReduction];
        }
        return [];
    }
    function supportedFormat() as Audio.AudioFormat? {
        var opus = {
            :containerFormat => Audio.CONTAINER_OGG,
            :codec => Audio.CODEC_OPUS,
            :frequency => Audio.FREQ_16_KHZ,
            :channels => Audio.CHANNEL_MONO
        };
        var wav = {
            :containerFormat => Audio.CONTAINER_WAV,
            :codec => Audio.CODEC_LPCM,
            :frequency => Audio.FREQ_8_KHZ,
            :channels => Audio.CHANNEL_MONO
        };
        var first = Settings.readToggle(SETTING_RECORD_WAV) ? wav : opus;
        var second = first == wav ? opus : wav;
        if (Audio.Capture.isFormatSupported(first)) {
            return first;
        }
        return Audio.Capture.isFormatSupported(second) ? second : null;
    }
    function shutdown() as Void {
        closing = true;
        stop();
    }
    function stop() as Void {
        var current = note;
        if (!active || finishing || current == null) {
            return;
        }
        finishing = true;
        report.end(closing ? "App closed" : "Stopped by user", true);
        var requested = System.getTimer();
        var elapsed = requested - started;
        stoppedMs = elapsed;
        if (!closing) {
            var cueStart = feedback(SETTING_VIBRATE_ON_STOP, SETTING_SOUND_ON_STOP, STOP_TONE_HZ);
            if (cueStart != null) {
                trimEndAtMs = cueStart - started;
            }
        }
        current.seconds = elapsed / MS_PER_SECOND;
        stopRedraw();
        message = "Stopping...";
        WatchUi.requestUpdate();
        try {
            Audio.Capture.stop();
        } catch (e) {
            Log.warn("Stop recording", e);
            onError(Audio.Capture.CAPTURE_ERR_INTERNAL);
        }
    }
    function tick() as Void {
        var current = note;
        if (!active || current == null) {
            return;
        }
        if (finishing) {
            if (System.getTimer() - lastData > 15000) {
                onError(Audio.Capture.CAPTURE_ERR_INTERNAL);
            }
            return;
        }
        current.seconds = (System.getTimer() - started) / MS_PER_SECOND;
        if (!warned && warnAt >= 0 && current.seconds >= warnAt) {
            warned = true;
            pulse([
                new Attention.VibeProfile(100, 150),
                new Attention.VibeProfile(0, 150),
                new Attention.VibeProfile(100, 150)
            ]);
        }
        if (limit > 0 && warned) {
            message = "Ends in " + (limit - current.seconds) + " s";
        }
        if (limit > 0 && current.seconds >= limit) {
            report.end("Time limit", true);
            stop();
            return;
        }
        if (System.getTimer() - lastData > 15000) {
            partial = true;
            report.end("No data for 15 s", false);
            stop();
        }
    }
    function onData(data as Lang.ByteArray) as Void {
        report.received(data.size(), active);
        if (!active || note == null || data.size() == 0) {
            return;
        }
        lastData = System.getTimer();
        try {
            store.append(note, data);
        } catch (e) {
            Log.warn("Save recording chunk", e);
            report.fail("Saving failed", e);
            partial = true;
            stop();
        }
        WatchUi.requestUpdate();
    }
    function onComplete() as Void {
        if (!active) {
            return;
        }
        report.end("Ended by the watch", false);
        finishCapture();
    }
    function onError(error as Audio.Capture.Error) as Void {
        if (active) {
            partial = true;
            report.end("Capture error " + error, false);
            finishCapture();
            message = "Capture error " + error;
            WatchUi.requestUpdate();
        }
    }
    function finishCapture() as Void {
        var current = note;
        if (current == null) {
            active = false;
            finishing = false;
            return;
        }
        var length = elapsedMs();
        var finishedWithoutStop = !finishing;
        current.setDurationMs(length);
        stopRedraw();
        if (!partial && current.bytes > 0) {
            trimFeedback(current);
        }
        active = false;
        finishing = false;
        report.format = current.extension;
        report.silent = holdsNoSound(current);
        report.finish(current.bytes);
        message =
            current.bytes == 0
                ? "No audio received"
                : partial
                  ? "Partial note saved"
                  : "Saved on watch";
        if (current.isState(NOTE_DRAFT)) {
            awaitingDecision = true;
            message = "Keep this recording?";
            if (current.bytes == 0) {
                resolveDraft(false);
            }
        } else {
            current.state = partial || current.bytes == 0 ? NOTE_INTERRUPTED : NOTE_SAVED;
        }
        persistStatus();
        if (finishedWithoutStop && !closing) {
            feedback(SETTING_VIBRATE_ON_STOP, SETTING_SOUND_ON_STOP, STOP_TONE_HZ);
        }
        WatchUi.requestUpdate();
    }
    // Some watches deliver only the file header. Longer notes are not checked, to stay fast.
    function holdsNoSound(current as Note) as Lang.Boolean {
        if (current.bytes == 0 || current.bytes > MAX_HEADER_ONLY_BYTES) {
            return current.bytes == 0;
        }
        try {
            var duration = AudioTrim.durationMs(current);
            return duration == null || duration < MIN_SOUND_MS;
        } catch (e) {
            Log.warn("Measure recording", e);
            return false;
        }
    }
    function trimFeedback(current as Note) as Void {
        try {
            if (trimStartMs > 0 || trimEndAtMs != null) {
                AudioTrim.apply(store, current, trimStartMs, trimEndAtMs);
                var duration = AudioTrim.durationMs(current);
                if (duration != null) {
                    current.setDurationMs(duration);
                }
            }
        } catch (e) {
            Log.warn("Trim recording", e);
        }
    }
    function resolveDraft(keep as Lang.Boolean) as Void {
        var current = note;
        if (!awaitingDecision || current == null) {
            return;
        }
        try {
            if (keep && current.bytes > 0) {
                current.state = partial ? NOTE_INTERRUPTED : NOTE_SAVED;
                store.save();
                message = partial ? "Partial note saved" : "Saved on watch";
            } else {
                store.remove(current);
                message = current.bytes == 0 ? "No audio received" : "Deleted";
            }
            awaitingDecision = false;
            note = null;
        } catch (e) {
            Log.warn("Resolve recording draft", e);
            current.state = NOTE_DRAFT;
            message = keep ? "Save failed. Try again." : "Delete failed. Try again.";
        }
        WatchUi.requestUpdate();
    }
    function elapsedMs() as Lang.Number {
        var frozen = stoppedMs;
        return frozen != null ? frozen : System.getTimer() - started;
    }
    function startRedraw() as Void {
        stopRedraw();
        var timer = new Timer.Timer();
        timer.start(method(:redraw), REDRAW_MS, true);
        redrawTimer = timer;
    }
    function stopRedraw() as Void {
        var timer = redrawTimer;
        if (timer != null) {
            timer.stop();
            redrawTimer = null;
        }
    }
    function redraw() as Void {
        WatchUi.requestUpdate();
    }
    function readLimit() as Void {
        limit = Settings.maxSeconds();
        warned = false;
        warnAt = -1;
        if (limit > 0 && Settings.readToggle(SETTING_WARN_BEFORE_END)) {
            var lead = limit / 3 < 10 ? limit / 3 : 10;
            if (lead > 0) {
                warnAt = limit - lead;
            }
        }
    }
    function feedback(
        vibrationKey as ToggleSetting,
        soundKey as ToggleSetting,
        pitch as Lang.Number
    ) as Lang.Number? {
        var first = null as Lang.Number?;
        if (Attention has :vibrate && Settings.readToggle(vibrationKey)) {
            var requested = System.getTimer();
            if (pulse([new Attention.VibeProfile(60, VIBRATION_MS)])) {
                first = requested;
                feedbackEndsAt = requested + VIBRATION_MS + VIBRATION_SETTLE_MS;
            }
        }
        if (
            Attention has :playTone &&
            Attention has :ToneProfile &&
            Settings.readToggle(soundKey)
        ) {
            try {
                var requested = System.getTimer();
                Attention.playTone({ :toneProfile => [new Attention.ToneProfile(pitch, TONE_MS)] });
                var toneEnd = requested + TONE_MS;
                var previousEnd = feedbackEndsAt;
                if (previousEnd == null || toneEnd > previousEnd) {
                    feedbackEndsAt = toneEnd;
                }
                if (first == null) {
                    first = requested;
                }
            } catch (e) {
                Log.warn("Play recording tone", e);
            }
        }
        return first;
    }
    function pulse(profile as Lang.Array<Attention.VibeProfile>) as Lang.Boolean {
        if (Attention has :vibrate) {
            try {
                Attention.vibrate(profile);
                return true;
            } catch (e) {
                Log.warn("Vibrate watch", e);
            }
        }
        return false;
    }
    function persistStatus() as Void {
        try {
            store.save();
        } catch (e) {
            Log.warn("Save recording status", e);
            message = "Audio kept; status save failed";
        }
    }
    function markInterrupted() as Void {
        if (note != null && note.isState(NOTE_DRAFT)) {
            awaitingDecision = true;
            resolveDraft(false);
        } else if (note != null) {
            note.state = NOTE_INTERRUPTED;
            persistStatus();
        }
    }
}
