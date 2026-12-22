import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;

// Seek labels shown while a note plays. Positions are fractions of the screen size.
module SeekButtons {
    const STEP_MS = 5000;
    const FORWARD_LABEL = "+5s";
    const BACK_LABEL = "-5s";

    // Five-button watches have UP at the middle left and DOWN at the lower left.
    const UP_DEGREES = 180;
    const DOWN_DEGREES = 210;
    const KEY_X = 0.14;
    const UP_Y = 0.5;
    const DOWN_X = 0.17;
    const DOWN_Y = 0.69;
    const KEY_ZONE_RIGHT = 0.33;
    const KEY_ZONE_TOP = 0.36;
    const KEY_ZONE_SPLIT = 0.6;
    const KEY_ZONE_BOTTOM = 0.85;

    const TOUCH_Y = 0.48;
    const TOUCH_BACK_X = 0.2;
    const TOUCH_FORWARD_X = 0.8;
    const TOUCH_BACK_RIGHT = 0.36;
    const TOUCH_FORWARD_LEFT = 0.64;
    const TOUCH_TOP = 0.35;
    const TOUCH_BOTTOM = 0.63;

    function besideKeys() as Lang.Boolean {
        var needed = System.BUTTON_INPUT_UP | System.BUTTON_INPUT_DOWN;
        return (System.getDeviceSettings().inputButtons & needed) == needed;
    }

    // Returns 0 outside both labels.
    function deltaAt(x as Lang.Float, y as Lang.Float, keys as Lang.Boolean) as Lang.Number {
        if (keys) {
            if (x > KEY_ZONE_RIGHT || y < KEY_ZONE_TOP || y > KEY_ZONE_BOTTOM) {
                return 0;
            }
            return y < KEY_ZONE_SPLIT ? STEP_MS : -STEP_MS;
        }
        if (y < TOUCH_TOP || y > TOUCH_BOTTOM) {
            return 0;
        }
        if (x < TOUCH_BACK_RIGHT) {
            return -STEP_MS;
        }
        return x > TOUCH_FORWARD_LEFT ? STEP_MS : 0;
    }

    function draw(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        if (!besideKeys()) {
            drawLabel(dc, BACK_LABEL, TOUCH_BACK_X, TOUCH_Y);
            drawLabel(dc, FORWARD_LABEL, TOUCH_FORWARD_X, TOUCH_Y);
            return;
        }
        drawLabel(dc, FORWARD_LABEL, KEY_X, UP_Y);
        drawLabel(dc, BACK_LABEL, DOWN_X, DOWN_Y);
        if (System.getDeviceSettings().screenShape == System.SCREEN_SHAPE_ROUND) {
            drawKeyMark(dc, UP_DEGREES);
            drawKeyMark(dc, DOWN_DEGREES);
        }
    }

    function drawLabel(
        dc as Graphics.Dc,
        label as Lang.String,
        x as Lang.Float,
        y as Lang.Float
    ) as Void {
        dc.drawText(
            dc.getWidth() * x,
            dc.getHeight() * y,
            Graphics.FONT_XTINY,
            label,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    function drawKeyMark(dc as Graphics.Dc, degrees as Lang.Number) as Void {
        var stroke = 4;
        var center = dc.getWidth() / 2;
        dc.setPenWidth(stroke);
        dc.drawArc(
            center,
            dc.getHeight() / 2,
            center - stroke / 2,
            Graphics.ARC_COUNTER_CLOCKWISE,
            degrees - 5,
            degrees + 5
        );
        dc.setPenWidth(1);
    }
}
