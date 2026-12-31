#!/usr/bin/env bash
# Send keys to the simulator window, or use the adb Connection menu with adb-start and adb-release.
set -euo pipefail

window=$(timeout 10 xdotool search --sync --onlyvisible --name \
    'CIQ Simulator|Connect IQ( Device)? Simulator' | head -n 1)

dismiss_dialogs() {
    for ((attempt = 0; attempt < 20; attempt++)); do
        found=false
        for dialog in $(xdotool search --onlyvisible --class '[Ss]imulator' || true); do
            if xprop -id "$dialog" _NET_WM_WINDOW_TYPE 2>/dev/null |
                grep -q '_NET_WM_WINDOW_TYPE_DIALOG'; then
                found=true
                xdotool windowfocus --sync "$dialog" key Return || true
            fi
        done
        if ! $found; then return 0; fi
        sleep 0.1
    done
    echo 'The simulator information dialog did not close.' >&2
    return 1
}

viewable_windows() {
    xwininfo -root -children | awk '/^ +0x/ { print $1 }' | while read -r id; do
        if xwininfo -id "$id" 2>/dev/null | grep -q 'Map State: IsViewable'; then echo "$id"; fi
    done | sort
}

# A running app takes the simulator's keyboard shortcuts, so click the menu instead.
# The positions fit the menu bar with the image's DejaVu font.
adb_menu() {
    local row=$1 before popup=''
    before=$(viewable_windows)
    xdotool mousemove --window "$window" 340 12 click 1
    for ((attempt = 0; attempt < 30; attempt++)); do
        popup=$(comm -13 <(printf '%s\n' "$before") <(viewable_windows) | head -n 1)
        if [[ -n "$popup" ]]; then break; fi
        sleep 0.1
    done
    if [[ -z "$popup" ]]; then
        echo 'The adb Connection menu did not open.' >&2
        return 1
    fi
    xdotool mousemove --window "$popup" 40 $((12 + 25 * row)) click 1
    sleep 0.3
    # A disabled item leaves the menu open. The open menu holds the keyboard, so Escape reaches only the menu.
    if xwininfo -id "$popup" 2>/dev/null | grep -q 'Map State: IsViewable'; then
        xdotool key Escape
    fi
}

dismiss_dialogs
for key in "$@"; do
    case "$key" in
        adb-start) adb_menu 0 ;;
        adb-release) adb_menu 1 ;;
        *) xdotool windowfocus --sync "$window" key --clearmodifiers "$key" ;;
    esac
    sleep 0.2
    dismiss_dialogs
done
