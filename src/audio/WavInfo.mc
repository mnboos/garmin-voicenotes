import Toybox.Lang;

class WavInfo {
    var dataOffset as Lang.Number;
    var byteRate as Lang.Number;
    var blockAlign as Lang.Number;

    function initialize(
        offset as Lang.Number,
        rate as Lang.Number,
        alignment as Lang.Number
    ) {
        dataOffset = offset;
        byteRate = rate;
        blockAlign = alignment;
    }
}
