import Toybox.Communications;
import Toybox.Lang;
import Toybox.StringUtil;

(:companion)
enum DirectPhoneFieldTag {
    DIRECT_TAG_OPERATION = 1,
    DIRECT_TAG_REQUEST_ID = 2,
    DIRECT_TAG_NOTE_ID = 3,
    DIRECT_TAG_REQUEST_KEY = 4,
    DIRECT_TAG_OFFSET = 5,
    DIRECT_TAG_SEALED = 6,
    DIRECT_TAG_BYTES = 7,
    DIRECT_TAG_REQUEST_MAC = 8,
    DIRECT_TAG_ENCRYPTED = 9,
    DIRECT_TAG_PAIR_ID = 10,
    DIRECT_TAG_REPLY_KEY = 11,
    DIRECT_TAG_REPLY_MAC = 12,
    DIRECT_TAG_PAIRING = 13,
    DIRECT_TAG_COMMITMENT = 14,
    DIRECT_TAG_PAIRING_PROOF = 15,
    DIRECT_TAG_EXTENSION = 16,
    DIRECT_TAG_CREATED = 17,
    DIRECT_TAG_AUDIO = 18
}

(:companion)
module DirectPhoneWire {
    const SERVICE_UUID = "2a116d01-0494-4b8a-a126-412f525ad1bf";
    const REQUEST_UUID = "2a116d02-0494-4b8a-a126-412f525ad1bf";
    const REPLY_UUID = "2a116d03-0494-4b8a-a126-412f525ad1bf";
    const FRAME_BYTES = 20;
    const FRAME_HEADER_BYTES = 1;
    const IDLE = 0;
    const MORE = 1;
    const LAST = 2;
    const MAX_REQUEST_BYTES = 512;

    const VERSION_BYTES = 1;
    const FIELD_HEADER_BYTES = 3;
    const FIELD_LENGTH_OFFSET = 1;
    const INT32_BYTES = 4;
    const BOOLEAN_BYTES = 1;
    const BOOLEAN_TRUE = 1;
    const BOOLEAN_FALSE = 0;

    // Version byte followed by fields with a one-byte tag and two-byte big-endian length.
    function decode(data as Lang.ByteArray) as PhoneRequest? {
        if (
            data.size() < VERSION_BYTES ||
            data.size() > MAX_REQUEST_BYTES ||
            data[0] != PhoneSync.PROTOCOL_VERSION
        ) {
            return null;
        }
        var fields =
            ({ PHONE_FIELD_VERSION => PhoneSync.PROTOCOL_VERSION }) as
            Lang.Dictionary<PhoneMessageKey, Lang.String or Lang.Number or Lang.Boolean>;
        var offset = VERSION_BYTES;
        while (offset + FIELD_HEADER_BYTES <= data.size()) {
            var tag = data[offset];
            var size = data
                .decodeNumber(Lang.NUMBER_FORMAT_UINT16, {
                    :offset => offset + FIELD_LENGTH_OFFSET,
                    :endianness => Lang.ENDIAN_BIG
                })
                .toNumber();
            offset += FIELD_HEADER_BYTES;
            var key = requestKey(tag);
            if (key == null || fields.hasKey(key) || size == 0 || offset + size > data.size()) {
                return null;
            }
            if (key == PHONE_FIELD_OFFSET || key == PHONE_FIELD_BYTES) {
                if (size != INT32_BYTES) {
                    return null;
                }
                var number = data
                    .decodeNumber(Lang.NUMBER_FORMAT_SINT32, {
                        :offset => offset,
                        :endianness => Lang.ENDIAN_BIG
                    })
                    .toNumber();
                fields[key] = number;
            } else if (key == PHONE_FIELD_SEALED) {
                if (size != BOOLEAN_BYTES || data[offset] > BOOLEAN_TRUE) {
                    return null;
                }
                fields[key] = data[offset] == BOOLEAN_TRUE;
            } else {
                var value = StringUtil.convertEncodedString(data.slice(offset, offset + size), {
                    :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
                    :toRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT
                });
                if (!(value instanceof Lang.String)) {
                    return null;
                }
                fields[key] = value;
            }
            offset += size;
        }
        return offset == data.size() ? PhoneSync.decodeRequest(fields) : null;
    }

