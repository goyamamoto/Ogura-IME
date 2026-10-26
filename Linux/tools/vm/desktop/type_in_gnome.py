"""Types into a GNOME session without a display (see session.sh) as a keyboard does, and takes pictures of the screen.

    type_in_gnome.py <pictures folder> <steps>...
    steps: text to type (romaji, with {Return}, {space}, {Right}, {Muhenkan}, ... between braces), wait:<seconds>,
           shot:<name>, shell:<JavaScript>, window: (opens another window, which takes the focus)
"""
import os
import subprocess
import sys
import time

import gi

gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, Gio, GLib  # noqa: E402

pictures, *steps = sys.argv[1:]
bus = Gio.bus_get_sync(Gio.BusType.SESSION)


def call(name, path, interface, method, arguments=None):
    return bus.call_sync(name, path, interface, method, arguments, None, Gio.DBusCallFlags.NONE, 10000, None)


MUTTER = "org.gnome.Mutter.RemoteDesktop"
session = call(MUTTER, "/org/gnome/Mutter/RemoteDesktop", MUTTER, "CreateSession").unpack()[0]
call(MUTTER, session, MUTTER + ".Session", "Start")


def key(value):
    for pressed in (True, False):
        call(MUTTER, session, MUTTER + ".Session", "NotifyKeyboardKeysym", GLib.Variant("(ub)", (value, pressed)))
        time.sleep(0.02)


def type_text(text):
    rest = text
    while rest:
        if rest[0] == "{":
            name, rest = rest[1:].split("}", 1)
            key(Gdk.keyval_from_name(name))
        else:
            key(Gdk.unicode_to_keyval(ord(rest[0])))
            rest = rest[1:]
        time.sleep(0.08)


for step in steps:
    if step.startswith("shell:"):
        # JavaScript in GNOME Shell (it runs with --unsafe-mode here)
        call("org.gnome.Shell", "/org/gnome/Shell", "org.gnome.Shell", "Eval", GLib.Variant("(s)", (step[6:],)))
    elif step == "window:":
        here = os.path.dirname(os.path.abspath(__file__))
        subprocess.Popen([sys.executable, f"{here}/app.py", f"{pictures}/app2.log", "org.if0.ogura.check2"])
    elif step.startswith("wait:"):
        time.sleep(float(step[5:]))
    elif step.startswith("shot:"):
        call("org.gnome.Shell.Screenshot", "/org/gnome/Shell/Screenshot", "org.gnome.Shell.Screenshot", "Screenshot",
             GLib.Variant("(bbs)", (False, False, f"{pictures}/{step[5:]}.png")))
    else:
        type_text(step)
call(MUTTER, session, MUTTER + ".Session", "Stop")
