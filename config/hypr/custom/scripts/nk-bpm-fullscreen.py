#!/usr/bin/env python3
# Keeps Steam Big Picture fullscreen. Steam drops out of fullscreen when a game closes,
# which makes the bar show over it. This watches Hyprland and puts it back.
import json, os, socket, subprocess, time

def sock_path():
    rt = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    return f"{rt}/hypr/{os.environ['HYPRLAND_INSTANCE_SIGNATURE']}/.socket2.sock"

def check():
    try:
        w = json.loads(subprocess.run(["hyprctl", "activewindow", "-j"], capture_output=True, text=True).stdout or "{}")
    except Exception:
        return
    if w.get("class") == "steam" and w.get("title") == "Steam Big Picture Mode" and w.get("fullscreen", 0) == 0:
        subprocess.run(["hyprctl", "dispatch", 'hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" })'],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

WATCH = ("activewindow>>", "fullscreen>>", "windowtitle", "openwindow>>")

def run():
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(sock_path())
    buf = b""
    while True:
        data = s.recv(4096)
        if not data:
            return
        buf += data
        *lines, buf = buf.split(b"\n")
        if any(l.decode(errors="ignore").startswith(WATCH) for l in lines):
            time.sleep(0.4)   # let Steam finish what it's doing first
            check()

while True:
    try:
        run()
    except Exception:
        pass
    time.sleep(2)
