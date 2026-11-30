import Toybox.Lang;

(:background)
module FieldDecode {
    function string(value as Lang.Object?) as Lang.String? {
        return value instanceof Lang.String ? value : null;
    }

    function number(value as Lang.Object?) as Lang.Number? {
        return value instanceof Lang.Number ? value : null;
    }
}
