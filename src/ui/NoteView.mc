import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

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
            statusLine(),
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
        if (playing) {
            SeekButtons.draw(dc);
            return;
        }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var hint = System.getDeviceSettings().isTouchScreen
            ? "Swipe left to delete"
            : "MENU: resync / delete";
        dc.drawText(w / 2, h * 0.78, Graphics.FONT_XTINY, hint, Graphics.TEXT_JUSTIFY_CENTER);
    }
    function statusLine() as Lang.String {
        var player = app.player;
        if (player != null) {
            return player.positionMs() / 1000 + " / " + player.durationMs / 1000 + " s";
        }
        return app.noteStatus(note) + " · " + note.seconds + "s";
    }
}
