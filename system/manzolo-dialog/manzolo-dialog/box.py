"""dialog and whiptail, drawn in the style of the Manzolo tools.

box.py dialog|whiptail ARGUMENTS...

The box is drawn on the terminal (/dev/tty), whatever stdout and stderr are; the
answer goes where the real program writes it (stderr, --stdout, --output-fd).
Status: 0 OK or Yes, 1 Cancel or No, 255 Esc or error.
An option or a kind of box that is not here: the real program is run instead.
"""
import os
import re
import select
import shutil
import signal
import sys
import termios
import textwrap
import tty
import unicodedata

PROGRAM, ARGS = sys.argv[1], sys.argv[2:]
# how many arguments each option takes
OPTIONS = {
    "title": 1, "backtitle": 1, "default-item": 1, "output-fd": 1, "default-button": 1,
    "ok-button": 1, "ok-label": 1, "yes-button": 1, "yes-label": 1, "no-button": 1, "no-label": 1,
    "cancel-button": 1, "cancel-label": 1, "exit-label": 1,
    "clear": 0, "defaultno": 0, "nocancel": 0, "no-cancel": 0, "separate-output": 0, "stdout": 0,
    "stderr": 0, "scrolltext": 0, "scrollbar": 0, "fb": 0, "fullbuttons": 0, "notags": 0, "no-tags": 0,
    "item-help": 0, "insecure": 0, "no-collapse": 0, "cr-wrap": 0, "no-shadow": 0, "keep-tite": 0,
    "topleft": 0, "colors": 0, "no-mouse": 0,
}
BOXES = {"menu", "msgbox", "yesno", "inputbox", "passwordbox", "checklist", "radiolist",
         "textbox", "gauge", "infobox", "form"}
OK, NO, ESC = 0, 1, 255


def real_program():
    """What is not here is done by the program that was called."""
    for path in ("/usr/bin/", "/bin/", "/usr/local/bin/"):
        if os.access(path + PROGRAM, os.X_OK):
            os.execv(path + PROGRAM, [PROGRAM] + ARGS)
    sys.stderr.write("manzolo-dialog: %s is needed for this box, and is not installed\n" % PROGRAM)
    sys.exit(ESC)


def parse():
    options, box, rest, i = {}, None, [], 0
    while i < len(ARGS):
        word = ARGS[i]
        i += 1
        if word == "--":
            rest += ARGS[i:]
            break
        name, equal, value = word[2:].partition("=")
        if word.startswith("--") and name in BOXES and not box:
            box = name
        elif word.startswith("--") and name in OPTIONS:
            if not OPTIONS[name]:
                options[name] = True
            elif equal:
                options[name] = value
            elif i < len(ARGS):
                options[name] = ARGS[i]
                i += 1
            else:
                real_program()
        elif word.startswith("--") and (not box or re.fullmatch(r"--[a-z]+(-[a-z]+)*", word)):
            real_program()
        else:
            rest.append(word)
    return options, box, rest


# --- text ---------------------------------------------------------------------

UTF8 = True
CONSOLE = os.environ.get("TERM", "") == "linux"
# An emoji: with its colours by itself, or because U+FE0F says so
PICTURE = ("(?:[\U0001F000-\U0001FAFF][\uFE0F\U0001F3FB-\U0001F3FF]*(?:\u200D[\u2600-\u27BF\U0001F000-\U0001FAFF]\uFE0F?)*"
           "|[\u2139\u2300-\u23FF\u2600-\u27BF\u2B00-\u2BFF]\uFE0F"
           "|[\u231A\u231B\u23E9-\u23EC\u23F0\u23F3\u25FD\u25FE\u2614\u2615\u2648-\u2653\u267F\u2693\u26A1\u26AA\u26AB"
           "\u26BD\u26BE\u26C4\u26C5\u26CE\u26D4\u26EA\u26F2\u26F3\u26F5\u26FA\u26FD\u2705\u270A\u270B\u2728\u274C\u274E"
           "\u2753-\u2755\u2757\u2795-\u2797\u27B0\u27BF\u2B1B\u2B1C\u2B50\u2B55])")