    function requestKey(tag as Lang.Number) as PhoneMessageKey? {
        switch (tag) {
            case DIRECT_TAG_OPERATION:
                return PHONE_FIELD_OPERATION;
            case DIRECT_TAG_REQUEST_ID:
                return PHONE_FIELD_REQUEST_ID;
            case DIRECT_TAG_NOTE_ID:
                return PHONE_FIELD_NOTE_ID;
            case DIRECT_TAG_REQUEST_KEY:
                return PHONE_FIELD_KEY;
            case DIRECT_TAG_OFFSET:
                return PHONE_FIELD_OFFSET;
            case DIRECT_TAG_SEALED:
                return PHONE_FIELD_SEALED;
            case DIRECT_TAG_BYTES:
                return PHONE_FIELD_BYTES;
            case DIRECT_TAG_REQUEST_MAC:
                return PHONE_FIELD_MAC;
        }
        return null;
    }

    function encode(reply as PhoneResponse) as Lang.ByteArray {
        var result = []b;
        result.add(PhoneSync.PROTOCOL_VERSION);
        append(result, DIRECT_TAG_OPERATION, reply[PHONE_FIELD_OPERATION]);
        append(result, DIRECT_TAG_REQUEST_ID, reply[PHONE_FIELD_REQUEST_ID]);
        append(result, DIRECT_TAG_NOTE_ID, reply[PHONE_FIELD_NOTE_ID]);
        append(result, DIRECT_TAG_OFFSET, reply[PHONE_FIELD_OFFSET]);
        append(result, DIRECT_TAG_BYTES, reply[PHONE_FIELD_BYTES]);
        append(result, DIRECT_TAG_ENCRYPTED, reply[PHONE_FIELD_ENCRYPTED]);
        append(result, DIRECT_TAG_PAIR_ID, reply[PHONE_FIELD_PAIR_ID]);
        append(result, DIRECT_TAG_REPLY_KEY, reply[PHONE_FIELD_KEY]);
        append(result, DIRECT_TAG_REPLY_MAC, reply[PHONE_FIELD_MAC]);
        append(result, DIRECT_TAG_PAIRING, reply[PHONE_FIELD_PAIRING]);
        append(result, DIRECT_TAG_COMMITMENT, reply[PHONE_FIELD_COMMITMENT]);
        append(result, DIRECT_TAG_PAIRING_PROOF, reply[PHONE_FIELD_PAIRING_PROOF]);
        append(result, DIRECT_TAG_EXTENSION, reply[PHONE_FIELD_EXTENSION]);
        append(result, DIRECT_TAG_CREATED, reply[PHONE_FIELD_CREATED]);
        append(result, DIRECT_TAG_AUDIO, reply[PHONE_FIELD_AUDIO]);
        return result;
    }

    function append(
        result as Lang.ByteArray,
        tag as DirectPhoneFieldTag,
        value as Communications.TransmitType
    ) as Void {
        var bytes;
        if (value instanceof Lang.String) {
            bytes = PhoneCrypto.text(value);
        } else if (value instanceof Lang.ByteArray) {
            bytes = value;
        } else if (value instanceof Lang.Number) {
            bytes = new [INT32_BYTES]b;
            bytes.encodeNumber(value, Lang.NUMBER_FORMAT_SINT32, {
                :offset => 0,
                :endianness => Lang.ENDIAN_BIG
            });
        } else if (value instanceof Lang.Boolean) {
            bytes = new [BOOLEAN_BYTES]b;
            bytes[0] = value ? BOOLEAN_TRUE : BOOLEAN_FALSE;
        } else {
            return;
        }
        var header = new [FIELD_HEADER_BYTES]b;
        header[0] = tag.toNumber();
        header.encodeNumber(bytes.size(), Lang.NUMBER_FORMAT_UINT16, {
            :offset => FIELD_LENGTH_OFFSET,
            :endianness => Lang.ENDIAN_BIG
        });
        result.addAll(header);
        result.addAll(bytes);
    }
}
