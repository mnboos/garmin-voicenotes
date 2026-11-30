import Toybox.Lang;

(:background)
class NoteFormat {
    var container as Lang.Number;
    var codec as Lang.Number;
    var frequency as Lang.Number;
    var channels as Lang.Number;

    function initialize(
        container as Lang.Number,
        codec as Lang.Number,
        frequency as Lang.Number,
        channels as Lang.Number
    ) {
        self.container = container;
        self.codec = codec;
        self.frequency = frequency;
        self.channels = channels;
    }

    function toArray() as [Lang.Number, Lang.Number, Lang.Number, Lang.Number] {
        return [container, codec, frequency, channels];
    }
}
