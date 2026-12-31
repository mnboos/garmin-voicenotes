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
    var karooProfileReady as Lang.Boolean = false;
    (:simulatorTest)
    var simulatorTest as SimulatorTest? = null;
    var autoStartPending as Lang.Boolean = false;
    var cleanupTicks as Lang.Number = 50;
    function initialize() {
        AppBase.initialize();
    }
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
        timer.start(method(:loadNotes), 50, false);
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
        if ("Phone: waiting".equals(phoneMessage)) {
            showPhoneStatus(ok ? "Phone: link OK" : "Phone: link failed");
        }
    }
    (:companion, :typecheck(disableBackgroundCheck))
    function showPhoneStatus(text as Lang.String) as Void {
        if (isIdle()) {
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
                var status = PhoneStatus.text(response, notes.list());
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
        var sync = new DirectPhoneSync(self);
        directSync = sync;
        updateKarooRemote();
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
            updateKarooRemote();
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
    function loadNotes() as Void {
        recorder.restoreDraft();
        var clock = timer;
        if (clock != null) {
            clock.start(method(:tick), 1000, true);
        }
        updateKarooRemote();
        WatchUi.requestUpdate();
    }
    (:typecheck(disableBackgroundCheck))
    function tick() as Void {
        recorder.restoreDraft();
        if (self has :tickSimulatorTest) {
            tickSimulatorTest();
        }
        recorder.tick();
        if (karooRemote != null) {
            karooRemote.tick();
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
        timer = null;
        updateKarooRemote();
        recorder.shutdown();
        Audio.Output.stop();
        if (self has :stopPhoneSync) {
            stopPhoneSync();
        }
        if (self has :stopSimulatorTest) {
            stopSimulatorTest();
        }
        if (SyncTargets.hasPending(notes.list())) {
            Background.registerForTemporalEvent(new Time.Duration(300));
        }
    }
    (:typecheck(disableBackgroundCheck))
    function onSettingsChanged() as Void {
        // Only while the app is open; the background service has no UI or recorder.
        if (timer == null) {
            return;
        }
        updateKarooRemote();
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
            Audio.Output.registerStateChangeHandler(method(:playbackState));
            playFrom(note, AudioSeek.beginning(), AudioSeek.durationMs(note));
            recorder.message = "Playing note";
        } catch (e) {
            Log.warn("Play recording", e);
            player = null;
            recorder.message = "Playback unavailable";
        }
    }
    (:typecheck(disableBackgroundCheck))
    function playFrom(note as Note, start as PlaybackStart, durationMs as Lang.Number) as Void {
        // Playing over a running Opus stream can hang while its decoder waits for data.
        Audio.Output.stop();
        var source = new NoteAudio(notes, note, self, start, durationMs);
        player = source;
        Audio.Output.play(source, null);
    }
    (:typecheck(disableBackgroundCheck))
    function seekBy(deltaMs as Lang.Number) as Void {
        var current = player;
        if (current == null) {
            return;
        }
        var target = AudioSeek.targetMs(current.positionMs(), deltaMs, current.durationMs);
        if (target >= current.durationMs) {
            stopPlayback();
            recorder.message = "Playback finished";
            return;
        }
        try {
            var start = AudioSeek.locate(current.note, target, current.chunk);
            if (start == null) {
                Log.warn("Seek recording", "position not found");
                recorder.message = "Cannot skip in this note";
                return;
            }
            playFrom(current.note, start, current.durationMs);
        } catch (e) {
            Log.warn("Seek recording", e);
            stopPlayback();
            recorder.message = "Playback unavailable";
        }
    }
    (:typecheck(disableBackgroundCheck))
    function playbackState(state as Audio.Output.PlaybackState) as Void {
        var current = player;
        if (state == Audio.Output.PLAYBACK_PLAYING && current != null) {
            current.started = true;
        }
        // Seeking replaces the stream. The old stream reports its stop after the new one began.
        if (
            state == Audio.Output.PLAYBACK_STOPPED &&
            current != null &&
            (!current.started || Audio.Output.getState() == Audio.Output.PLAYBACK_PLAYING)
        ) {
            return;
        }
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
        recorder.restoreDraft();
        if (isIdle()) {
            phoneMessage = "";
            recorder.start();
        }
    }
    (:typecheck(disableBackgroundCheck))
    function showSettings() as Void {
        if (!isIdle()) {
            return;
        }
        var menu = new WatchUi.Menu2({ :title => "Settings" });
        menu.addItem(
            new WatchUi.MenuItem("Recording", "Length, auto-record", MENU_GROUP_RECORDING, null)
        );
        menu.addItem(new WatchUi.MenuItem("Alerts", "Vibration, sound", MENU_GROUP_ALERTS, null));
        menu.addItem(new WatchUi.MenuItem("Sync", "Phone, cleanup", MENU_GROUP_SYNC, null));
        WatchUi.pushView(menu, new SettingsGroupDelegate(self), WatchUi.SLIDE_UP);
    }
    (:typecheck(disableBackgroundCheck))
    function showRecordingSettings() as Void {
        var menu = new WatchUi.Menu2({ :title => "Recording" });
        menu.addItem(
            new WatchUi.ToggleMenuItem(
                "Auto-record",
                "Start when app opens",
                SETTING_AUTO_RECORD,
                Settings.readToggle(SETTING_AUTO_RECORD),
                null
            )
        );
        addSettingToggle(menu, "Auto-save", SETTING_AUTO_SAVE);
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
        addSettingToggle(menu, "Noise filter", SETTING_NOISE_FILTER);
        if (RecordButton.bottomLeftAvailable()) {
            menu.addItem(
                new WatchUi.MenuItem(
                    "Record button",
                    RecordButton.label(Settings.recordButton()),
                    MENU_RECORD_BUTTON,
                    null
                )
            );
        }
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
        WatchUi.pushView(menu, new SettingsDelegate(self), WatchUi.SLIDE_LEFT);
    }
    (:typecheck(disableBackgroundCheck))
    function showAlertSettings() as Void {
        var menu = new WatchUi.Menu2({ :title => "Alerts" });
        addSettingToggle(menu, "Vibrate at start", SETTING_VIBRATE_ON_RECORD);
        addSettingToggle(menu, "Vibrate at end", SETTING_VIBRATE_ON_STOP);
        addSettingToggle(menu, "Sound at start", SETTING_SOUND_ON_START);
        addSettingToggle(menu, "Sound at end", SETTING_SOUND_ON_STOP);
        WatchUi.pushView(menu, new SettingsDelegate(self), WatchUi.SLIDE_LEFT);
    }
    (:typecheck(disableBackgroundCheck))
    function showSyncSettings() as Void {
        var menu = new WatchUi.Menu2({ :title => "Sync" });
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
        menu.addItem(
            new WatchUi.MenuItem(
                "After sync",
                retentionLabel(Settings.retentionDays()),
                MENU_RETENTION,
                null
            )
        );
        WatchUi.pushView(menu, new SettingsDelegate(self), WatchUi.SLIDE_LEFT);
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
    function updateKarooRemote() as Void {
        var remote = karooRemote;
        if (
            timer == null ||
            !(Toybox has :BluetoothLowEnergy) ||
            !Settings.readToggle(SETTING_KAROO_REMOTE)
        ) {
            karooRemote = null;
            if (remote != null) {
                remote.pause();
            }
        } else {
            if (remote == null) {
                remote = new KarooRemote(self);
                karooRemote = remote;
            }
            // Only one delegate can use Bluetooth.
            if (self has :directSync && directSync != null) {
                remote.pause();
            } else {
                remote.start();
            }
        }
        WatchUi.requestUpdate();
    }
    (:typecheck(disableBackgroundCheck))
    function karooCommand(command as KarooCommand) as Void {
        recorder.restoreDraft();
        switch (command) {
            case KAROO_TOGGLE:
                toggle();
                break;
            case KAROO_START:
                if (isIdle()) {
                    startRecording();
                }
                break;
            case KAROO_STOP:
                if (recorder.active) {
                    recorder.stop();
                } else if (recorder.awaitingDecision) {
                    recorder.resolveDraft(true);
                }
                break;
        }
        WatchUi.requestUpdate();
    }
    (:typecheck(disableBackgroundCheck))
    function karooState() as KarooRecordingState {
        if (recorder.finishing || recorder.awaitingDecision) {
            return KAROO_BUSY;
        }
        return recorder.active ? KAROO_RECORDING : KAROO_IDLE;
    }
    (:typecheck(disableBackgroundCheck))
    function toggle() as Void {
        recorder.restoreDraft();
        if (player != null) {
            stopPlayback();
            return;
        }
        if (recorder.awaitingDecision) {
            recorder.resolveDraft(true);
        } else if (recorder.active) {
            recorder.stop();
        } else if (!upload.busy) {
            startRecording();
        }
    }
    (:typecheck(disableBackgroundCheck))
    private function startRecording() as Void {
        upload.message = "";
        phoneMessage = "";
        recorder.start();
    }
    (:typecheck(disableBackgroundCheck))
    function showNotes() as Void {
        recorder.restoreDraft();
        if (!isIdle()) {
            return;
        }
        var menu = new WatchUi.Menu2({ :title => "Saved notes" });
        if (self has :syncNow && phoneSyncActive) {
            var via = Toybox has :BluetoothLowEnergy ? "Phone / Bluetooth" : null;
            menu.addItem(new WatchUi.MenuItem("Sync", via, MENU_SYNC, null));
        }
        if (self has :saveDemoNote) {
            menu.addItem(new WatchUi.MenuItem("Save sample WAV", null, MENU_SAVE_SAMPLE, null));
        }
        var hasNotes = false;
        var items = notes.list();
        for (var i = items.size() - 1; i >= 0; i--) {
            var n = items[i];
            if (n.isState(NOTE_DELETING)) {
                continue;
            }
            hasNotes = true;
            var duration = n.durationMs;
            var length = duration != null ? (duration / 1000.0).format("%.1f") : n.seconds + ".0";
            menu.addItem(
                new WatchUi.MenuItem(noteTitle(n), noteStatus(n) + " · " + length + "s", n.id, null)
            );
        }
        if (!hasNotes) {
            menu.addItem(new WatchUi.MenuItem("No notes yet", null, MENU_EMPTY, null));
        }
        if ((System.getDeviceSettings().inputButtons & System.BUTTON_INPUT_MENU) == 0) {
            menu.addItem(new WatchUi.MenuItem("Settings", null, MENU_SETTINGS, null));
        }
        browsingNotes = true;
        WatchUi.pushView(menu, new NotesDelegate(self, menu), WatchUi.SLIDE_UP);
    }
    (:typecheck(disableBackgroundCheck))
    function showSync() as Void {
        var menu = new WatchUi.Menu2({ :title => "Sync" });
        menu.addItem(
            new WatchUi.MenuItem("Sync now", "Through Garmin Connect", MENU_SYNC_NOW, null)
        );
        menu.addItem(
            new WatchUi.MenuItem("Direct Bluetooth", "To the companion app", MENU_DIRECT_SYNC, null)
        );
        WatchUi.pushView(menu, new SyncDelegate(self), WatchUi.SLIDE_LEFT);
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
