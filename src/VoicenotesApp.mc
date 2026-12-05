import Toybox.Application;
import Toybox.Audio;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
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
    (:companion)
    var directSync as DirectPhoneSync? = null;
    (:companion)
    var directProfileReady as Lang.Boolean = false;
    var karooRemote as KarooRemote? = null;
    (:simulatorTest)
    var simulatorTest as SimulatorTest? = null;
    var autoStartPending as Lang.Boolean = false;
    var cleanupTicks as Lang.Number = 0;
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
        startKarooRemote();
        timer = new Timer.Timer();
        timer.start(method(:tick), 1000, true);
        if (self has :saveDemoNote) {
            recorder.message = "START saves sample";
        } else {
            autoStartPending = Settings.readToggle(SETTING_AUTO_RECORD);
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
            Communications.transmit(
                {
                    PHONE_FIELD_VERSION => PhoneSync.PROTOCOL_VERSION,
                    PHONE_FIELD_OPERATION => PHONE_SYNC
                },
                null,
                new PhoneHello(self)
            );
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
    (:companion, :typecheck(disableBackgroundCheck))
    function stopPhoneSync() as Void {
        stopDirectSync();
        if (PhoneSync.enabled() && Settings.backgroundPhoneSync()) {
            Background.registerForPhoneAppMessageEvent();
        }
    }
    // Applies a change to the companion sync setting while the app is open.
    (:companion, :typecheck(disableBackgroundCheck))
    function phoneSyncChanged() as Void {
        if (PhoneSync.enabled()) {
            startPhoneSync();
        } else {
            stopDirectSync();
            Communications.registerForPhoneAppMessages(null);
            phoneMessage = "";
            phoneSyncActive = false;
        }
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function onPhoneMessage(message as Communications.PhoneAppMessage) as Void {
        // The phone retries after capture. Reading the catalogue here can drop microphone audio.
        if (recorder.active || directSync != null) {
            return;
        }
        var request = message.data;
        if (!(request instanceof Lang.Dictionary)) {
            return;
        }
        try {
            var response = answerPhone(PhoneSync.decodeRequest(request));
            if (response != null) {
                Communications.transmit(response, null, new PhoneReply(null));
                if (PHONE_PAIR_KEY_REPLY.equals(response[PHONE_FIELD_OPERATION])) {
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
    // Answers the phone over either link. A deletion waits while a note is open, playing,
    // uploading or awaiting a decision, because those hold the note in memory.
    (:companion, :typecheck(disableBackgroundCheck))
    function answerPhone(request as PhoneRequest?) as PhoneResponse? {
        if (
            request != null &&
            PhoneSync.enabled() &&
            PHONE_DELETE.equals(request.operation) &&
            !(isIdle() && !browsingNotes)
        ) {
            return PhoneSync.busy(request);
        }
        var response = PhoneSync.replyTo(request, pairing);
        if (response != null && PHONE_DELETED.equals(response[PHONE_FIELD_OPERATION])) {
            notes.reload();
        }
        return response;
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function startDirectSync() as Void {
        if (!(Toybox has :BluetoothLowEnergy) || !PhoneSync.enabled()) {
            return;
        }
        if (directSync != null) {
            finishDirectSync("Bluetooth sync stopped");
            return;
        }
        if (pairing != null) {
            pairing.cancel();
        }
        if (karooRemote != null) {
            karooRemote.pause();
        }
        var sync = new DirectPhoneSync(self);
        directSync = sync;
        showPhoneStatus("Looking for Android inbox");
        sync.start();
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function stopDirectSync() as Void {
        var sync = directSync;
        directSync = null;
        if (sync != null) {
            if (pairing != null) {
                pairing.cancel();
            }
            sync.stop();
            // Bluetooth is free again.
            if (karooRemote != null) {
                karooRemote.start();
            }
        }
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function finishDirectSync(status as Lang.String) as Void {
        stopDirectSync();
        showPhoneStatus(status);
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
            Communications.transmit(
                {
                    PHONE_FIELD_VERSION => PhoneSync.PROTOCOL_VERSION,
                    PHONE_FIELD_OPERATION => PHONE_SYNC
                },
                null,
                new PhoneReply(null)
            );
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
        if (karooRemote != null) {
            karooRemote.reportState();
        }
        if (!recorder.active && !recorder.awaitingDecision && player == null && !browsingNotes) {
            upload.tick();
            cleanupTicks = (cleanupTicks + 1) % 60;
            if (cleanupTicks == 1 && !upload.busy) {
                try {
                    notes.removeSynced(Time.now().value());
                } catch (e) {
                    Log.warn("Remove synced notes", e);
                }
            }
        }
        WatchUi.requestUpdate();
    }
    (:typecheck(disableBackgroundCheck))
    function onStop(state as Lang.Dictionary?) as Void {
        if (timer == null) {
            return;
        }
        timer.stop();
        // Before the phone sync stops: that would hand Bluetooth back to the remote.
        stopKarooRemote();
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
    (:typecheck(disableBackgroundCheck))
    function onSettingsChanged() as Void {
        // Only while the app is open; the background service has no UI or recorder.
        if (timer == null) {
            return;
        }
        if ((karooRemote != null) != Settings.readToggle(SETTING_KAROO_REMOTE)) {
            karooRemoteChanged();
        }
        if (self has :companionSettingsChanged) {
            companionSettingsChanged();
        }
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function companionSettingsChanged() as Void {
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
        return !recorder.active && !recorder.awaitingDecision && player == null && !upload.busy;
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
                SETTING_AUTO_RECORD,
                Settings.readToggle(SETTING_AUTO_RECORD),
                null
            )
        );
        addSettingToggle(menu, "Vibrate at start", SETTING_VIBRATE_ON_RECORD);
        addSettingToggle(menu, "Vibrate at end", SETTING_VIBRATE_ON_STOP);
        addSettingToggle(menu, "Sound at start", SETTING_SOUND_ON_START);
        addSettingToggle(menu, "Sound at end", SETTING_SOUND_ON_STOP);
        addSettingToggle(menu, "Auto-save", SETTING_AUTO_SAVE);
        addSettingToggle(menu, "Noise filter", SETTING_NOISE_FILTER);
        menu.addItem(
            new WatchUi.MenuItem(
                "Max length",
                lengthLabel(Settings.maxSeconds()),
                MENU_MAX_LENGTH,
                null
            )
        );
        menu.addItem(
            new WatchUi.ToggleMenuItem(
                "Warn before end",
                "Vibrate 10 s before limit",
                SETTING_WARN_BEFORE_END,
                Settings.readToggle(SETTING_WARN_BEFORE_END),
                null
            )
        );
        if (Toybox has :BluetoothLowEnergy) {
            menu.addItem(
                new WatchUi.ToggleMenuItem(
                    "Karoo remote",
                    "Record from a Karoo button",
                    SETTING_KAROO_REMOTE,
                    Settings.readToggle(SETTING_KAROO_REMOTE),
                    null
                )
            );
        }
        menu.addItem(
            new WatchUi.MenuItem(
                "After sync",
                retentionLabel(Settings.retentionDays()),
                MENU_RETENTION,
                null
            )
        );
        if (self has :phoneSyncChanged) {
            menu.addItem(
                new WatchUi.ToggleMenuItem(
                    "Phone sync",
                    "Send notes to Android",
                    SETTING_PHONE_SYNC,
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
        key as ToggleSetting
    ) as Void {
        menu.addItem(new WatchUi.ToggleMenuItem(label, null, key, Settings.readToggle(key), null));
    }
    const LENGTHS = [10, 30, 60, 120, 300, 600, 1800, 0];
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
        var selected = LENGTHS.indexOf(Settings.maxSeconds());
        var menu = new WatchUi.Menu2({
            :title => "Max length",
            :focus => selected < 0 ? 0 : selected
        });
        for (var i = 0; i < LENGTHS.size(); i++) {
            menu.addItem(new WatchUi.MenuItem(lengthLabel(LENGTHS[i]), null, LENGTHS[i], null));
        }
        WatchUi.pushView(menu, new LengthDelegate(self, parent), WatchUi.SLIDE_UP);
    }
    const RETENTION_PERIODS = [-1, 0, 30];
    function retentionLabel(days as Lang.Number) as Lang.String {
        if (days < 0) {
            return "Keep on watch";
        }
        return days == 0 ? "Delete" : "Delete after " + days + " days";
    }
    (:typecheck(disableBackgroundCheck))
    function showRetention(parent as WatchUi.MenuItem) as Void {
        var selected = RETENTION_PERIODS.indexOf(Settings.retentionDays());
        var menu = new WatchUi.Menu2({
            :title => "After sync",
            :focus => selected < 0 ? 0 : selected
        });
        for (var i = 0; i < RETENTION_PERIODS.size(); i++) {
            var days = RETENTION_PERIODS[i];
            menu.addItem(new WatchUi.MenuItem(retentionLabel(days), null, days, null));
        }
        WatchUi.pushView(menu, new RetentionDelegate(self, parent), WatchUi.SLIDE_UP);
    }
    (:typecheck(disableBackgroundCheck))
    function startKarooRemote() as Void {
        if (
            karooRemote != null ||
            !(Toybox has :BluetoothLowEnergy) ||
            !Settings.readToggle(SETTING_KAROO_REMOTE)
        ) {
            return;
        }
        var remote = new KarooRemote(self);
        karooRemote = remote;
        if (!(self has :directSyncRunning) || !directSyncRunning()) {
            remote.start();
        }
    }
    (:typecheck(disableBackgroundCheck))
    function stopKarooRemote() as Void {
        var remote = karooRemote;
        karooRemote = null;
        if (remote != null) {
            remote.pause();
        }
    }
    (:typecheck(disableBackgroundCheck))
    function karooRemoteChanged() as Void {
        if (Settings.readToggle(SETTING_KAROO_REMOTE)) {
            startKarooRemote();
        } else {
            stopKarooRemote();
        }
        WatchUi.requestUpdate();
    }
    // Direct phone sync owns the single BLE delegate while it runs.
    (:companion)
    function directSyncRunning() as Lang.Boolean {
        return directSync != null;
    }
    // A press of a Karoo button, see KarooWire.
    (:typecheck(disableBackgroundCheck))
    function karooCommand(command as Lang.Number) as Void {
        if (command == KarooWire.COMMAND_TOGGLE) {
            toggle();
        } else if (command == KarooWire.COMMAND_START) {
            if (isIdle()) {
                upload.message = "";
                phoneMessage = "";
                recorder.start();
            }
        } else if (command == KarooWire.COMMAND_STOP) {
            if (recorder.active) {
                recorder.stop();
            } else if (recorder.awaitingDecision) {
                recorder.resolveDraft(true);
            }
        }
        WatchUi.requestUpdate();
    }
    // What the Karoo button shows, see KarooWire.
    (:typecheck(disableBackgroundCheck))
    function karooState() as Lang.Number {
        if (recorder.finishing || recorder.awaitingDecision) {
            return KarooWire.STATE_BUSY;
        }
        return recorder.active ? KarooWire.STATE_ACTIVE : KarooWire.STATE_IDLE;
    }
    (:typecheck(disableBackgroundCheck))
    function toggle() as Void {
        if (player != null) {
            stopPlayback();
            return;
        }
        if (recorder.awaitingDecision) {
            recorder.resolveDraft(true);
        } else if (recorder.active) {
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
            menu.addItem(new WatchUi.MenuItem("Sync now", null, MENU_SYNC_NOW, null));
            if (Toybox has :BluetoothLowEnergy) {
                menu.addItem(
                    new WatchUi.MenuItem("Direct Bluetooth", null, MENU_DIRECT_SYNC, null)
                );
            }
        }
        if (self has :saveDemoNote) {
            menu.addItem(new WatchUi.MenuItem("Save sample WAV", null, MENU_SAVE_SAMPLE, null));
        }
        var hasNotes = false;
        for (var i = notes.items.size() - 1; i >= 0; i--) {
            var n = notes.items[i];
            if (n.isState(NOTE_DELETING)) {
                continue;
            }
            hasNotes = true;
            var duration = n.durationMs;
            var length = duration != null ? (duration / 1000.0).format("%.1f") : n.seconds + ".0";
            menu.addItem(
                new WatchUi.MenuItem(noteTitle(n), noteStatus(n) + " Â· " + length + "s", n.id, null)
            );
        }
        if (!hasNotes) {
            menu.addItem(new WatchUi.MenuItem("No notes yet", null, MENU_EMPTY, null));
        }
        menu.addItem(new WatchUi.MenuItem("Settings", "Recording options", MENU_SETTINGS, null));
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
        var status = upload.status(n, self has :syncNow);
        if (n.isState(NOTE_INTERRUPTED) && n.bytes > 0) {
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
        menu.addItem(new WatchUi.MenuItem("Keep note", null, MENU_KEEP_NOTE, null));
        menu.addItem(new WatchUi.MenuItem("Delete permanently", null, MENU_CONFIRM_DELETE, null));
        WatchUi.pushView(menu, new DeleteDelegate(self, note, list, depth), WatchUi.SLIDE_UP);
    }
}
