#!/usr/bin/env python3
"""Types into the IBus engine through IBus's own daemon, as an app does, and checks what comes back. Run by test_engine.sh."""
import os
import subprocess
import sys

import gi

gi.require_version("IBus", "1.0")
from gi.repository import GLib, IBus  # noqa: E402

failures = 0


def check(what, holds, shown=""):
    global failures
    failures += not holds
    print("ok   " if holds else "FAIL ", what, "" if holds else shown, flush=True)


class App:
    """An input of an app: what IBus put into it, and what it shows"""

    def __init__(self, bus, name, engine="ogura", capabilities=IBus.Capabilite.PREEDIT_TEXT | IBus.Capabilite.LOOKUP_TABLE | IBus.Capabilite.PROPERTY | IBus.Capabilite.FOCUS):
        self.text, self.preedit, self.cursor, self.candidates, self.selected, self.labels = "", "", 0, [], None, []
        self.orientation = None
        self.properties = {}
        self.context = bus.create_input_context(name)
        self.context.connect("commit-text", self.committed)
        self.context.connect("update-preedit-text", self.preedit_changed)
        self.context.connect("hide-preedit-text", lambda _: self.preedit_changed(None, None, 0, False))
        self.context.connect("update-lookup-table", self.candidates_changed)
        self.context.connect("hide-lookup-table", lambda _: self.candidates_changed(None, None, False))
        self.context.connect("register-properties", self.properties_registered)
        self.context.connect("update-property", lambda _, one: self.property_changed(one))
        self.context.set_capabilities(capabilities)
        self.context.focus_in()
        # One engine for all inputs, as the desktops have it
        bus.set_global_engine(engine)
        wait(lambda: self.context.get_engine() is not None and self.context.get_engine().get_name() == engine)

    def committed(self, _, text):
        self.text += text.get_text()

    def preedit_changed(self, _, text, cursor, visible):
        self.preedit = text.get_text() if visible else ""
        self.cursor = cursor

    def candidates_changed(self, _, table, visible):
        self.candidates, self.labels, self.selected, self.orientation = [], [], None, None
        if visible:
            self.orientation = table.get_orientation()
            self.candidates = [table.get_candidate(index).get_text() for index in range(table.get_number_of_candidates())]
            self.labels = [table.get_label(index).get_text() for index in range(table.get_page_size())]
            self.selected = table.get_cursor_pos() if table.is_cursor_visible() else None

    def properties_registered(self, _, properties):
        index = 0
        while (one := properties.get(index)) is not None:
            self.property_changed(one)
            index += 1

    def property_changed(self, one):
        self.properties[one.get_key()] = one
        if one.get_prop_type() == IBus.PropType.MENU:
            self.properties_registered(None, one.get_sub_props())

    def press(self, symbol, state=0):
        handled = self.context.process_key_event(symbol, 0, state)
        self.context.process_key_event(symbol, 0, state | IBus.ModifierType.RELEASE_MASK)
        settle(0.02)
        return handled

    def type(self, text):
        for character in text:
            self.press(ord(character))


def settle(seconds):
    loop = GLib.MainLoop()
    GLib.timeout_add(int(seconds * 1000), loop.quit)
    loop.run()


def wait(condition, seconds=10.0):
    """Until the condition holds, and no longer"""
    while not condition() and seconds > 0:
        settle(0.05)
        seconds -= 0.05
    return condition()


ENTER, ESCAPE, SPACE, DOWN, MUHENKAN = IBus.KEY_Return, IBus.KEY_Escape, IBus.KEY_space, IBus.KEY_Down, IBus.KEY_Muhenkan

IBus.init()
bus = IBus.Bus()
if not bus.is_connected():
    sys.exit("IBus does not run")
if not bus.get_engines_by_names(["ogura"]):
    sys.exit("IBus does not know Ogura: " + ", ".join(engine.get_name() for engine in bus.list_engines()[:20]))
