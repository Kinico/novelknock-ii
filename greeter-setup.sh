#!/usr/bin/env bash
# NovelKnock login screen: ii's lock screen look as your real login screen (greetd + Quickshell).
#   bash greeter-setup.sh             install or update it, then asks before switching from SDDM
#   bash greeter-setup.sh --preview   show it on your desktop first (does not log anyone in, Esc closes)
#   bash greeter-setup.sh --off       go back to the SDDM login screen
#   bash greeter-setup.sh --only HDMI-A-1   show the login box on that monitor only (others show the wallpaper)
#   bash greeter-setup.sh --all-monitors    undo --only
# If it ever fails at boot: press Ctrl+Alt+F3, log in, run: bash ~/Documents/novelknock-ii/greeter-setup.sh --off
cd "$(dirname "$0")" || exit 1
REPO="$(pwd)"
G=/etc/greetd/nk-greeter
GH=/var/lib/nk-greeter
ME="${SUDO_USER:-$USER}"
CFG="$HOME/.config"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

case "$1" in
    --off)
        say "Switching back to SDDM"
        sudo systemctl disable greetd 2>/dev/null
        sudo systemctl enable -f sddm && echo "Done. The SDDM login screen is back from the next boot."
        exit 0
        ;;
    --preview)
        if [ -f "$G/shell.qml" ]; then exec qs -p "$G/shell.qml"; fi
        echo "Not installed yet, run: bash greeter-setup.sh"
        exit 1
        ;;
esac

ONLY=""
[ -f "$G/only" ] && ONLY="$(cat "$G/only")"
case "$1" in
    --only) ONLY="$2"; [ -n "$ONLY" ] || { echo "usage: bash greeter-setup.sh --only HDMI-A-1"; exit 1; } ;;
    --all-monitors) ONLY="" ;;
esac

say "Installing greetd and cage"
sudo pacman -S --needed --noconfirm greetd cage || exit 1
if [ -n "$ONLY" ]; then
    say "Installing sway (used to show the login screen on $ONLY only)"
    sudo pacman -S --needed --noconfirm sway swaybg || exit 1
fi

say "Copying the login screen"
sudo mkdir -p "$G"
sudo cp "$REPO/greeter/shell.qml" "$G/shell.qml"
sudo install -m 755 "$REPO/greeter/start-sway.sh" "$G/start-sway.sh"
if [ -n "$ONLY" ]; then echo "$ONLY" | sudo tee "$G/only" >/dev/null; else sudo rm -f "$G/only"; fi
echo "$ME" | sudo tee "$G/user" >/dev/null

# ii's Material shapes (the colorful password characters), copied from your ii config
SH="$CFG/quickshell/ii/modules/common/widgets"
if [ -d "$SH/shapes" ] && [ -f "$SH/MaterialShape.qml" ]; then
    sudo rm -rf "$G/shapes"
    sudo cp -r "$SH/shapes" "$G/shapes"
    sed 's|^import qs.modules.common.widgets.shapes$|import "shapes"|' "$SH/MaterialShape.qml" | sudo tee "$G/MaterialShape.qml" >/dev/null
else
    echo "Could not find ii's shape files in $SH, the login screen needs them for the password shapes." >&2
fi

# your rice colors and fonts, so it matches the lock screen
colors="${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/user/generated/colors.json"
[ -f "$colors" ] && sudo cp "$colors" "$G/colors.json"
python3 - "$CFG/illogical-impulse/config.json" <<'PY' | sudo tee "$G/fonts.json" >/dev/null
import json, sys
try:
    f = json.load(open(sys.argv[1])).get("appearance", {}).get("fonts", {})
except Exception:
    f = {}
print(json.dumps({"main": f.get("main", "Rubik"), "title": f.get("title", f.get("main", "Rubik"))}))
PY