def no_pictures(text):
    """For the console: its font has no emoji."""
    text = re.sub("[\u2705\u2713\u2714]\uFE0F?", "+", text)
    text = re.sub("[\u274C\u2717\u2718]\uFE0F?", "x", text)
    text = re.sub("%s+ *\u2192 *%s+ *" % (PICTURE, PICTURE), "", text)    # "disk -> file Real to virtual"
    return re.sub(r"%s+ *" % PICTURE, "", text)


def clean(text, lines=False):
    """What can be shown: no control characters, which a file name may have."""
    if lines:
        text = text.replace("\\n", "\n").replace("\\t", "\t")
    text = text.replace("\t", "    ")
    if CONSOLE or not UTF8:
        text = no_pictures(text)
    else:    # some have two blanks after, for the terminals that draw them narrow
        text = re.sub("(%s) {2,}" % PICTURE, r"\1 ", re.sub("([\U0001F000-\U0001FAFF])\uFE0F? {2,}", "\\1\uFE0F ", text))
    text = "".join(c if c == "\n" and lines or c == "\u200D" or unicodedata.category(c)[0] != "C" else "?" for c in text)
    return text if UTF8 else text.encode("ascii", "replace").decode()


def parts(text):
    """The text as (piece, columns): an emoji with all that belongs to it is one piece."""
    at = 0
    for m in re.finditer(PICTURE, text):
        for c in text[at:m.start()]:
            yield c, 0 if unicodedata.combining(c) or c in "\u200D\uFE0F" else 2 if unicodedata.east_asian_width(c) in "WF" else 1
        yield m.group(), 2
        at = m.end()
    for c in text[at:]:
        yield c, 0 if unicodedata.combining(c) or c in "\u200D\uFE0F" else 2 if unicodedata.east_asian_width(c) in "WF" else 1


def width(text):
    return sum(columns for _, columns in parts(text))


def fit(text, size):
    """The text in exactly size columns."""
    if width(text) > size:
        kept, used = "", 0
        for piece, columns in parts(text):
            if used + columns > size - 1:
                break
            kept, used = kept + piece, used + columns
        text = kept + ("…" if UTF8 else ".")
    return text + " " * (size - width(text))