# The panel's clicks, as the desktop's candidate window sends them
panel = IBus.PanelService(connection=bus.get_connection(), object_path=IBus.PATH_PANEL)
bus.request_name(IBus.SERVICE_PANEL, 0)
settle(0.3)
app = App(bus, "ogura-test")
check("Ogura is the input method", app.context.get_engine() is not None and app.context.get_engine().get_name() == "ogura")
check("its menu shows the input mode", wait(lambda: "InputMode" in app.properties) and app.properties["InputMode"].get_symbol().get_text() == "あ")
check("and the settings", {"liveConversion", "keys.msIME", "model.genmai", "punctuation.japanese"} <= set(app.properties), set(app.properties))
check("Enter with nothing typed is the app's", not app.press(ENTER))
check("Alt+F is the app's", not app.press(ord("f"), IBus.ModifierType.MOD1_MASK))
check("Super+A is the app's", not app.press(ord("a"), IBus.ModifierType.SUPER_MASK))
check("Shift on its own is the app's", not app.press(IBus.KEY_Shift_L))

app.type("kyouhaharedesu")
check("what is typed is shown", app.preedit != "", app.preedit)
check("the conversion is shown", wait(lambda: app.preedit == "今日は晴れです"), app.preedit)
check("with the cursor at its end", app.cursor == len(app.preedit), app.cursor)
check("Enter is the input method's", app.press(ENTER))
check("and commits it", wait(lambda: app.text == "今日は晴れです"), app.text)
check("nothing is shown after it", wait(lambda: app.preedit == ""), app.preedit)

# The desktop puts the candidates at the cursor
app.text = ""
app.type("kyouhaharedesu")
wait(lambda: app.preedit == "今日は晴れです")
app.press(SPACE)
check("while a clause is converted the cursor is at its start", wait(lambda: app.cursor == 0), (app.cursor, app.preedit))
app.press(IBus.KEY_Right)
check("and at the next clause's start when → goes on to it", wait(lambda: 0 < app.cursor < len(app.preedit)), (app.cursor, app.preedit))
app.press(ENTER)
check("Enter commits both", wait(lambda: app.text == "今日は晴れです" and app.preedit == ""), (app.text, app.preedit))

app.text = ""
app.type("kanji")
app.press(SPACE)
app.press(SPACE)
check("Space shows candidates", wait(lambda: len(app.candidates) > 2 and app.selected is not None), app.candidates)
first = app.selected
app.press(DOWN)
check("Down takes the next", wait(lambda: app.selected == first + 1), (first, app.selected))
panel.page_down()
check("the panel's next page is the next page", wait(lambda: app.selected is not None and app.selected >= 9 or len(app.candidates) <= 9), (app.selected, len(app.candidates)))
panel.page_up()
check("and the one before it is back", wait(lambda: app.selected is not None and app.selected < 9), app.selected)
clicked = app.candidates[2]
panel.candidate_clicked(2, 1, 0)
check("a click takes a candidate", wait(lambda: app.preedit.startswith(clicked.split("  ")[0]) or app.text.startswith(clicked.split("  ")[0])), (clicked, app.preedit, app.text))
app.press(ENTER)
check("and Enter commits it, once", wait(lambda: app.text == clicked.split("  ")[0] and app.preedit == ""), (clicked, app.text, app.preedit))

# An app that tells the text around the cursor with what is being typed in it (LibreOffice does): the conversion is the
# same as in an app that tells the text before it only
def typed_in(name, with_preedit):
    one = App(bus, name, capabilities=IBus.Capabilite.PREEDIT_TEXT | IBus.Capabilite.FOCUS | IBus.Capabilite.SURROUNDING_TEXT)
    shown = []
    for character in "watashihagakkouniikimasu":
        one.press(ord(character))
        settle(0.1)
        around = one.text + (one.preedit if with_preedit else "")
        one.context.set_surrounding_text(IBus.Text.new_from_string(around), len(around), len(around))
        settle(0.05)
    settle(1.5)
    shown = one.preedit
    one.press(ENTER)
    wait(lambda: one.preedit == "")
    one.context.focus_out()
    settle(0.2)
    return shown


without = typed_in("ogura-test-around", False)
within = typed_in("ogura-test-around-preedit", True)
check("an app that tells the text before the cursor gets a conversion", without not in ("", "わたしはがっこうにいきます"), without)
check("an app that tells what is typed with it gets the same", within == without, (within, without))
app.context.focus_in()
settle(0.3)

