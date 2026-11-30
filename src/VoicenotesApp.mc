import Toybox.Application;
import Toybox.Audio;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.Timer;
import Toybox.WatchUi;

(:background)
class VoicenotesApp extends Application.AppBase {
    // The view initializes these before foreground callbacks can run.
    (:initialized)
    var notes as Notes;
    (:initialized)
    var recorder as Recorder;
    (:initialized)
    var upload as Upload;
    var browsingNotes as Lang.Boolean = false;
    var timer as Timer.Timer? = null;
    var player as NoteAudio? = null;
    var phoneMessage as Lang.String = "";
    var phoneSyncActive as Lang.Boolean = false;
    (:companion)
    var pairing as PhonePairing? = null;
    (:simulatorTest)
    var simulatorTest as SimulatorTest? = null;
    var autoStartPending as Lang.Boolean = false;
    function initialize() {
        AppBase.initialize();
    }
    // This class also provides the service delegate. Garmin checks its foreground methods
    // as background methods unless the scope check is disabled on those methods.
    (:typecheck(disableBackgroundCheck))
    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        Background.deleteTemporalEvent();
        Background.deletePhoneAppMessageEvent();
        notes = new Notes();
        recorder = new Recorder(notes);
        upload = new Upload(notes);
        if (self has :startSimulatorTest) {
            startSimulatorTest();
        }
        if (self has :startPhoneSync) {
            startPhoneSync();
        }
        timer = new Timer.Timer();
        timer.start(method(:tick), 1000, true);
        if (self has :saveDemoNote) {
            recorder.message = "START saves sample";
        } else {
            autoStartPending = true.equals(Application.Properties.getValue("autoRecord"));
        }
        return [new HomeView(self), new HomeDelegate(self)];
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function startPhoneSync() as Void {
        phoneSyncActive = PhoneSync.enabled();
        if (!phoneSyncActive) {
            return;
        }
        pairing = new PhonePairing();
        Communications.registerForPhoneAppMessages(method(:onPhoneMessage));
        // Wake the companion before its next poll.
        phoneMessage = "Phone: waiting";
        try {
            Communications.transmit({ "v" => 1, "op" => "sync" }, null, new PhoneHello(self));
        } catch (e) {
            Log.warn("Notify phone to sync", e);
            phoneMessage = "Phone: link failed";
        }
    }
    (:companion)
    function phoneLink(ok as Lang.Boolean) as Void {
        // A late result must not replace newer transfer progress.
        if ("Phone: waiting".equals(phoneMessage)) {
            showPhoneStatus(ok ? "Phone: link OK" : "Phone: link failed");
        }
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function showPhoneStatus(text as Lang.String) as Void {
        if (isIdle()) {
            // An old upload result would otherwise hide the phone status.
            upload.message = "";
            phoneMessage = text;
            WatchUi.requestUpdate();
        }
    }
    (:companion)
    function stopPhoneSync() as Void {
        if (
            PhoneSync.enabled() &&
            true.equals(Application.Properties.getValue("backgroundPhoneSync"))
        ) {
            Background.registerForPhoneAppMessageEvent();
        }
    }
    // Applies a change to the companion sync setting while the app is open.
    (:companion)
    function phoneSyncChanged() as Void {
        if (PhoneSync.enabled()) {
            startPhoneSync();
        } else {
            Communications.registerForPhoneAppMessages(null);
            phoneMessage = "";
            phoneSyncActive = false;
        }
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function onPhoneMessage(message as Communications.PhoneAppMessage) as Void {
        var request = message.data;
        if (!(request instanceof Lang.Dictionary)) {
            return;
        }
        try {
            var response = PhoneSync.reply(request, pairing);
            if (response != null) {
                Communications.transmit(response, null, new PhoneReply(null));
                if ("pair-key".equals(response["op"])) {
                    showPairingCode();
                }
                var status = PhoneStatus.text(response, notes.items);
                if (status != null) {
                    showPhoneStatus(status);
                }
            }
        } catch (e) {
            Log.warn("Handle phone message", e);
            showPhoneStatus("Phone sync failed");
        }
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function showPairingCode() as Void {
        var current = pairing;
        if (current == null) {
            return;
        }
        var code = current.code();
        if (code == null) {
            return;
        }
        WatchUi.pushView(
            new WatchUi.Confirmation(
                "Pair with phone?\nCode " + code.substring(0, 3) + " " + code.substring(3, 6)
            ),
            new PairingDelegate(self, current.attempt),
            WatchUi.SLIDE_UP
        );
    }
    (:companion)
    function pairingAnswered(accepted as Lang.Boolean, attempt as Lang.Number) as Void {
        var current = pairing;
        if (current == null) {
            return;
        }
        var stored = current.finish(accepted, attempt);
        if (stored) {
            showPhoneStatus("Phone paired");
        } else if (!accepted) {
            showPhoneStatus("Pairing cancelled");
        }
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function syncNow() as Void {
        try {
            Communications.transmit({ "v" => 1, "op" => "sync" }, null, new PhoneReply(null));
            phoneMessage = "Open Android inbox";
        } catch (e) {
            Log.warn("Send phone sync request", e);
            phoneMessage = "Phone unavailable";
        }
    }
    (:simulatorFixture, :typecheck(disableBackgroundCheck))
    function saveDemoNote() as Void {
        try {
            (new DemoFixture()).save(notes);
            phoneMessage = "Sample saved";
        } catch (e) {
            Log.warn("Save simulator sample", e);
            phoneMessage = "Could not save sample";
        }
    }
    (:simulatorTest, :typecheck(disableBackgroundCheck))
    function startSimulatorTest() as Void {
        simulatorTest = new SimulatorTest(notes);
    }
    (:simulatorTest, :typecheck(disableBackgroundCheck))
    function tickSimulatorTest() as Void {
        if (simulatorTest != null) {
            simulatorTest.tick(notes);
        }
    }
    (:simulatorTest, :typecheck(disableBackgroundCheck))
    function stopSimulatorTest() as Void {
        if (simulatorTest != null) {
            simulatorTest.stop();
        }
    }
    (:typecheck(disableBackgroundCheck))
    function tick() as Void {
        if (self has :tickSimulatorTest) {
            tickSimulatorTest();
        }
        recorder.tick();
        if (
            !recorder.active &&
            recorder.startTimer == null &&
            !recorder.awaitingDecision &&
            player == null &&
            !browsingNotes
        ) {
            upload.tick();
        }
        WatchUi.requestUpdate();
    }
    (:typecheck(disableBackgroundCheck))
    function onStop(state as Lang.Dictionary?) as Void {
        if (timer == null) {
            return;
        }
        timer.stop();
        recorder.shutdown();
        Audio.Output.stop();
        if (self has :stopPhoneSync) {
            stopPhoneSync();
        }
        if (self has :stopSimulatorTest) {
            stopSimulatorTest();
        }
        if (SyncTargets.hasPending(notes.items)) {
            Background.registerForTemporalEvent(new Time.Duration(300));
        }
    }
    (:companion)
    function onSettingsChanged() as Void {
        if (phoneSyncActive != PhoneSync.enabled()) {
            phoneSyncChanged();
            WatchUi.requestUpdate();
        }
    }
    function getServiceDelegate() as [System.ServiceDelegate] {
        return [new BackgroundUpload()];
    }
    function onBackgroundData(data as Application.PersistableType) as Void {
        if (timer != null) {
            WatchUi.requestUpdate();
        }
    }
    (:typecheck(disableBackgroundCheck))
    function play(note as Note) as Void {
        if (recorder.active || upload.busy) {
            return;
        }
        phoneMessage = "";
        try {
            Audio.Output.stop();
            player = new NoteAudio(notes, note, self);
            Audio.Output.registerStateChangeHandler(method(:playbackState));
            Audio.Output.play(player, null);
            recorder.message = "Playing note";
        } catch (e) {
            Log.warn("Play recording", e);
            player = null;
            recorder.message = "Playback unavailable";
        }
    }
    (:typecheck(disableBackgroundCheck))
    function playbackState(state as Audio.Output.PlaybackState) as Void {
        if (state == Audio.Output.PLAYBACK_STOPPED || state == Audio.Output.PLAYBACK_ERROR) {
            player = null;
            recorder.message =
                state == Audio.Output.PLAYBACK_ERROR ? "Playback failed" : "Playback finished";
        }
        WatchUi.requestUpdate();
    }
    (:typecheck(disableBackgroundCheck))
    function stopPlayback() as Void {
        Audio.Output.stop();
        player = null;
    }
    (:typecheck(disableBackgroundCheck))
    function isIdle() as Lang.Boolean {
        return (
            !recorder.active &&
            recorder.startTimer == null &&
            !recorder.awaitingDecision &&
            player == null &&
            !upload.busy
        );
    }
    (:typecheck(disableBackgroundCheck))
    function autoStart() as Void {
        if (!autoStartPending) {
            return;
        }
        autoStartPending = false;
        if (isIdle()) {
            phoneMessage = "";
            recorder.start();
        }
    }
    (:typecheck(disableBackgroundCheck))
    function showSettings() as Void {
        var menu = new WatchUi.Menu2({ :title => "Settings" });
        menu.addItem(
            new WatchUi.ToggleMenuItem(
                "Auto-record",
                "Start when app opens",
                "autoRecord",
                true.equals(Application.Properties.getValue("autoRecord")),
                null
            )
        );
        addSettingToggle(menu, "Vibrate at start", "vibrateOnRecord", false);
        addSettingToggle(menu, "Vibrate at end", "vibrateOnStop", false);
        addSettingToggle(menu, "Sound at start", "soundOnStart", false);
        addSettingToggle(menu, "Sound at end", "soundOnStop", false);
        addSettingToggle(menu, "Auto-save", "autoSave", true);
        menu.addItem(
            new WatchUi.MenuItem("Max length", lengthLabel(maxSeconds()), "maxSeconds", null)
        );
        menu.addItem(
            new WatchUi.ToggleMenuItem(
                "Warn before end",
                "Vibrate 10 s before limit",
                "warnBeforeEnd",
                !false.equals(Application.Properties.getValue("warnBeforeEnd")),
                null
            )
        );
        if (self has :phoneSyncChanged) {
            menu.addItem(
                new WatchUi.ToggleMenuItem(
                    "Phone sync",
                    "Send notes to Android",
                    "phoneSync",
                    phoneSyncActive,
                    null
                )
            );
        }
        WatchUi.pushView(menu, new SettingsDelegate(self), WatchUi.SLIDE_UP);
    }
    (:typecheck(disableBackgroundCheck))
    function addSettingToggle(
        menu as WatchUi.Menu2,
        label as Lang.String,
        key as Lang.String,
        enabledByDefault as Lang.Boolean
    ) as Void {
        var value = Application.Properties.getValue(key);
        menu.addItem(
            new WatchUi.ToggleMenuItem(
                label,
                null,
                key,
                value instanceof Lang.Boolean ? value : enabledByDefault,
                null
            )
        );
    }
    const LENGTHS = [10, 30, 60, 120, 300, 600, 1800, 0];
    function maxSeconds() as Lang.Number {
        var value = Application.Properties.getValue("maxSeconds");
        return value instanceof Lang.Number && value > 0 ? value : 0;
    }
    function lengthLabel(seconds as Lang.Number) as Lang.String {
        if (seconds <= 0) {
            return "No limit";
        }
        if (seconds < 60) {
            return seconds + " s";
        }
        return seconds / 60 + " min";
    }
    (:typecheck(disableBackgroundCheck))
    function showLengths(parent as WatchUi.MenuItem) as Void {
        var menu = new WatchUi.Menu2({
            :title => "Max length",
            :focus => LENGTHS.indexOf(maxSeconds()) < 0 ? 0 : LENGTHS.indexOf(maxSeconds())
        });
        for (var i = 0; i < LENGTHS.size(); i++) {
            menu.addItem(new WatchUi.MenuItem(lengthLabel(LENGTHS[i]), null, LENGTHS[i], null));
        }
        WatchUi.pushView(menu, new LengthDelegate(self, parent), WatchUi.SLIDE_UP);
    }
    (:typecheck(disableBackgroundCheck))
    function toggle() as Void {
        if (player != null) {
            stopPlayback();
            return;
        }
        if (recorder.awaitingDecision) {
            recorder.resolveDraft(true);
        } else if (recorder.active || recorder.startTimer != null) {
            recorder.stop();
        } else if (!upload.busy) {
            upload.message = "";
            phoneMessage = "";
            recorder.start();
        }
    }
    (:typecheck(disableBackgroundCheck))
    function showNotes() as Void {
        if (!isIdle()) {
            return;
        }
        var menu = new WatchUi.Menu2({ :title => "Saved notes" });
        if (self has :syncNow && phoneSyncActive) {
            menu.addItem(new WatchUi.MenuItem("Sync now", null, "sync", null));
        }
        if (self has :saveDemoNote) {
            menu.addItem(new WatchUi.MenuItem("Save sample WAV", null, "sample", null));
        }
        var hasNotes = false;
        for (var i = notes.items.size() - 1; i >= 0; i--) {
            var n = notes.items[i];
            if (n.state == NOTE_DELETING) {
                continue;
            }
            hasNotes = true;
            menu.addItem(
                new WatchUi.MenuItem(
                    noteTitle(n),
                    noteStatus(n) + " · " + n.seconds + "s",
                    n.id,
                    null
                )
            );
        }
        if (!hasNotes) {
            menu.addItem(new WatchUi.MenuItem("No notes yet", null, "empty", null));
        }
        menu.addItem(new WatchUi.MenuItem("Settings", "Recording options", "settings", null));
        browsingNotes = true;
        WatchUi.pushView(menu, new NotesDelegate(self, menu), WatchUi.SLIDE_UP);
    }
    function noteTitle(n as Note) as Lang.String {
        var date = Gregorian.info(new Time.Moment(n.created), Time.FORMAT_SHORT);
        return (
            date.day +
            "/" +
            date.month +
            " " +
            date.hour.format("%02d") +
            ":" +
            date.min.format("%02d")
        );
    }
    (:typecheck(disableBackgroundCheck))
    function noteStatus(n as Note) as Lang.String {
        var status = upload.status(n);
        if (status.equals("On watch") && self has :syncNow && NoteStorage.hasPhoneReceipt(n.id)) {
            status = "On phone";
        }
        if (n.state == NOTE_INTERRUPTED && n.bytes > 0) {
            return "Partial / " + status;
        }
        return status;
    }
    // depth: views to pop, including the confirmation
    (:typecheck(disableBackgroundCheck))
    function confirmDelete(note as Note, list as WatchUi.Menu2, depth as Lang.Number) as Void {
        if (upload.busy || recorder.active) {
            return;
        }
        if (player != null) {
            stopPlayback();
        }
        var menu = new WatchUi.Menu2({ :title => "Delete note?" });
        menu.addItem(new WatchUi.MenuItem("Keep note", null, "keep", null));
        menu.addItem(new WatchUi.MenuItem("Delete permanently", null, "confirm", null));
        WatchUi.pushView(menu, new DeleteDelegate(self, note, list, depth), WatchUi.SLIDE_UP);
    }
}

class HomeView extends WatchUi.View {
    var app as VoicenotesApp;
    var startButtonAngle as Lang.Float? = null;
    var startButtonX as Lang.Float? = null;
    var startButtonY as Lang.Float? = null;
    function initialize(owner as VoicenotesApp) {
        View.initialize();
        app = owner;
        var hint = WatchUi.loadResource(Rez.JsonData.StartButton);
        if (hint instanceof Lang.Array && hint.size() == 1) {
            var degrees = hint[0];
            if (degrees instanceof Lang.Number || degrees instanceof Lang.Float) {
                startButtonAngle = degrees.toFloat();
            }
        } else if (hint instanceof Lang.Array && hint.size() == 2) {
            var x = hint[0];
            var y = hint[1];
            if (
                (x instanceof Lang.Number || x instanceof Lang.Float) &&
                (y instanceof Lang.Number || y instanceof Lang.Float)
            ) {
                startButtonX = x.toFloat();
                startButtonY = y.toFloat();
            }
        }
    }
    function onShow() as Void {
        app.autoStart();
    }
    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.drawText(
            w / 2,
            h * 0.14,
            Graphics.FONT_SMALL,
            "Voicenotes",
            Graphics.TEXT_JUSTIFY_CENTER
        );
        if (app.recorder.awaitingDecision) {
            dc.drawText(
                w / 2,
                h * 0.32,
                Graphics.FONT_XTINY,
                app.recorder.message,
                Graphics.TEXT_JUSTIFY_CENTER
            );
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                w / 2,
                h * 0.48,
                Graphics.FONT_SMALL,
                "Start: Save",
                Graphics.TEXT_JUSTIFY_CENTER
            );
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                w / 2,
                h * 0.66,
                Graphics.FONT_SMALL,
                "Back: Delete",
                Graphics.TEXT_JUSTIFY_CENTER
            );
            drawButtonHint(dc);
            return;
        }
        dc.setColor(
            app.recorder.active ? Graphics.COLOR_RED : Graphics.COLOR_LT_GRAY,
            Graphics.COLOR_BLACK
        );
        dc.fillCircle(w / 2, h * 0.43, w * 0.13);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        if (app.recorder.active || app.player != null) {
            dc.fillRectangle(w / 2 - w * 0.045, h * 0.43 - w * 0.045, w * 0.09, w * 0.09);
        } else {
            dc.fillRoundedRectangle(w / 2 - w * 0.025, h * 0.43 - w * 0.065, w * 0.05, w * 0.09, 4);
            dc.setPenWidth(2);
            dc.drawLine(w / 2, h * 0.43, w / 2, h * 0.43 + w * 0.07);
            dc.drawLine(
                w / 2 - w * 0.035,
                h * 0.43 + w * 0.07,
                w / 2 + w * 0.035,
                h * 0.43 + w * 0.07
            );
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var status = app.notes.items.size() + " notes";
        var current = app.recorder.note;
        if (app.recorder.active && current != null) {
            status =
                current.seconds +
                (app.recorder.limit > 0 ? " / " + app.recorder.limit + " s" : " seconds");
        }
        dc.drawText(w / 2, h * 0.59, Graphics.FONT_SMALL, status, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(
            w / 2,
            h * 0.7,
            Graphics.FONT_XTINY,
            statusMessage(),
            Graphics.TEXT_JUSTIFY_CENTER
        );
        drawButtonHint(dc);
        if (app.isIdle()) {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            for (var row = 0; row < 3; row++) {
                var y = h * 0.84 + row * 5;
                dc.drawLine(w / 2 - 10, y, w / 2 + 10, y);
            }
        }
    }
    function statusMessage() as Lang.String {
        if (
            !app.recorder.active &&
            app.recorder.startTimer == null &&
            app.upload.message.length() > 0
        ) {
            return app.upload.message;
        }
        if (app.isIdle() && app.phoneMessage.length() > 0) {
            return app.phoneMessage;
        }
        return app.recorder.message;
    }
    function drawButtonHint(dc as Graphics.Dc) as Void {
        var centerX = dc.getWidth() / 2.0;
        var centerY = dc.getHeight() / 2.0;
        var angle;
        if (startButtonAngle != null) {
            angle = (startButtonAngle * Math.PI) / 180.0;
        } else {
            var buttonX;
            var buttonY;
            if (startButtonX != null && startButtonY != null) {
                buttonX = startButtonX;
                buttonY = startButtonY;
            } else {
                if (!(Rez.Styles.system_loc__hint_button_right_top has :x)) {
                    return;
                }
                buttonX = Rez.Styles.system_loc__hint_button_right_top.x;
                buttonY = Rez.Styles.system_loc__hint_button_right_top.y + 18;
            }
            angle = Math.atan2(centerY - buttonY, buttonX - centerX);
        }
        var slope = -Math.tan(angle);
        var x = dc.getWidth() - 24;
        var y = centerY + (x - centerX) * slope;
        var stopping = app.recorder.active || app.recorder.startTimer != null || app.player != null;
        dc.setColor(
            app.recorder.awaitingDecision
                ? Graphics.COLOR_GREEN
                : app.upload.busy || app.recorder.finishing
                  ? Graphics.COLOR_DK_GRAY
                  : Graphics.COLOR_RED,
            Graphics.COLOR_TRANSPARENT
        );
        var strokeWidth = 4;
        dc.setPenWidth(strokeWidth);
        if (System.getDeviceSettings().screenShape == System.SCREEN_SHAPE_ROUND) {
            var degrees = (angle * 180.0) / Math.PI;
            var radius = centerX - strokeWidth / 2;
            dc.drawArc(
                centerX,
                centerY,
                radius,
                Graphics.ARC_COUNTER_CLOCKWISE,
                degrees - 5,
                degrees + 5
            );
            x = centerX + (radius - 19) * Math.cos(angle);
            y = centerY - (radius - 19) * Math.sin(angle);
        } else {
            var edge = dc.getWidth() - strokeWidth / 2;
            var edgeY = centerY + (edge - centerX) * slope;
            dc.drawLine(edge, edgeY - 16, edge, edgeY + 16);
        }
        if (app.recorder.awaitingDecision) {
            dc.drawLine(x - 7, y, x - 2, y + 5);
            dc.drawLine(x - 2, y + 5, x + 7, y - 5);
        } else if (stopping) {
            dc.fillRectangle(x - 7, y - 7, 14, 14);
        } else {
            dc.fillCircle(x, y, 7);
        }
        dc.setPenWidth(2);
    }
}
class HomeDelegate extends WatchUi.BehaviorDelegate {
    var app as VoicenotesApp;
    function initialize(owner as VoicenotesApp) {
        BehaviorDelegate.initialize();
        app = owner;
    }
    function onSelect() as Lang.Boolean {
        if (app has :saveDemoNote) {
            app.saveDemoNote();
        } else {
            app.toggle();
        }
        return true;
    }
    function onMenu() as Lang.Boolean {
        app.showNotes();
        return true;
    }
    function onNextPage() as Lang.Boolean {
        app.showNotes();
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
        if (app.recorder.active || app.recorder.startTimer != null) {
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
class LengthDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var parent as WatchUi.MenuItem;
    function initialize(owner as VoicenotesApp, item as WatchUi.MenuItem) {
        Menu2InputDelegate.initialize();
        app = owner;
        parent = item;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var seconds = item.getId();
        if (!(seconds instanceof Lang.Number)) {
            return;
        }
        Application.Properties.setValue("maxSeconds", seconds);
        parent.setSubLabel(app.lengthLabel(seconds));
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
class SettingsDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    function initialize(owner as VoicenotesApp) {
        Menu2InputDelegate.initialize();
        app = owner;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var key = item.getId();
        if ("maxSeconds".equals(key)) {
            app.showLengths(item);
            return;
        }
        if (item instanceof WatchUi.ToggleMenuItem && key instanceof Lang.String) {
            Application.Properties.setValue(key, item.isEnabled());
            if ("phoneSync".equals(key) && app has :phoneSyncChanged) {
                app.phoneSyncChanged();
            }
        }
    }
}
class NotesDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var list as WatchUi.Menu2;
    function initialize(owner as VoicenotesApp, menu as WatchUi.Menu2) {
        Menu2InputDelegate.initialize();
        app = owner;
        list = menu;
    }
    function onBack() as Void {
        app.browsingNotes = false;
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if ("sync".equals(id) && app has :syncNow) {
            app.syncNow();
            app.browsingNotes = false;
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            return;
        }
        if ("sample".equals(id) && app has :saveDemoNote) {
            app.saveDemoNote();
            app.browsingNotes = false;
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            return;
        }
        if ("settings".equals(id)) {
            app.showSettings();
            return;
        }
        for (var i = 0; i < app.notes.items.size(); i++) {
            var note = app.notes.items[i];
            if (note.id.equals(id)) {
                WatchUi.pushView(
                    new NoteView(app, note),
                    new NoteDelegate(app, note, list),
                    WatchUi.SLIDE_LEFT
                );
                return;
            }
        }
    }
}

class NoteView extends WatchUi.View {
    var app as VoicenotesApp;
    var note as Note;
    function initialize(owner as VoicenotesApp, selected as Note) {
        View.initialize();
        app = owner;
        note = selected;
    }
    function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.drawText(
            w / 2,
            h * 0.14,
            Graphics.FONT_SMALL,
            app.noteTitle(note),
            Graphics.TEXT_JUSTIFY_CENTER
        );
        dc.drawText(
            w / 2,
            h * 0.27,
            Graphics.FONT_XTINY,
            app.noteStatus(note) + " · " + note.seconds + "s",
            Graphics.TEXT_JUSTIFY_CENTER
        );
        var playing = app.player != null;
        var cy = h * 0.48;
        var r = w * 0.12;
        dc.setColor(playing ? Graphics.COLOR_GREEN : Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
        dc.fillCircle(w / 2, cy, r);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        if (playing) {
            dc.fillRectangle(w / 2 - r * 0.35, cy - r * 0.35, r * 0.7, r * 0.7);
        } else {
            dc.fillPolygon([
                [w / 2 - r * 0.3, cy - r * 0.45],
                [w / 2 - r * 0.3, cy + r * 0.45],
                [w / 2 + r * 0.45, cy]
            ]);
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var msg = app.upload.message.length() > 0 ? app.upload.message : app.recorder.message;
        dc.drawText(w / 2, h * 0.66, Graphics.FONT_XTINY, msg, Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var hint = System.getDeviceSettings().isTouchScreen
            ? "Swipe left to delete"
            : "MENU: resync / delete";
        dc.drawText(w / 2, h * 0.78, Graphics.FONT_XTINY, hint, Graphics.TEXT_JUSTIFY_CENTER);
    }
}
class NoteDelegate extends WatchUi.BehaviorDelegate {
    var app as VoicenotesApp;
    var note as Note;
    var list as WatchUi.Menu2;
    function initialize(owner as VoicenotesApp, selected as Note, menu as WatchUi.Menu2) {
        BehaviorDelegate.initialize();
        app = owner;
        note = selected;
        list = menu;
    }
    function togglePlay() as Void {
        if (app.player != null) {
            app.stopPlayback();
        } else if (!app.upload.busy) {
            app.upload.message = "";
            app.play(note);
        }
        WatchUi.requestUpdate();
    }
    function onSelect() as Lang.Boolean {
        togglePlay();
        return true;
    }
    function onTap(event as WatchUi.ClickEvent) as Lang.Boolean {
        togglePlay();
        return true;
    }
    function onSwipe(event as WatchUi.SwipeEvent) as Lang.Boolean {
        if (event.getDirection() == WatchUi.SWIPE_LEFT) {
            app.confirmDelete(note, list, 2);
            return true;
        }
        return false;
    }
    function onMenu() as Lang.Boolean {
        showActions();
        return true;
    }
    function onNextPage() as Lang.Boolean {
        showActions();
        return true;
    }
    function onBack() as Lang.Boolean {
        if (app.player != null) {
            app.stopPlayback();
        }
        return false;
    }
    function showActions() as Void {
        if (app.recorder.active) {
            return;
        }
        var menu = new WatchUi.Menu2({ :title => "Note" });
        menu.addItem(
            new WatchUi.MenuItem(app.player != null ? "Stop" : "Play", null, "play", null)
        );
        menu.addItem(new WatchUi.MenuItem("Resync", "Send to all targets", "resync", null));
        menu.addItem(new WatchUi.MenuItem("Delete", "Remove from watch", "delete", null));
        WatchUi.pushView(menu, new ActionsDelegate(app, note, list), WatchUi.SLIDE_UP);
    }
}
class ActionsDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var note as Note;
    var list as WatchUi.Menu2;
    function initialize(owner as VoicenotesApp, selected as Note, menu as WatchUi.Menu2) {
        Menu2InputDelegate.initialize();
        app = owner;
        note = selected;
        list = menu;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if ("delete".equals(id)) {
            app.confirmDelete(note, list, 3);
            return;
        }
        if ("play".equals(id)) {
            if (app.player != null) {
                app.stopPlayback();
            } else if (!app.upload.busy) {
                app.play(note);
            }
        }
        if ("resync".equals(id) && !app.upload.busy && app.player == null) {
            try {
                app.upload.resync(note);
            } catch (e) {
                Log.warn("Queue recording sync", e);
                app.upload.message = "Could not queue sync";
            }
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
class DeleteDelegate extends WatchUi.Menu2InputDelegate {
    var app as VoicenotesApp;
    var note as Note;
    var list as WatchUi.Menu2;
    var depth as Lang.Number;
    function initialize(
        owner as VoicenotesApp,
        selected as Note,
        menu as WatchUi.Menu2,
        count as Lang.Number
    ) {
        Menu2InputDelegate.initialize();
        app = owner;
        note = selected;
        list = menu;
        depth = count;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        if (!"confirm".equals(item.getId()) || !app.isIdle()) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            return;
        }
        app.phoneMessage = "";
        try {
            app.notes.remove(note);
            app.upload.message = "";
            app.recorder.message = "Deleted";
            var index = list.findItemById(note.id);
            if (index >= 0) {
                list.deleteItem(index);
            }
        } catch (e) {
            Log.warn("Delete recording", e);
            app.recorder.message = "Delete failed";
        }
        for (var i = 0; i < depth; i++) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
    }
}
