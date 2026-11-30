#!/bin/sh
# NovelKnock login screen inside sway, shown on one monitor (the name in /etc/greetd/nk-greeter/only).
# Every other monitor stays on and just shows the wallpaper. If that monitor is unplugged,
# the login screen opens on whichever screen is there.
G=/etc/greetd/nk-greeter
C=/var/lib/nk-greeter/sway.conf
ONLY="$(cat "$G/only" 2>/dev/null)"
{
    echo 'default_border none'
    echo 'default_floating_border none'
    echo 'for_window [app_id=".*"] fullscreen enable'
    if [ -f "$G/background" ] && command -v swaybg >/dev/null; then
        echo "output * bg $G/background fill"
    else
        echo 'output * bg #000000 solid_color'
    fi
    if [ -n "$ONLY" ] && cat /sys/class/drm/card*-"$ONLY"/status 2>/dev/null | grep -qx connected; then
        echo "workspace 1 output $ONLY"
        echo "exec \"swaymsg focus output $ONLY; swaymsg workspace 1; qs -p $G/shell.qml; swaymsg exit\""
    else
        echo "exec \"qs -p $G/shell.qml; swaymsg exit\""
    fi
} > "$C"
exec sway --unsupported-gpu -c "$C"
