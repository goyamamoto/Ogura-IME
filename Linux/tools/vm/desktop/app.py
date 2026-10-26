"""A text field in a window, for checking input methods: writes what it holds and what is being typed in it to a file, a
line each time they change.

    app.py <log file> [<application id>]
"""
import sys

import gi

gi.require_version("Gtk", "4.0")
from gi.repository import Gtk  # noqa: E402

log = open(sys.argv[1], "a", buffering=1, encoding="utf-8")


def activate(app):
    window = Gtk.ApplicationWindow(application=app, title="ogura-check", default_width=900, default_height=500)
    view = Gtk.TextView(top_margin=200, left_margin=60)
    buffer = view.get_buffer()
    buffer.connect("changed", lambda b: print("text", b.get_text(b.get_start_iter(), b.get_end_iter(), True), sep="\t", file=log))
    view.connect("preedit-changed", lambda _, text: print("preedit", text, sep="\t", file=log))
    window.set_child(view)
    window.present()
    view.grab_focus()
    print("ready", file=log)


application = Gtk.Application(application_id=sys.argv[2] if len(sys.argv) > 2 else "org.if0.ogura.check")
application.connect("activate", activate)
application.run([])
