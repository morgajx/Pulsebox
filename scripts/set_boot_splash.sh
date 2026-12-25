#!/usr/bin/env bash
#
# set_boot_splash.sh - make the Pi boot straight into the PulseBox splash.
#
# Replaces the Plymouth boot splash with the PulseBox image, quiets the
# firmware rainbow and boot text, and points the desktop wallpaper at the
# same image so the brief moment of desktop before PulseBox launches shows
# the splash instead of the stock Raspberry Pi wallpaper.
#
# Usage:
#   sudo ./scripts/set_boot_splash.sh [path-to-image.png]
#
# Defaults to assets/boot-splash.png in the repo. A backup of the original
# Plymouth splash is kept at splash.png.bak; boot-config edits are additive
# and marked with a "# PulseBox" comment so they are easy to find and undo.
#
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "This needs root. Re-run with: sudo $0 $*" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
IMG="${1:-$REPO_DIR/assets/boot-splash.png}"

if [ ! -f "$IMG" ]; then
    echo "Splash image not found: $IMG" >&2
    exit 1
fi

echo "== PulseBox boot splash =="
echo "Using image: $IMG"

# 1. Plymouth boot splash ----------------------------------------------------
THEME_DIR=/usr/share/plymouth/themes/pix
THEME="$THEME_DIR/splash.png"
if [ -d "$THEME_DIR" ]; then
    [ -f "$THEME.bak" ] || cp "$THEME" "$THEME.bak" 2>/dev/null || true
    cp "$IMG" "$THEME"
    echo "  splash  -> $THEME (backup: $THEME.bak)"
    # The splash only runs from an initramfs if one is configured; rebuild it
    # when present. Both commands are no-ops / harmless on a Pi without one.
    plymouth-set-default-theme -R pix >/dev/null 2>&1 \
        || update-initramfs -u >/dev/null 2>&1 \
        || true
else
    echo "  WARNING: Plymouth 'pix' theme not found - skipping splash image." >&2
fi

# 2. Quiet the firmware rainbow and boot text --------------------------------
BOOT=/boot/firmware
[ -f "$BOOT/config.txt" ] || BOOT=/boot

CFG="$BOOT/config.txt"
if [ -f "$CFG" ]; then
    if ! grep -q '^disable_splash=1' "$CFG"; then
        printf '\n# PulseBox: hide the rainbow splash\ndisable_splash=1\n' >> "$CFG"
        echo "  config  -> added disable_splash=1 ($CFG)"
    else
        echo "  config  -> disable_splash=1 already set"
    fi
fi

CMD="$BOOT/cmdline.txt"
if [ -f "$CMD" ]; then
    # cmdline.txt must stay a single line; append any missing tokens.
    line="$(head -n1 "$CMD")"
    for tok in quiet splash plymouth.ignore-serial-consoles; do
        case " $line " in
            *" $tok "*) ;;
            *) line="$line $tok" ;;
        esac
    done
    echo "$line" > "$CMD"
    echo "  cmdline -> ensured 'quiet splash' ($CMD)"
fi

# 3. Desktop wallpaper (hide the pre-launch desktop flash) -------------------
USER_NAME="${SUDO_USER:-$(logname 2>/dev/null || true)}"
if [ -n "${USER_NAME:-}" ] && [ "$USER_NAME" != "root" ]; then
    USER_HOME="$(getent passwd "$USER_NAME" | cut -d: -f6)"
    WALL="$THEME"   # same image, stable system path
    CONF_DIR="$USER_HOME/.config/pcmanfm/LXDE-pi"
    CONF="$CONF_DIR/desktop-items-0.conf"

    install -d -o "$USER_NAME" -g "$USER_NAME" "$CONF_DIR"
    [ -f "$CONF" ] || printf '[*]\n' > "$CONF"

    set_key() {   # key value
        if grep -q "^$1=" "$CONF"; then
            sed -i "s|^$1=.*|$1=$2|" "$CONF"
        else
            printf '%s=%s\n' "$1" "$2" >> "$CONF"
        fi
    }
    set_key wallpaper_mode fit
    set_key wallpaper "$WALL"
    set_key desktop_bg '#000000'
    chown "$USER_NAME:$USER_NAME" "$CONF"
    echo "  desktop -> wallpaper set for $USER_NAME"

    # Apply live too, if a desktop session is up (best effort).
    sudo -u "$USER_NAME" pcmanfm --set-wallpaper "$WALL" --wallpaper-mode=fit \
        >/dev/null 2>&1 || true
else
    echo "  desktop -> no non-root user detected; skipped wallpaper" >&2
fi

echo
echo "Done. Reboot to see it:  sudo reboot"
echo "To undo: restore $THEME.bak and remove the '# PulseBox' lines in $CFG / the tokens in $CMD."