app.text = ""
app.type("katakana")
for expected in ("カタカナ", "ｶﾀｶﾅ", "かたかな"):
    app.press(MUHENKAN)
    check("無変換 writes " + expected, wait(lambda: app.preedit == expected), app.preedit)
app.press(ESCAPE)
app.press(ESCAPE)
check("Escape commits nothing", wait(lambda: app.preedit == "") and app.text == "", (app.preedit, app.text))

app.type("tadashii")
wait(lambda: app.preedit == "正しい")
app.context.focus_out()
check("losing the focus commits what is shown, once", wait(lambda: app.text == "正しい") and not wait(lambda: app.text != "正しい", 0.5), app.text)
app.context.focus_in()
settle(0.2)
check("nothing is left of it", app.preedit == "" and not app.press(ENTER), app.preedit)
app.text = ""
app.type("tadashii")
wait(lambda: app.preedit == "正しい")
app.context.reset()
check("a reset by the app commits what is shown, once", wait(lambda: app.text == "正しい") and not wait(lambda: app.text != "正しい", 0.5), app.text)
check("and the next key starts anew", app.press(ord("a")) and wait(lambda: app.preedit == "あ"), app.preedit)
app.press(ESCAPE)

app.text = ""
other = App(bus, "ogura-test-2")
other.type("hoka")
wait(lambda: other.preedit != "")
check("another input's text stays its own", app.preedit == "" and app.text == "", (app.preedit, app.text))
other.press(ESCAPE)
other.press(ESCAPE)
other.context.focus_out()
app.context.focus_in()
settle(0.2)

app.context.set_content_type(IBus.InputPurpose.PASSWORD, 0)
settle(0.1)
check("a password field gets the keys themselves", not app.press(ord("a")) and app.preedit == "", app.preedit)
app.context.set_content_type(IBus.InputPurpose.FREE_FORM, 0)
settle(0.1)

app.context.property_activate("InputMode.latin", IBus.PropState.CHECKED)
check("the menu's Latin letters", wait(lambda: app.properties["InputMode"].get_symbol().get_text() == "A"), app.properties["InputMode"].get_symbol().get_text())
check("leave the keys to the app, or write them", not app.press(ord("a")) or app.preedit in ("", "a"), app.preedit)
app.press(ENTER)
app.context.property_activate("InputMode.japanese", IBus.PropState.CHECKED)
check("and its hiragana", wait(lambda: app.properties["InputMode"].get_symbol().get_text() == "あ"))
# かな and 英数 of a keyboard that has them as Lang1 and Lang2: Linux gives them as Hangul and Hangul_Hanja
app.press(IBus.KEY_Hangul_Hanja)
check("英数 as Lang2 writes Latin letters", wait(lambda: app.properties["InputMode"].get_symbol().get_text() == "A"), app.properties["InputMode"].get_symbol().get_text())
app.press(IBus.KEY_Hangul)
check("かな as Lang1 writes hiragana", wait(lambda: app.properties["InputMode"].get_symbol().get_text() == "あ"), app.properties["InputMode"].get_symbol().get_text())
app.press(IBus.KEY_Zenkaku_Hankaku)
check("半角/全角 writes Latin letters", wait(lambda: app.properties["InputMode"].get_symbol().get_text() == "A"), app.properties["InputMode"].get_symbol().get_text())
app.press(IBus.KEY_Zenkaku_Hankaku)
check("and hiragana when pressed again", wait(lambda: app.properties["InputMode"].get_symbol().get_text() == "あ"), app.properties["InputMode"].get_symbol().get_text())
app.context.property_activate("punctuation.western", IBus.PropState.CHECKED)
settle(0.3)
app.text = ""
app.type("hai,")
check("a setting of the menu applies at once", wait(lambda: app.preedit.endswith("，")), app.preedit)
app.press(ESCAPE)
app.press(ESCAPE)
app.context.property_activate("punctuation.japanese", IBus.PropState.CHECKED)
settle(0.3)

