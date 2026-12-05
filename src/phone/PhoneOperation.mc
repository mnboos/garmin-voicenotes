(:background, :companion)
enum PhoneOperation {
    PHONE_PING = "ping",
    PHONE_PAIR_START = "pair-start",
    PHONE_PAIR_KEY = "pair-key",
    PHONE_NEXT = "next",
    PHONE_READ = "read",
    PHONE_SAVED = "saved",
    PHONE_DELETE = "delete"
}

(:background, :companion)
enum PhoneOutgoingOperation {
    PHONE_SYNC = "sync",
    PHONE_PONG = "pong",
    PHONE_PAIR_UNAVAILABLE = "pair-unavailable",
    PHONE_PAIR_COMMIT = "pair-commit",
    PHONE_PAIR_KEY_REPLY = "pair-key",
    PHONE_OFFER = "offer",
    PHONE_EMPTY = "empty",
    PHONE_MISSING = "missing",
    PHONE_LOCKED = "locked",
    PHONE_BLOCK = "block",
    PHONE_CONFIRMED = "confirmed",
    PHONE_DELETED = "deleted",
    PHONE_ERROR = "error"
}
