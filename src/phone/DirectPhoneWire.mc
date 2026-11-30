import Toybox.Communications;
import Toybox.Lang;
import Toybox.StringUtil;

(:companion)
module DirectPhoneWire {
    const SERVICE_UUID = "2a116d01-0494-4b8a-a126-412f525ad1bf";
    const REQUEST_UUID = "2a116d02-0494-4b8a-a126-412f525ad1bf";
    const REPLY_UUID = "2a116d03-0494-4b8a-a126-412f525ad1bf";
    const FRAME_BYTES = 20;
    const MORE = 1;
    const LAST = 2;
    const MAX_REQUEST_BYTES = 512;

    // Version byte followed by fields with a one-byte tag and two-byte big-endian length.
    function decode(data as Lang.ByteArray) as PhoneResponse? {
        if (data.size() < 1 || data[0] != 1) {
            return null;
        }
        var request = { "v" => 1 } as PhoneResponse;
        var offset = 1;
        while (offset + 3 <= data.size()) {
            var tag = data[offset];
            var size = (data[offset + 1] << 8) | data[offset + 2];
            offset += 3;
            if (size == 0 || offset + size > data.size()) {
                return null;
            }
            if (tag == 5 || tag == 7) {
                var numericKey = tag == 5 ? "offset" : "bytes";
                if (size != 4 || request.hasKey(numericKey)) {
                    return null;
                }
                var number = data.decodeNumber(Lang.NUMBER_FORMAT_SINT32, {
                    :offset => offset, :endianness => Lang.ENDIAN_BIG
                });
                request[numericKey] = number;
            } else if (tag == 6) {
                if (size != 1 || data[offset] > 1 || request.hasKey("sealed")) {
                    return null;
                }
                request["sealed"] = data[offset] == 1;
            } else {
                var key = requestKey(tag);
                if (key == null || request.hasKey(key)) {
                    return null;
                }
                var value = StringUtil.convertEncodedString(data.slice(offset, offset + size), {
                    :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
                    :toRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT
                });
                if (!(value instanceof Lang.String)) {
                    return null;
                }
                request[key] = value;
            }
            offset += size;
        }
        return offset == data.size() ? request : null;
    }

    function requestKey(tag as Lang.Number) as Lang.String? {
        switch (tag) {
            case 1: return "op";
            case 2: return "rid";
            case 3: return "id";
            case 4: return "key";
            case 8: return "mac";
        }
        return null;
    }

    function encode(reply as PhoneResponse) as Lang.ByteArray {
        var result = [1]b;
        append(result, 1, reply["op"]);
        append(result, 2, reply["rid"]);
        append(result, 3, reply["id"]);
        append(result, 5, reply["offset"]);
        append(result, 7, reply["bytes"]);
        append(result, 9, reply["e2e"]);
        append(result, 10, reply["pair"]);
        append(result, 11, reply["key"]);
        append(result, 12, reply["mac"]);
        append(result, 13, reply["pairing"]);
        append(result, 14, reply["commit"]);
        append(result, 15, reply["tag"]);
        append(result, 16, reply["ext"]);
        append(result, 17, reply["created"]);
        append(result, 18, reply["data"]);
        return result;
    }

    function append(
        result as Lang.ByteArray,
        tag as Lang.Number,
        value as Communications.TransmitType
    ) as Void {
        var bytes;
        if (value instanceof Lang.String) {
            bytes = PhoneCrypto.text(value);
        } else if (value instanceof Lang.ByteArray) {
            bytes = value;
        } else if (value instanceof Lang.Number) {
            bytes = [0, 0, 0, 0]b;
            bytes.encodeNumber(value, Lang.NUMBER_FORMAT_SINT32, {
                :offset => 0, :endianness => Lang.ENDIAN_BIG
            });
        } else if (value instanceof Lang.Boolean) {
            bytes = [0]b;
            bytes[0] = value ? 1 : 0;
        } else {
            return;
        }
        result.add(tag);
        result.add(bytes.size() >> 8);
        result.add(bytes.size() & 255);
        result.addAll(bytes);
    }
}