def wrap(text, size):
    """Lines no longer than size. A line that fits is as it was: it may be a table."""
    out = []
    for line in text.split("\n"):
        line = line.rstrip()
        if width(line) <= size:
            out.append(line)
            continue
        indent = " " * min(len(line) - len(line.lstrip()), size // 2)
        for piece in textwrap.wrap(line, size, subsequent_indent=indent, break_on_hyphens=False) or [""]:
            while width(piece) > size:    # wide characters
                cut = len(piece)
                while width(piece[:cut]) > size:
                    cut -= 1
                out.append(piece[:cut])
                piece = piece[cut:]
            out.append(piece)
    while out and not out[-1]:
        out.pop()
    while out and not out[0]:
        out.pop(0)
    return out


ITALIAN = (os.environ.get("LC_ALL") or os.environ.get("LC_MESSAGES") or os.environ.get("LANG") or "").startswith("it")
WORDS = {"choose": "scegli", "confirm": "conferma", "close": "chiudi", "back": "indietro", "tick": "segna",
         "scroll": "scorri", "field": "campo", "Yes": "Sì", "No": "No", "Enter": "Invio", "Space": "Spazio"}


def word(text):
    return WORDS[text] if ITALIAN else text


# --- the terminal -------------------------------------------------------------

class Terminal:
    def __init__(self):
        self.fd = os.open("/dev/tty", os.O_RDWR | os.O_CLOEXEC)
        self.saved = termios.tcgetattr(self.fd)
        self.other_screen = not CONSOLE and os.environ.get("TERM", "dumb") not in ("dumb", "vt100", "vt220")
        self.waiting = b""
        term = os.environ.get("TERM", "")
        if re.search("256color|kitty|ghostty|alacritty|^foot", term):
            back = "48;5;235m"
            self.style = {"text": "\x1b[0;38;5;253;" + back, "dim": "\x1b[0;38;5;246;" + back,
                          "line": "\x1b[0;38;5;240;" + back, "title": "\x1b[0;1;38;5;215;" + back,
                          "bar": "\x1b[0;1;38;5;234;48;5;215m", "field": "\x1b[0;38;5;255;48;5;238m",
                          "alarm": "\x1b[0;1;38;5;210;" + back, "alarmbar": "\x1b[0;1;38;5;234;48;5;210m",
                          "button": "\x1b[0;38;5;253;48;5;239m"}
        else:
            self.style = {"text": "\x1b[0;37;40m", "dim": "\x1b[0;37;40m", "line": "\x1b[0;33;40m",
                          "title": "\x1b[0;33;40m", "bar": "\x1b[0;30;43m", "field": "\x1b[0;30;47m",
                          "alarm": "\x1b[0;31;40m", "alarmbar": "\x1b[0;37;41m", "button": "\x1b[0;30;47m"}
        self.box = ("┌┐└┘─│├┤" if CONSOLE else "╭╮╰╯─│├┤") if UTF8 else "++++-|++"

    def write(self, text):
        data = text.encode("utf-8", "replace")
        while data:
            data = data[os.write(self.fd, data):]

    def open(self):
        tty.setcbreak(self.fd)
        self.write(("\x1b[?1049h" if self.other_screen else "") + "\x1b[?25l\x1b[0m\x1b[2J")

    def close(self):
        self.write("\x1b[0m" + ("\x1b[?1049l" if self.other_screen else "\x1b[2J\x1b[H") + "\x1b[?25h")
        termios.tcsetattr(self.fd, termios.TCSADRAIN, self.saved)

    def size(self):
        try:
            size = os.get_terminal_size(self.fd)
        except OSError:
            size = os.terminal_size((80, 24))
        return (size.columns, size.lines) if size.columns >= 40 and size.lines >= 10 else (80, 24)

    def byte(self, wait):
        if not self.waiting and select.select([self.fd], [], [], wait)[0]:
            self.waiting = os.read(self.fd, 1024)
            if not self.waiting:    # the terminal was closed
                sys.exit(ESC)
        first, self.waiting = self.waiting[:1], self.waiting[1:]
        return first

    def key(self):
        """up, down... or the character. None: the window has another size."""
        size = self.size()
        while True:
            first = self.byte(0.3)
            if first:
                break
            if self.size() != size:
                return None
        if first == b"\x1b":
            rest = b""
            while True:
                more = self.byte(0.05)
                rest += more
                if not more or (rest not in (b"[", b"O") and more.isalpha()) or more == b"~":
                    break
            names = {b"": "esc", b"[A": "up", b"[B": "down", b"[C": "right", b"[D": "left", b"[H": "home",
                     b"[F": "end", b"[1~": "home", b"[4~": "end", b"[7~": "home", b"[8~": "end",
                     b"[5~": "pgup", b"[6~": "pgdn", b"[3~": "delete", b"[Z": "backtab"}
            return names.get(rest.replace(b"O", b"[", 1) if rest[:1] == b"O" else rest, "other")
        if first in (b"\r", b"\n"):
            return "enter"
        if first == b"\t":
            return "tab"
        if first in (b"\x7f", b"\x08"):
            return "back"
        if first == b"\x15":
            return "erase"
        if first < b" ":
            return "other"
        more = 3 if first >= b"\xf0" else 2 if first >= b"\xe0" else 1 if first >= b"\xc0" else 0
        for _ in range(more):
            first += self.byte(0.1)
        return first.decode("utf-8", "replace")

    def forget_keys(self):
        self.waiting = b""
        termios.tcflush(self.fd, termios.TCIFLUSH)


class Box:
    """A frame in the middle of the screen: title, lines, the keys at the bottom."""

    def __init__(self, terminal, title, alarm=False):
        self.t, self.title, self.alarm = terminal, clean(title or "").strip(), alarm

    def draw(self, lines, keys, inner, cursor=None):
        """lines: lists of (style, text), or "rule". cursor: (line, column)."""
        columns, rows = self.t.size()
        b, style = self.t.box, self.t.style
        while keys and width(keys) + 4 > inner and "    " in keys:    # a small terminal: the first is the least needed
            keys = keys.split("    ", 1)[1]
        if keys:
            lines = lines + ["rule", [("dim", "  " + keys)]]
        top = max(1, (rows - len(lines) - 2) // 2 + 1)
        left = max(1, (columns - inner - 2) // 2 + 1)
        head = "alarm" if self.alarm else "title"
        title = fit(self.title, inner - 5).rstrip() if width(self.title) > inner - 5 else self.title
        def put(row, column, text):
            """Terminals do not agree on the width of an emoji: after each one the place is said again."""
            line = ["\x1b[%d;%dH" % (row, column)]
            for piece, columns in parts(text):
                line.append(piece)
                column += columns
                if len(piece) > 1 or columns == 2:
                    line.append("\x1b[%d;%dH" % (row, column))
            return "".join(line)

        out = ["\x1b[?25l\x1b[0m\x1b[2J\x1b[%d;%dH%s%s%s%s" % (top, left, style["line"], b[0], b[4] * inner, b[1])]
        if title:
            out.append(style[head] + put(top, left + 2, " %s " % title))
        for n, line in enumerate(lines):
            out.append("\x1b[%d;%dH%s" % (top + n + 1, left, style["line"]))
            if line == "rule":
                out.append(b[6] + b[4] * inner + b[7])
                continue
            row, used = top + n + 1, 0
            last = line[-1][0] if line and line[-1][0] in ("bar", "alarmbar") else "text"
            out.append(b[5] + style[last] + " " * inner + style["line"] + b[5])
            for kind, text in line:
                text = fit(text, inner - used) if used + width(text) > inner else text
                out.append(style[kind] + put(row, left + 1 + used, text))
                used += width(text)
        out.append("\x1b[%d;%dH%s%s%s%s\x1b[0m" % (top + len(lines) + 1, left, style["line"], b[2], b[4] * inner, b[3]))
        if cursor:
            out.append("\x1b[%d;%dH\x1b[?25h" % (top + cursor[0] + 1, left + 1 + cursor[1]))
        self.t.write("".join(out))

    def widest(self, least, *texts, limit=110):
        """The columns inside the frame: for these texts, within the terminal."""
        need = max([least, width(self.title) + 6] + [width(line) + 4 for text in texts for line in text.split("\n")])
        return min(need, self.t.size()[0] - 4, limit)


def keys_line(*pairs):
    return "    ".join(pairs)


def arrows():
    return "↑↓" if UTF8 else "Up/Down"


def marks(first, shown, count):
    up, down = ("▲", "▼") if UTF8 else ("^", "v")
    return (up if first > 0 else " ") + (down if first + shown < count else " ")


# --- the boxes ------------------------------------------------------------------

def show_text(box, text, options):
    """msgbox and textbox"""
    first = 0
    while True:
        inner = box.widest(46, text)
        lines = wrap(text, inner - 4)
        shown = min(len(lines), max(3, box.t.size()[1] - 7))
        first = max(0, min(first, len(lines) - shown))
        keys = [word("Enter") + " " + word("close")]
        if shown < len(lines):
            keys = [arrows() + " " + word("scroll") + "  %d-%d/%d" % (first + 1, first + shown, len(lines))] + keys
        box.draw([[]] + [[("text", "  " + line)] for line in lines[first:first + shown]] + [[]], keys_line(*keys), inner)
        key = box.t.key()
        if key in ("enter", " "):
            return OK
        if key == "esc":
            return ESC
        first += {"up": -1, "k": -1, "down": 1, "j": 1, "pgup": -shown, "pgdn": shown,
                  "home": -len(lines), "end": len(lines)}.get(key, 0)


def ask_yes(box, text, options):
    names = [options.get("yes-label") or options.get("yes-button") or word("Yes"),
             options.get("no-label") or options.get("no-button") or word("No")]
    names = [clean(name) for name in names]
    now = 1 if options.get("defaultno") or options.get("default-button") in ("no", "cancel") else 0
    letters = [name[:1].lower() for name in names]
    first = 0
    box.t.forget_keys()    # an Enter pressed before the question was there is not an answer
    while True:
        inner = box.widest(46, text)
        lines = wrap(text, inner - 4)
        shown = min(len(lines), max(3, box.t.size()[1] - 9))
        first = max(0, min(first, len(lines) - shown))
        buttons = [("text", "  ")]
        for n, name in enumerate(names):
            buttons += [(("alarmbar" if box.alarm else "bar") if n == now else "button", "  %s  " % name), ("text", "  ")]
        keys = ["←→ " + word("choose") if UTF8 else "Left/Right " + word("choose"), word("Enter") + " " + word("confirm")]
        if shown < len(lines):
            keys.append(arrows() + " " + word("scroll") + " " + marks(first, shown, len(lines)))
        box.draw([[]] + [[("text", "  " + line)] for line in lines[first:first + shown]] + [[], buttons, []],
                 keys_line(*keys), inner)
        key = box.t.key()
        if key == "enter":
            return NO if now else OK
        if key == "esc":
            return ESC
        if key in ("left", "right", "tab", "backtab"):
            now = 1 - now
        elif key in ("up", "down", "pgup", "pgdn"):
            first += {"up": -1, "down": 1, "pgup": -shown, "pgdn": shown}[key]
        elif key and letters[0] != letters[1] and key.lower() in letters:
            now = letters.index(key.lower())    # Enter is still needed


class Entry:
    def __init__(self, tag, text, on=False, details=""):
        self.tag, self.on, self.details = tag, on, clean(details)
        self.name, self.text = clean(tag), clean(text).rstrip()
        # a line that divides the menu: it is shown, and cannot be chosen
        self.heading = not re.search(r"\w", self.name) and not re.search(r"[./~*+<>?]", self.name)


def table(text, entries):
    """Entries in columns, with "│" between them, and their names in the last line
    of the text: each column as wide as it needs. Returns the text and the names."""
    lines = text.rstrip().split("\n")
    names = [cell.strip() for cell in lines[-1].split("│")]
    rows = [[cell.strip() for cell in e.text.split("│")] for e in entries]
    if len(names) < 3 or any(len(row) != len(names) for row in rows):
        return text, None
    sizes = [max(width(row[n]) for row in rows + [names]) for n in range(len(names))]
    for e, row in zip(entries, rows):
        e.text = "   ".join(fit(cell, size) for cell, size in zip(row, sizes)).rstrip()
    return "\n".join(lines[:-1]), "   ".join(fit(cell, size) for cell, size in zip(names, sizes)).rstrip()


def choose(box, text, entries, options, many=None):
    """menu; with many="check" or "radio" the lists to tick. Returns status and entries."""
    text, names = table(text, entries)
    if all(e.heading for e in entries):
        for e in entries:
            e.heading = False
    able = [n for n, e in enumerate(entries) if not e.heading]
    now = able[0]
    for n in able:
        if entries[n].on and many == "radio" or entries[n].tag == options.get("default-item"):
            now = n
            break
    tags = not (options.get("notags") or options.get("no-tags"))
    column = max([width(e.name) for e in entries if not e.heading] or [0]) if tags else 0
    column = min(column, 40)

    def line(e):
        if e.heading:
            rest = re.sub(r"^[-=_─═\s]+|[-=_─═\s]+$", "", e.text)
            return rest
        mark = "" if not many else ("[%s] " if many == "check" else "(%s) ") % (("x" if many == "check" else "*") if e.on else " ")
        if not tags:
            return mark + e.text
        return mark + (fit(e.name, column) + "   " + e.text if e.text else e.name)

    back = clean(options.get("cancel-label") or options.get("cancel-button") or word("back"))
    first = 0
    details = any(e.details for e in entries)
    keys = [arrows() + " " + word("choose")]
    if many:
        keys.append(word("Space") + " " + word("tick"))
    keys.append(word("Enter") + " " + word("confirm"))
    if not (options.get("nocancel") or options.get("no-cancel")):
        keys.append("Esc " + back)
    while True:
        inner = box.widest(54, text, " " * (column + 3) + (names or ""), *[line(e) + "  " for e in entries], keys_line(*keys), limit=160)
        head = wrap(text, inner - 4) if text.strip() else []
        rows = box.t.size()[1]
        head = head[:max(1, rows - 13)]
        room = max(3, rows - len(head) - 6 - (1 if names else 0) - (3 if details else 0) - (1 if head else 0))
        shown = min(room, len(entries))
        if now < first:
            first = now
        if now >= first + shown:
            first = now - shown + 1
        if first and now == able[0] and now < shown:
            first = 0    # with the heading above it
        out = [[]] + [[("dim", "  " + part)] for part in head] + ([[]] if head else [])
        if names:
            out.append([("title", "  " + " " * (column + 3 if tags else 0) + names)])
        for n in range(first, first + shown):
            e = entries[n]
            style = "bar" if n == now else "title" if e.heading else "text"
            if n != now and not e.heading and tags and e.text and not many:
                out.append([("dim", "  " + fit(e.name, column) + "   "), ("text", e.text)])
            else:
                out.append([(style, "  " + line(e))])
        out.append([("dim", "  " + marks(first, shown, len(entries)))])
        if details:
            out += ["rule"] + [[("text", "  " + part)] for part in (wrap(entries[now].details, inner - 4) + ["", ""])[:1]]
        box.draw(out, keys_line(*keys), inner)
        key = box.t.key()
        place = able.index(now)
        if key == "enter":
            return OK, [e for e in entries if e.on] if many else [entries[now]]
        if key == "esc":
            return ESC, []
        if key == " " and many:
            if many == "radio":
                for e in entries:
                    e.on = False
                entries[now].on = True
            else:
                entries[now].on = not entries[now].on
        elif key in ("up", "down", "pgup", "pgdn", "home", "end", "tab", "backtab"):
            step = {"up": -1, "backtab": -1, "down": 1, "tab": 1, "pgup": -shown, "pgdn": shown,
                    "home": -len(able), "end": len(able)}[key]
            now = able[max(0, min(len(able) - 1, place + step))]
        elif key and len(key) == 1:    # the next entry that begins so
            for n in able[place + 1:] + able[:place + 1]:
                if (entries[n].name if tags else entries[n].text).lower().startswith(key.lower()):
                    now = n
                    break


class Field:
    def __init__(self, label, value, secret=False):
        self.label, self.value, self.secret = clean(label), value, secret
        self.at = len(value)

    def shown(self, size):
        """The part of the value around the cursor, and the column of the cursor."""
        value = "*" * len(self.value) if self.secret else clean(self.value)
        start = 0
        while width(value[start:self.at]) > size - 1:
            start += 1
        end = len(value)
        while width(value[start:end]) > size:
            end -= 1
        text = value[start:end]
        return text + " " * (size - width(text)), width(value[start:self.at])

    def edit(self, key):
        if key == "left":
            self.at = max(0, self.at - 1)
        elif key == "right":
            self.at = min(len(self.value), self.at + 1)
        elif key == "home":
            self.at = 0
        elif key == "end":
            self.at = len(self.value)
        elif key == "back" and self.at:
            self.value = self.value[:self.at - 1] + self.value[self.at:]
            self.at -= 1
        elif key == "delete":
            self.value = self.value[:self.at] + self.value[self.at + 1:]
        elif key == "erase":
            self.value, self.at = self.value[self.at:], 0
        elif key and len(key) == 1:
            self.value = self.value[:self.at] + key + self.value[self.at:]
            self.at += 1


def fill(box, text, fields, options):
    """inputbox, passwordbox, form"""
    now = 0
    back = clean(options.get("cancel-label") or options.get("cancel-button") or word("back"))
    column = max(width(f.label) for f in fields)
    column += 2 if column else 0
    while True:
        inner = box.widest(64, text)
        lines = wrap(text, inner - 4)[:max(1, box.t.size()[1] - len(fields) - 8)]
        out = [[]] + [[("text" if len(fields) == 1 else "dim", "  " + part)] for part in lines] + [[]]
        cursor = None
        for n, f in enumerate(fields):
            value, at = f.shown(inner - 4 - column)
            if n == now:
                cursor = (len(out), 2 + column + at)
            out.append([("title" if n == now else "dim", "  " + fit(f.label, column)),
                        ("field" if n == now else "text", value), ("text", "  ")])
        keys = ([arrows() + " " + word("field")] if len(fields) > 1 else []) + \
               [word("Enter") + " " + word("confirm"), "Esc " + back]
        box.draw(out + [[]], keys_line(*keys), inner, cursor)
        key = box.t.key()
        if key == "enter":
            return OK
        if key == "esc":
            return ESC
        if key in ("up", "backtab"):
            now = max(0, now - 1)
        elif key in ("down", "tab"):
            now = min(len(fields) - 1, now + 1)
        else:
            fields[now].edit(key)


def progress(box, text, percent):
    """gauge: numbers on stdin, or a new text between two lines XXX"""
    def draw():
        inner = box.widest(58, text)
        lines = wrap(clean(text, True), inner - 4)[:max(1, box.t.size()[1] - 7)]
        size = inner - 4 - 6
        full = size * percent // 100
        box.draw([[]] + [[("text", "  " + part)] for part in lines] +
                 [[], [("text", "  "), ("bar", " " * full), ("field", " " * (size - full)), ("title", " %4d%%" % percent)], []],
                 "", inner)
    draw()
    block = None
    for raw in sys.stdin.buffer:
        line = raw.decode("utf-8", "replace").rstrip("\r\n")
        if line.strip() == "XXX":
            if block is None:
                block = []
                continue
            if block and block[0].strip().isdigit():
                percent = int(block.pop(0))
            text, block = "\n".join(block), None
        elif block is not None:
            block.append(line)
            continue
        elif re.fullmatch(r"\s*\d+(\.\d+)?\s*", line):
            percent = int(float(line))
        else:
            continue
        percent = max(0, min(100, percent))
        draw()
    return OK


def answer(options, data):
    """data: str, as it came from the arguments or the keyboard"""
    fd = int(options["output-fd"]) if "output-fd" in options else 1 if options.get("stdout") else 2
    data = os.fsencode(data)
    while data:
        data = data[os.write(fd, data):]


def quoted(tag):
    if PROGRAM == "whiptail" or re.search(r"[\s\"'\\$`]", tag) or not tag:
        return '"%s"' % re.sub(r'(["\\])', r"\\\1", tag)
    return tag


def main():
    global UTF8
    charset = os.environ.get("LC_ALL") or os.environ.get("LC_CTYPE") or os.environ.get("LANG") or ""
    UTF8 = bool(re.search("utf-?8", charset, re.I))
    options, box_name, rest = parse()
    if not box_name:
        if options.get("clear") and not rest:
            sys.stdout.write("\x1b[H\x1b[2J")
            return OK
        real_program()
    if options.get("output-fd", "2").isdigit() is False or len(rest) < 3:
        real_program()

    # the size that was asked is for the other look: here it is that of what is in it
    text, items = rest[0], rest[3:]
    if box_name in ("menu", "checklist", "radiolist", "form"):
        items = items[1:]
    size = {"menu": 2, "checklist": 3, "radiolist": 3, "form": 8}.get(box_name)
    if size and options.get("item-help"):
        size += 1
    if size and (not items or len(items) % size or (box_name == "form" and options.get("item-help"))):
        real_program()

    if box_name == "textbox":
        try:
            with open(text, "rb") as f:
                text = f.read(16 * 1024 * 1024).decode("utf-8", "replace")
        except OSError as e:
            sys.stderr.write("%s: %s\n" % (text, e.strerror))
            return ESC
        text = "\n".join(clean(re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", line)) for line in text.split("\n"))
    elif box_name != "gauge":
        if options.get("colors"):
            text = re.sub(r"\\Z.", "", text)
        text = clean(text, True)

    title = options.get("title", "")
    alarm = box_name in ("yesno", "msgbox", "inputbox") and bool(
        re.search(r"\b(warning|critical|error|danger|failed|destroy|attenzione|errore)\b|\u26A0|\u274C", title, re.I))
    try:
        terminal = Terminal()
    except (OSError, termios.error):
        if box_name == "gauge":    # who writes the numbers must not find the pipe closed
            for _ in sys.stdin.buffer:
                pass
            return OK
        sys.stderr.write("manzolo-dialog: there is no terminal\n")
        return ESC
    box = Box(terminal, title, alarm)

    if box_name == "infobox":    # it stays on the screen, and the program goes on
        inner = box.widest(46, text)
        box.draw([[]] + [[("text", "  " + line)] for line in wrap(text, inner - 4)] + [[]], "", inner)
        terminal.write("\x1b[%d;1H\x1b[?25h" % terminal.size()[1])
        return OK

    def stop(number, frame):
        raise KeyboardInterrupt(number)
    for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, stop)
    result, killed = "", 0
    terminal.open()
    try:
        if box_name in ("msgbox", "textbox"):
            status = show_text(box, text, options)
        elif box_name == "yesno":
            status = ask_yes(box, text, options)
        elif box_name in ("inputbox", "passwordbox"):
            field = Field("", items[0] if items else "", box_name == "passwordbox")
            status = fill(box, text, [field], options)
            result = field.value if status == OK else ""
        elif box_name == "form":
            fields = [Field(items[n], items[n + 3]) for n in range(0, len(items), 8)]
            status = fill(box, text, fields, options)
            result = "".join(f.value + "\n" for f in fields) if status == OK else ""
        elif box_name == "gauge":
            status = progress(box, text, max(0, min(100, int(items[0]))) if items and items[0].isdigit() else 0)
        else:
            help_at = size - 1 if options.get("item-help") else None
            many = {"checklist": "check", "radiolist": "radio"}.get(box_name)
            entries = [Entry(items[n], items[n + 1], bool(many) and items[n + 2].lower() in ("on", "1", "true"),
                             items[n + help_at] if help_at else "") for n in range(0, len(items), size)]
            status, chosen = choose(box, text, entries, options, many)
            if status == OK and not many:
                result = chosen[0].tag
            elif status == OK and options.get("separate-output"):
                result = "".join(e.tag + "\n" for e in chosen)
            elif status == OK:
                result = " ".join(quoted(e.tag) if box_name == "checklist" else e.tag for e in chosen)
    except KeyboardInterrupt as e:
        status, killed = ESC, e.args[0] if e.args else signal.SIGINT
    finally:
        terminal.close()
    if killed:    # who called sees that it was stopped, not an answer
        signal.signal(killed, signal.SIG_DFL)
        os.kill(os.getpid(), killed)
    if result:
        answer(options, result)
    return status


sys.exit(main())