app.text = ""
app.type("tadashii")
wait(lambda: app.preedit == "正しい")
# This test's server only, as a crash would end it: another server of the user (a desktop session's) stays
subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools", "vm", "stop_own_server.py"), "KILL"], check=False)
check("the server's death commits what was shown", wait(lambda: app.text != "" and app.preedit == ""), (app.text, app.preedit))
print("      (", app.text, ")")
app.text = ""
app.type("tadashii")
app.press(ENTER)
check("a new server takes the next keys", wait(lambda: app.text in ("正しい", "ただしい")), app.text)
app.context.focus_out()

# Vertical writing, as IBus has it: the app marks the field (IBUS_INPUT_HINT_VERTICAL_WRITING, GTK's
# GTK_INPUT_HINT_VERTICAL_WRITING), the daemon tells the engine and the panel, and IBus's own candidate window
# (ibus-ui-gtk3) puts a vertical list to the left of the cursor's column, its top at the cursor; in horizontal writing it
# puts it below the cursor. The engine's part is the vertical list. The window is drawn on an X display of this test's
# own (Xvfb), never on a desktop's, and looked at with xwininfo
VERTICAL_WRITING = 1 << 8  # IBUS_INPUT_HINT_VERTICAL_WRITING, since IBus 1.5.11
SCREEN = (1280, 800)
# Where an app with a vertical column puts the cursor: a character wide, a line thin, away from the screen's edges
CURSOR = (640, 160, 24, 2)
place = os.environ["OGURA_TEST_PLACE"]


def x_display():
    """A new Xvfb of this test's, and its display's name"""
    read, write = os.pipe()
    server = subprocess.Popen(["Xvfb", "-displayfd", str(write), "-screen", "0", f"{SCREEN[0]}x{SCREEN[1]}x24", "-nolisten", "tcp"],
                              pass_fds=(write,), stdout=subprocess.DEVNULL, stderr=open(os.path.join(place, "xvfb.log"), "w"))
    os.close(write)
    number = b""
    while not number.endswith(b"\n"):
        piece = os.read(read, 16)
        if not piece:
            break
        number += piece
    os.close(read)
    return server, ":" + number.decode().strip()


def shown_windows(display):
    """The windows shown on the display, by id: where they are and how large, (x, y, width, height)"""
    tree = subprocess.run(["xwininfo", "-display", display, "-root", "-children"], capture_output=True, text=True).stdout
    shown = {}
    for line in tree.splitlines():
        line = line.strip()
        if not line.startswith("0x"):
            continue
        window = line.split()[0]
        info = subprocess.run(["xwininfo", "-display", display, "-id", window], capture_output=True, text=True).stdout
        values = dict(part.strip().split(":", 1) for part in info.splitlines() if ":" in part)
        if values.get("Map State", "").strip() == "IsViewable":
            shown[window] = tuple(int(values[name]) for name in ("Absolute upper-left X", "Absolute upper-left Y", "Width", "Height"))
    return shown


def candidate_window(display, name, hints, picture):
    """Where IBus's candidate window is when a field with these hints shows candidates, and a picture of the screen"""
    one = App(bus, name, capabilities=IBus.Capabilite.PREEDIT_TEXT | IBus.Capabilite.FOCUS)
    one.context.set_content_type(IBus.InputPurpose.FREE_FORM, hints)
    one.context.set_cursor_location(*CURSOR)
    settle(0.2)
    before = shown_windows(display)
    one.type("kanji")
    one.press(SPACE)
    one.press(SPACE)
    found = {}

    def settled():
        # The window is put in its place once it knows its size: the same place twice running
        nonlocal found
        now = {window: where for window, where in shown_windows(display).items() if window not in before}
        steady = len(now) == 1 and now == found
        found = now
        settle(0.3)
        return steady

    where = next(iter(found.values())) if wait(settled) else None
    if where is not None:
        x, y, width, height = CURSOR
        shot = os.path.join(place, picture)
        subprocess.run(["import", "-display", display, "-window", "root", shot], check=False)
        # The cursor's rectangle, marked on the picture: a red frame around it, the cursor's line in yellow
        subprocess.run(["magick", shot, "-fill", "none", "-stroke", "red", "-draw", f"rectangle {x - 3},{y - 3} {x + width + 2},{y + height + 2}",
                        "-fill", "yellow", "-stroke", "none", "-draw", f"rectangle {x},{y} {x + width - 1},{y + height - 1}", shot], check=False)
    one.press(ESCAPE)
    one.press(ESCAPE)
    wait(lambda: one.preedit == "")
    one.context.focus_out()
    settle(0.2)
    return where, (before, found)


