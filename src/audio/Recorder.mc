import Toybox.Attention;
import Toybox.Audio;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class Recorder {
    const FEEDBACK_SETTLE_MS = 350;
    const STOP_FEEDBACK_GUARD_MS = 150;
    const START_TONE_HZ = 1800;
    const STOP_TONE_HZ = 1000;
    const MS_PER_SECOND = 1000;
    const REDRAW_MS = 100;
    var store as Notes;
    var note as Note? = null;
    var active as Lang.Boolean = false;
    var redrawTimer as Timer.Timer? = null;
    var awaitingDecision as Lang.Boolean = false;
    var closing as Lang.Boolean = false;
    var lastEndFeedback as Lang.Number? = null;
    var trimStartMs as Lang.Number = 0;
    var trimEndAtMs as Lang.Number? = null;
    var partial as Lang.Boolean = false;
    var finishing as Lang.Boolean = false;
    var started as Lang.Number = 0;
    var stoppedMs as Lang.Number? = null;
    var lastData as Lang.Number = 0;
    var message as Lang.String = "Ready to record";
    var limit as Lang.Number = 0; // 0 = no limit
    var warnAt as Lang.Number = -1; // -1 = none
    var warned as Lang.Boolean = false;
    function initialize(notes as Notes) {
        store = notes;
        for (var i = 0; i < store.items.size(); i++) {
            var draft = store.items[i];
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
        if (feedback(SETTING_VIBRATE_ON_RECORD, SETTING_SOUND_ON_START, START_TONE_HZ)) {
            trimStartMs = FEEDBACK_SETTLE_MS;
        } else if (lastEndFeedback != null) {
            var remaining = FEEDBACK_SETTLE_MS - (System.getTimer() - lastEndFeedback);
            trimStartMs = remaining > 0 ? remaining : 0;
        }
        lastEndFeedback = null;
        note = null;
        partial = false;
        try {
            var mode = Settings.recordingMode();
            var format = supportedFormat(mode);
            if (format == null && mode == Audio.CHANNEL_STEREO) {
                format = supportedFormat(Audio.CHANNEL_MONO);
            }
            if (format == null) {
                message = "Microphone unavailable";
                WatchUi.requestUpdate();
                return;
            }
            var noiseReduction = Audio.Capture.FILTER_NREC;
            var filters = Audio.Capture.getSupportedFilters();
            Audio.Capture.initializeAudioCapture(self, {
                :format => format,
                :windowSize => 4096,
                :windowFilledBehavior => Audio.Capture.WINDOW_FILLED_CONTINUE,
                :filters => filters.indexOf(noiseReduction) >= 0 ? [noiseReduction] : []
            });
            var state = !Settings.readToggle(SETTING_AUTO_SAVE) ? NOTE_DRAFT : NOTE_RECORDING;
            var ext = format[:containerFormat] == Audio.CONTAINER_OGG ? "ogg" : "wav";
            note = store.create(format, ext, state);
            readLimit();
            started = System.getTimer();
            stoppedMs = null;
            lastData = started;
            active = true;
            message = format[:channels] == mode ? "Recording" : "Recording in mono";
            Audio.Capture.start();
            startRedraw();
        } catch (e) {
            Log.warn("Start recording", e);
            active = false;
            finishing = false;
            message = "Cannot record / storage full";
            markInterrupted();
        }
        WatchUi.requestUpdate();
    }
    function supportedFormat(channels as Audio.ChannelMode) as Audio.AudioFormat? {
        var opus = {
            :containerFormat => Audio.CONTAINER_OGG,
            :codec => Audio.CODEC_OPUS,
            :frequency => Audio.FREQ_16_KHZ,
            :channels => channels
        };
        if (Audio.Capture.isFormatSupported(opus)) {
            return opus;
        }
        var wav = {
            :containerFormat => Audio.CONTAINER_WAV,
            :codec => Audio.CODEC_LPCM,
            :frequency => Audio.FREQ_8_KHZ,
            :channels => channels
        };
        return Audio.Capture.isFormatSupported(wav) ? wav : null;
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
        var elapsed = System.getTimer() - started;
        stoppedMs = elapsed;
        current.seconds = elapsed / MS_PER_SECOND;
        if (!closing && feedback(SETTING_VIBRATE_ON_STOP, SETTING_SOUND_ON_STOP, STOP_TONE_HZ)) {
            lastEndFeedback = System.getTimer();
            trimEndAtMs = elapsed > STOP_FEEDBACK_GUARD_MS ? elapsed - STOP_FEEDBACK_GUARD_MS : 0;
        }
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
            stop();
            return;
        }
        if (System.getTimer() - lastData > 15000) {
            partial = true;
            stop();
        }
    }
    function onData(data as Lang.ByteArray) as Void {
        if (!active || note == null || data.size() == 0) {
            return;
        }
        lastData = System.getTimer();
        try {
            store.append(note, data);
        } catch (e) {
            Log.warn("Save recording chunk", e);
            partial = true;
            stop();
        }
        WatchUi.requestUpdate();
    }
    function onComplete() as Void {
        if (!active) {
            return;
        }
        finishCapture();
    }
    function onError(error as Audio.Capture.Error) as Void {
        if (active) {
            partial = true;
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
        var stopRequested = finishing;
        if (!stopRequested) {
            current.seconds = (System.getTimer() - started) / MS_PER_SECOND;
        }
        stopRedraw();
        if (!partial && current.bytes > 0) {
            trimFeedback(current);
        }
        active = false;
        finishing = false;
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
        if (
            !stopRequested &&
            !closing &&
            feedback(SETTING_VIBRATE_ON_STOP, SETTING_SOUND_ON_STOP, STOP_TONE_HZ)
        ) {
            lastEndFeedback = System.getTimer();
        }
        WatchUi.requestUpdate();
    }
    function trimFeedback(current as Note) as Void {
        var endAt = trimEndAtMs;
        try {
            var trimmed = AudioTrim.apply(store, current, trimStartMs, endAt);
            var stopped = stoppedMs;
            var length = stopped != null ? stopped : current.seconds * MS_PER_SECOND;
            if (endAt != null && (trimmed & AudioTrim.TRIMMED_END) != 0) {
                length = endAt;
            }
            if ((trimmed & AudioTrim.TRIMMED_START) != 0) {
                length -= trimStartMs;
            }
            current.seconds = length > 0 ? length / MS_PER_SECOND : 0;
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
    // Elapsed recording time in milliseconds, frozen once stopping begins.
    function elapsedMs() as Lang.Number {
        var frozen = stoppedMs;
        return frozen != null ? frozen : System.getTimer() - started;
    }
    // Redraw faster than the app tick so the elapsed time shows tenths of a second.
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
    ) as Lang.Boolean {
        var played = false;
        if (Attention has :vibrate && Settings.readToggle(vibrationKey)) {
            pulse([new Attention.VibeProfile(60, 200)]);
            played = true;
        }
        if (
            Attention has :playTone &&
            Attention has :ToneProfile &&
            Settings.readToggle(soundKey)
        ) {
            try {
                Attention.playTone({ :toneProfile => [new Attention.ToneProfile(pitch, 150)] });
                played = true;
            } catch (e) {
                Log.warn("Play recording tone", e);
            }
        }
        return played;
    }
    function pulse(profile as Lang.Array<Attention.VibeProfile>) as Void {
        if (Attention has :vibrate) {
            try {
                Attention.vibrate(profile);
            } catch (e) {
                Log.warn("Vibrate watch", e);
            }
        }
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