# background: the picked wallpaper picture, or the one the SDDM setup used
wp="$(python3 -c "import json,os;print(json.load(open(os.path.expanduser('~/.config/illogical-impulse/config.json'))).get('background',{}).get('wallpaperPath',''))" 2>/dev/null)"
case "${wp,,}" in *.png|*.jpg|*.jpeg|*.webp) ;; *) wp="" ;; esac
[ -f "$wp" ] || wp="$(ls /usr/share/sddm/themes/breeze/nk-background.* 2>/dev/null | head -1)"
if [ -f "$wp" ]; then
    sudo cp "$wp" "$G/background"
else
    echo "No wallpaper picture found, the login screen will be plain black (pick one with Super+Z and run this again)."
fi
sudo chmod -R a+rX "$G"

# the greeter user needs a home for Quickshell's cache
sudo install -d -o greeter -g greeter "$GH" "$GH/cache" "$GH/state" 2>/dev/null || {
    sudo mkdir -p "$GH/cache" "$GH/state"
    sudo chown -R greeter "$GH" 2>/dev/null
}

say "Configuring greetd"
if [ -n "$ONLY" ]; then
    LAUNCH="$G/start-sway.sh"
    echo "Login screen will show on $ONLY only"
else
    LAUNCH="cage -s -m last -- qs -p $G/shell.qml"
fi
[ -f /etc/greetd/config.toml ] && [ ! -f /etc/greetd/config.toml.nk-backup ] && sudo cp /etc/greetd/config.toml /etc/greetd/config.toml.nk-backup
sudo tee /etc/greetd/config.toml >/dev/null <<EOF
[terminal]
vt = 1

[default_session]
command = "env QT_WAYLAND_DISABLE_WINDOWDECORATION=1 HOME=$GH XDG_CACHE_HOME=$GH/cache XDG_STATE_HOME=$GH/state $LAUNCH"
user = "greeter"
EOF

# unlock your keyring with the login password (no keyring popup after logging in)
P=/etc/pam.d/greetd

# Fingerprint (only if this machine has fprintd). Never touches sudo, only the greetd login.
if [ -e /usr/lib/security/pam_fprintd.so ] && [ -f "$P" ] && ! grep -q pam_fprintd "$P"; then
    say "Adding fingerprint to the login screen"
    sudo mkdir -p /usr/local/lib/nk-greeter
    printf '#!/bin/sh\n# greeter asked for password login: skip the reader once\nf=/var/lib/nk-greeter/pw-mode\n[ -e "$f" ] || exit 1\nrm -f "$f"\nexit 0\n' | sudo tee /usr/local/lib/nk-greeter/fp-skip >/dev/null
    sudo chmod 755 /usr/local/lib/nk-greeter/fp-skip
    [ -f "$P.nk-backup" ] || sudo cp "$P" "$P.nk-backup"
    sudo sed -i '0,/^auth.*include/s//auth       [success=1 default=ignore] pam_exec.so quiet \/usr\/local\/lib\/nk-greeter\/fp-skip\nauth       sufficient   pam_fprintd.so\n&/' "$P"
fi
if [ -f "$P" ] && ! grep -q pam_gnome_keyring "$P"; then
    [ -f "$P.nk-backup" ] || sudo cp "$P" "$P.nk-backup"
    sudo sed -i '/^auth.*include/a auth       optional     pam_gnome_keyring.so' "$P"
    echo "session    optional     pam_gnome_keyring.so auto_start" | sudo tee -a "$P" >/dev/null
fi

say "Installed"
echo "Preview it first (Esc closes):   bash greeter-setup.sh --preview"
printf '\nSwitch the login screen from SDDM to this one now? [y/N] '
read -r ans < /dev/tty
case "$ans" in
    [yY]*)
        sudo systemctl disable sddm 2>/dev/null
        sudo systemctl enable -f greetd && echo "Done. You will see it on the next boot."
        echo "If it ever fails: Ctrl+Alt+F3, log in, then: bash $REPO/greeter-setup.sh --off"
        ;;
    *) echo "Kept SDDM. Run this again and answer y when you want to switch." ;;
esac