def orientation_sent(name, hints):
    """The orientation of the list the engine sends in a field with these hints, to an app that shows the list itself"""
    one = App(bus, name)
    one.context.set_content_type(IBus.InputPurpose.FREE_FORM, hints)
    settle(0.1)
    one.type("kanji")
    one.press(SPACE)
    one.press(SPACE)
    wait(lambda: len(one.candidates) > 2)
    orientation = one.orientation
    one.press(ESCAPE)
    one.press(ESCAPE)
    wait(lambda: one.preedit == "")
    one.context.focus_out()
    settle(0.2)
    return orientation


check("in vertical writing the engine lists the candidates vertically", orientation_sent("ogura-test-vertical-list", VERTICAL_WRITING) == IBus.Orientation.VERTICAL)
check("and in horizontal writing too", orientation_sent("ogura-test-horizontal-list", 0) == IBus.Orientation.VERTICAL)
# IBus's candidate window takes the panel's place from the test's own
bus.release_name(IBus.SERVICE_PANEL)
xvfb, display = x_display()
# Its settings, in the test's place: Ogura as the one input method (without one it gives up, as it knows no other here)
settings = os.path.join(os.environ["XDG_CONFIG_HOME"], "glib-2.0", "settings")
os.makedirs(settings, exist_ok=True)
with open(os.path.join(settings, "keyfile"), "w") as file:
    file.write("[desktop/ibus/general]\npreload-engines=['ogura']\n")
panel_environment = {name: value for name, value in os.environ.items() if name != "WAYLAND_DISPLAY"}
panel_environment.update(DISPLAY=display, GDK_BACKEND="x11", GSETTINGS_BACKEND="keyfile", NO_AT_BRIDGE="1")
gtk_panel = subprocess.Popen(["/usr/libexec/ibus-ui-gtk3"], env=panel_environment, stdout=subprocess.DEVNULL,
                             stderr=open(os.path.join(place, "panel.log"), "w"))
check("IBus's candidate window runs on the test's display", wait(lambda: bus.name_has_owner(IBus.SERVICE_PANEL) and gtk_panel.poll() is None),
      (display, gtk_panel.poll()))
print("      (", display, "Xvfb;", subprocess.run(["dpkg-query", "-W", "-f", "${Package} ${Version}", "ibus"], capture_output=True, text=True).stdout, ")")
vertical, seen = candidate_window(display, "ogura-test-vertical", VERTICAL_WRITING, "vertical-writing.png")
print("      ( cursor", CURSOR, "window", vertical, ")")
x, y, width, height = CURSOR
check("in vertical writing IBus's window is to the left of the cursor", vertical is not None and vertical[0] + vertical[2] <= x and vertical[0] + vertical[2] >= x - 3, seen)
check("with its top at the cursor's", vertical is not None and abs(vertical[1] - y) <= 3, vertical)
check("and the list in it stands, as the engine sent it", vertical is not None and vertical[3] > vertical[2], vertical)
horizontal, seen = candidate_window(display, "ogura-test-horizontal", 0, "horizontal-writing.png")
print("      ( cursor", CURSOR, "window", horizontal, ")")
check("in horizontal writing it is below the cursor", horizontal is not None and horizontal[1] >= y + height, seen)
check("and the list in it stands there too", horizontal is not None and horizontal[3] > horizontal[2], horizontal)
check("and IBus's candidate window ran throughout", gtk_panel.poll() is None, gtk_panel.poll())
gtk_panel.terminate()
gtk_panel.wait(5)
xvfb.terminate()
xvfb.wait(5)

print("all passed" if failures == 0 else f"{failures} failed")
sys.exit(failures != 0)
