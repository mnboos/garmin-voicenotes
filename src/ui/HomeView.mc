import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.WatchUi;

class HomeView extends WatchUi.View {
    var app as VoicenotesApp;
    var startButtonAngle as Lang.Float? = null;
    var startButtonX as Lang.Float? = null;
    var startButtonY as Lang.Float? = null;
    var bottomLeftAngle as Lang.Float? = null;
    function initialize(owner as VoicenotesApp) {
        View.initialize();
        app = owner;
        var hint = WatchUi.loadResource(Rez.JsonData.StartButton);
        if (!(hint instanceof Lang.Dictionary)) {
            return;
        }
        var leftDegrees = hint["bottomLeftAngleDegrees"];
        if (leftDegrees instanceof Lang.Number || leftDegrees instanceof Lang.Float) {
            bottomLeftAngle = leftDegrees.toFloat();
        }
        var degrees = hint["angleDegrees"];
        if (degrees instanceof Lang.Number || degrees instanceof Lang.Float) {
            startButtonAngle = degrees.toFloat();
            return;
        }
        var x = hint["x"];
        var y = hint["y"];
        if (
            (x instanceof Lang.Number || x instanceof Lang.Float) &&
            (y instanceof Lang.Number || y instanceof Lang.Float)
        ) {
            startButtonX = x.toFloat();
            startButtonY = y.toFloat();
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
                RecordButton.name() + ": Save",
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
        if (app.recorder.report.visible && !app.recorder.active && app.player == null) {
            drawReport(dc);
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
        var status = app.notes.loaded ? app.notes.items.size() + " notes" : "";
        if (app.recorder.active && app.recorder.note != null) {
            status =
                (app.recorder.elapsedMs() / 1000.0).format("%.1f") +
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
    // Stays until the next recording, so sync messages cannot replace it.
    function drawReport(dc as Graphics.Dc) as Void {
        var font = Graphics.FONT_XTINY;
        var width = (dc.getWidth() * 0.76).toNumber();
        var height = (dc.getHeight() * 0.62).toNumber();
        var text = Graphics.fitTextToArea(app.recorder.report.text(), font, width, height, true);
        if (text != null) {
            dc.drawText(
                dc.getWidth() / 2,
                dc.getHeight() * 0.57,
                font,
                text,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        }
    }
    function statusMessage() as Lang.String {
        if (!app.recorder.active && app.upload.message.length() > 0) {
            return app.upload.message;
        }
        if (app.isIdle() && app.phoneMessage.length() > 0) {
            return app.phoneMessage;
        }
        return app.recorder.message;
    }
    function buttonAngle(centerX as Lang.Float, centerY as Lang.Float) as Lang.Float? {
        if (RecordButton.bottomLeft()) {
            if (bottomLeftAngle != null) {
                return (bottomLeftAngle * Math.PI) / 180.0;
            }
            if (
                Rez.Styles has :system_loc__hint_button_left_bottom &&
                Rez.Styles.system_loc__hint_button_left_bottom has :x
            ) {
                var x = Rez.Styles.system_loc__hint_button_left_bottom.x;
                var y = Rez.Styles.system_loc__hint_button_left_bottom.y;
                if (
                    (x instanceof Lang.Number || x instanceof Lang.Float) &&
                    (y instanceof Lang.Number || y instanceof Lang.Float)
                ) {
                    return hintButtonAngle(centerX, centerY, x, y);
                }
            }
            return (210 * Math.PI) / 180.0;
        }
        if (startButtonAngle != null) {
            return (startButtonAngle * Math.PI) / 180.0;
        }
        var buttonX;
        var buttonY;
        if (startButtonX != null && startButtonY != null) {
            buttonX = startButtonX;
            buttonY = startButtonY;
        } else {
            if (!(Rez.Styles.system_loc__hint_button_right_top has :x)) {
                return null;
            }
            buttonX = Rez.Styles.system_loc__hint_button_right_top.x;
            buttonY = Rez.Styles.system_loc__hint_button_right_top.y + 18;
        }
        return Math.atan2(centerY - buttonY, buttonX - centerX).toFloat();
    }
    function hintButtonAngle(
        centerX as Lang.Float,
        centerY as Lang.Float,
        buttonX as Lang.Number or Lang.Float,
        buttonY as Lang.Number or Lang.Float
    ) as Lang.Float {
        return Math.atan2(centerY - (buttonY + 18), buttonX - centerX).toFloat();
    }
    function drawButtonHint(dc as Graphics.Dc) as Void {
        var centerX = dc.getWidth() / 2.0;
        var centerY = dc.getHeight() / 2.0;
        var angle = buttonAngle(centerX, centerY);
        if (angle == null) {
            return;
        }
        var left = Math.cos(angle) < 0;
        var slope = -Math.tan(angle);
        var x = left ? 24 : dc.getWidth() - 24;
        var y = centerY + (x - centerX) * slope;
        var stopping = app.recorder.active || app.player != null;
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
            var edge = left ? strokeWidth / 2 : dc.getWidth() - strokeWidth / 2;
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
