import Toybox.Application;
import Toybox.Attention;
import Toybox.Audio;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class Recorder {
    const FEEDBACK_SETTLE_MS = 350;
    var store as Notes;
    var note as Note? = null;
    var active as Lang.Boolean = false;
    var startTimer as Timer.Timer? = null;
    var awaitingDecision as Lang.Boolean = false;
    var closing as Lang.Boolean = false;
    var lastEndFeedback as Lang.Number? = null;
    var partial as Lang.Boolean = false;
    var finishing as Lang.Boolean = false;
    var started as Lang.Number = 0;
    var lastData as Lang.Number = 0;
    var message as Lang.String = "Ready to record";
    var limit as Lang.Number = 0; // 0 = no limit
    var warnAt as Lang.Number = -1; // -1 = none
    var warned as Lang.Boolean = false;
    function initialize(notes as Notes) {
        store = notes;
        for (var i = 0; i < store.items.size(); i++) {
            var draft = store.items[i];
            if (draft.state == NOTE_DRAFT) {
                note = draft;
                awaitingDecision = true;
                message = "Keep this recording?";
                break;
            }
        }
    }
    function start() as Void {
        if (active || startTimer != null || awaitingDecision) {
            return;
        }
        var delay = 0;
        if (feedback("vibrateOnRecord", "soundOnStart", 1800)) {
            delay = FEEDBACK_SETTLE_MS;
        } else if (lastEndFeedback != null) {
            delay = FEEDBACK_SETTLE_MS - (System.getTimer() - lastEndFeedback);
        }
        if (delay > 0) {
            message = "Starting...";
            startTimer = new Timer.Timer();
            startTimer.start(method(:beginCapture), delay, false);
            WatchUi.requestUpdate();
            return;
        }
        beginCapture();
    }
    function beginCapture() as Void {
        startTimer = null;
        lastEndFeedback = null;
        note = null;
        partial = false;
        try {
            var format = {
                :containerFormat => Audio.CONTAINER_OGG,
                :codec => Audio.CODEC_OPUS,
                :frequency => Audio.FREQ_16_KHZ,
                :channels => Audio.CHANNEL_MONO
            };
            var ext = "ogg";
            if (!Audio.Capture.isFormatSupported(format)) {
                format = {
                    :containerFormat => Audio.CONTAINER_WAV,
                    :codec => Audio.CODEC_LPCM,
                    :frequency => Audio.FREQ_8_KHZ,
                    :channels => Audio.CHANNEL_MONO
                };
                ext = "wav";
            }
            if (!Audio.Capture.isFormatSupported(format)) {
                message = "Microphone unavailable";
                WatchUi.requestUpdate();
                return;
            }
            Audio.Capture.initializeAudioCapture(self, {
                :format => format,
                :windowSize => 4096,
                :windowFilledBehavior => Audio.Capture.WINDOW_FILLED_CONTINUE
            });
            var state = false.equals(Application.Properties.getValue("autoSave"))
                ? NOTE_DRAFT
                : NOTE_RECORDING;
            note = store.create(format, ext, state);
            readLimit();
            started = System.getTimer();
            lastData = started;
            active = true;
            message = "Recording";
            Audio.Capture.start();
        } catch (e) {
            Log.warn("Start recording", e);
            active = false;
            finishing = false;
            message = "Cannot record / storage full";
            markInterrupted();
        }
        WatchUi.requestUpdate();
    }
    function shutdown() as Void {
        closing = true;
        stop();
    }
    function stop() as Void {
        if (startTimer != null) {
            startTimer.stop();
            startTimer = null;
            message = "Ready to record";
            WatchUi.requestUpdate();
            return;
        }
        var current = note;
        if (!active || finishing || current == null) {
            return;
        }
        finishing = true;
        current.seconds = (System.getTimer() - started) / 1000;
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
        current.seconds = (System.getTimer() - started) / 1000;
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
        if (!finishing) {
            current.seconds = (System.getTimer() - started) / 1000;
        }
        active = false;
        finishing = false;
        message =
            current.bytes == 0
                ? "No audio received"
                : partial
                  ? "Partial note saved"
                  : "Saved on watch";
        if (current.state == NOTE_DRAFT) {
            awaitingDecision = true;
            message = "Keep this recording?";
            if (current.bytes == 0) {
                resolveDraft(false);
            }
        } else {
            current.state = partial || current.bytes == 0 ? NOTE_INTERRUPTED : NOTE_SAVED;
        }
        persistStatus();
        if (!closing && feedback("vibrateOnStop", "soundOnStop", 1000)) {
            lastEndFeedback = System.getTimer();
        }
        WatchUi.requestUpdate();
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
    function readLimit() as Void {
        var value = Application.Properties.getValue("maxSeconds");
        limit = value instanceof Lang.Number && value > 0 ? value : 0;
        warned = false;
        warnAt = -1;
        if (limit > 0 && !false.equals(Application.Properties.getValue("warnBeforeEnd"))) {
            var lead = limit / 3 < 10 ? limit / 3 : 10;
            if (lead > 0) {
                warnAt = limit - lead;
            }
        }
    }
    function feedback(
        vibrationKey as Lang.String,
        soundKey as Lang.String,
        pitch as Lang.Number
    ) as Lang.Boolean {
        var played = false;
        if (Attention has :vibrate && true.equals(Application.Properties.getValue(vibrationKey))) {
            pulse([new Attention.VibeProfile(60, 200)]);
            played = true;
        }
        if (
            Attention has :playTone &&
            Attention has :ToneProfile &&
            true.equals(Application.Properties.getValue(soundKey))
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
        if (note != null && note.state == NOTE_DRAFT) {
            awaitingDecision = true;
            resolveDraft(false);
        } else if (note != null) {
            note.state = NOTE_INTERRUPTED;
            persistStatus();
        }
    }
}
