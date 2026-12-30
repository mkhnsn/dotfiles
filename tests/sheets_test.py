"""Tests for sheets (dot_local/bin/executable_sheets). Standard library only:
python3 -I tests/sheets_test.py

The app files here are made up; the real ones only have to pass `sheets check`."""
import html, importlib.machinery, importlib.util, json, os, re, shutil, subprocess, sys, tempfile, unittest

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHEETS = os.path.join(REPO, "dot_local/bin/executable_sheets")

sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("sheets", SHEETS)
sheets = importlib.util.module_from_spec(importlib.util.spec_from_loader("sheets", loader))
loader.exec_module(sheets)

HEAD = '''title = "Paint"
tab = "Paint"
order = 1
apps = ["com.example.paint"]
source = "https://example.com/keys"
checked = "Paint 1.0, 2026-01-01"
'''
SECTION = '''
[[section]]
id = "draw"
name = "Draw"
'''
LINE = '''
[[section.shortcut]]
keys = ["L"]
action = "Draw a line"
label = "Line"
'''
PAINT = HEAD + SECTION + LINE
TRIGGERS = '''
[[trigger]]
name = "mic-mute"
group = "Calls"
action = "Mic: toggle mute (all apps)"
keys = ["⌃⌥⇧⌘M", "⌃⌥⌘M", "F13"]

[[trigger]]
name = "zoom-video"
group = "Calls"
action = "Camera: Zoom video"
keys = ["⌃⌥⇧⌘V"]
apps = ["us.zoom.xos"]

[[trigger]]
name = "left"
group = "Windows"
action = "Window: left half"
keys = ["⌃⌥⇧⌘←", "⌃⌥←"]
'''
REGISTRY = '''
[[shortcut]]
keys = "⇧⌘V"
owner = "raycast"
action = "Clipboard History"

[[shortcut]]
keys = "⌃⇧⌘V"
owner = "zoom"
scope = "us.zoom.xos"
action = "Start/Stop Video"

[[shortcut]]
keys = "⌘W"
owner = "app-menus"
action = "Close window"
'''


def shortcut(keys, action="Do it", extra=""):
    return f'\n[[section.shortcut]]\nkeys = {keys}\naction = "{action}"\n{extra}\n'


class Source(unittest.TestCase):
    """A made-up dotfiles source folder."""
    def setUp(self):
        self.src = tempfile.mkdtemp()
        self.write("macos/btt/triggers.toml", TRIGGERS)
        self.write("macos/shortcuts.toml", REGISTRY)
        self.write("dot_config/shell/aliases.zsh", "alias gst='git status -sb'\nalias ll=\"ls -l\"\n")

    def tearDown(self):
        shutil.rmtree(self.src)

    def write(self, path, text):
        p = os.path.join(self.src, path)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as f:
            f.write(text)

    def errors(self, text, name="paint"):
        self.write(f"shortcuts/{name}.toml", text)
        return sheets.problems(self.src)[0]

    def assertProblem(self, words, text):
        found = self.errors(text)
        self.assertEqual(len(found), 1, found)
        self.assertIn(words, found[0])
        self.assertIn("paint.toml", found[0])


class ParseKeys(unittest.TestCase):
    def test_keys_steps_and_order(self):
        for text, want in {
            "X": [("", "X")], "⌘⇧Z": [("⇧⌘", "Z")], "⌘,": [("⌘", ",")], "⌘+": [("⌘", "+")], "`": [("", "`")],
            "⌘\\": [("⌘", "\\")], "⌘K ⌘S": [("⌘", "K"), ("⌘", "S")], "C-a |": [("⌃", "A"), ("", "|")],
            "⌥Click": [("⌥", "Click")], "⇧PgUp": [("⇧", "PgUp")], "⌘1–8": [("⌘", "1–8")],
        }.items():
            with self.subTest(text):
                self.assertEqual([(s["mods"], s["key"]) for s in sheets.parse_keys(text)], want)

    def test_bad_keys_are_refused(self):
        for text in ("⌘", "", "x", "Ctrl+C", "⌘⌘C", "PageUp", "X  Y"):
            with self.subTest(text), self.assertRaises(ValueError):
                sheets.parse_keys(text)


class Problems(Source):
    def test_a_good_file_has_none(self):
        self.write("shortcuts/paint.toml", PAINT)
        self.assertEqual(sheets.problems(self.src), ([], []))

    def test_missing_app_fields(self):
        for field in ("title", "tab", "order", "source", "checked"):
            with self.subTest(field):
                self.assertProblem(field, "\n".join(l for l in PAINT.splitlines() if not l.startswith(field + " ")))

    def test_missing_section_and_shortcut_fields(self):
        self.assertProblem("id", PAINT.replace('id = "draw"\n', ""))
        self.assertProblem("name", PAINT.replace('name = "Draw"\n', ""))
        self.assertProblem("action", PAINT.replace('action = "Draw a line"\n', ""))

    def test_unknown_field_is_named(self):
        self.assertProblem("esential", PAINT + "esential = true\n")
        self.assertProblem("colour", 'colour = "red"\n' + PAINT)

    def test_wrong_types(self):
        self.assertProblem("order", PAINT.replace("order = 1", 'order = "1"'))
        self.assertProblem("essential", PAINT + 'essential = "yes"\n')
        self.assertProblem("keys", PAINT.replace('keys = ["L"]', 'keys = "L"'))

    def test_section_ids(self):
        self.assertProblem("twice", PAINT + SECTION + shortcut('["⌘B"]'))
        self.assertProblem("lowercase", PAINT.replace('id = "draw"', 'id = "Draw it"'))

    def test_empty_section(self):
        self.assertProblem("no shortcuts", PAINT + SECTION.replace("draw", "empty"))

    def test_keys_or_command(self):
        self.assertProblem("keys or command", PAINT + 'command = "line"\n')
        self.assertProblem("keys or command", PAINT.replace('keys = ["L"]\n', ""))

    def test_bad_key_is_quoted(self):
        self.assertProblem("Ctrl+C", PAINT + shortcut('["Ctrl+C"]'))

    def test_names_match_keys(self):
        self.assertProblem("names", PAINT + shortcut('["⌘W", "⇧⌘W"]', extra='names = ["Only one"]'))

    def test_a_plain_key_needs_a_label_that_fits(self):
        self.assertProblem("label", PAINT.replace('label = "Line"\n', ""))
        self.assertProblem("too long", PAINT.replace('label = "Line"', 'label = "Rectangle"'))  # 9: too wide for a key
        self.assertProblem("too long", PAINT.replace('label = "Line"', 'label = "One two three four five"'))

    def test_other_keys_need_no_label(self):
        for keys in ('["⌘B"]', '["C-a c"]', '["Click"]', '["1–9"]'):
            with self.subTest(keys):
                self.assertEqual(self.errors(PAINT + shortcut(keys)), [])

    def test_the_same_key_twice_needs_when_on_both(self):
        again = shortcut('["L"]', "Lock", 'label = "Lock"')
        self.assertProblem("L is listed twice", PAINT + again)
        self.assertProblem("L is listed twice", PAINT + again + 'when = "nothing selected"\n')
        self.assertEqual(self.errors(PAINT + 'when = "drawing"\n' + again + 'when = "nothing selected"\n'), [])

    def test_a_shared_app_needs_one_page_that_opens(self):
        self.write("shortcuts/paint.toml", PAINT)
        other = PAINT.replace("order = 1", "order = 2")
        self.assertIn("com.example.paint", self.errors(other, "other")[0])
        self.assertEqual(self.errors("opens = true\n" + other, "other"), [])
        self.write("shortcuts/paint.toml", "opens = true\n" + PAINT)
        self.assertEqual(len(sheets.problems(self.src)[0]), 1)

    def test_two_files_with_the_same_order(self):
        self.write("shortcuts/paint.toml", PAINT.replace("com.example.paint", "com.example.other"))
        self.assertIn("order", self.errors(PAINT, "other")[0])

    def test_invalid_toml_names_the_file(self):
        self.assertProblem("paint.toml", PAINT + "keys = [")

    def test_a_missing_alias(self):
        text = HEAD + SECTION + 'aliases = ["gst", "nope"]\n'
        self.assertProblem("nope", text)

    def test_mac_is_not_a_file(self):
        self.assertIn("mac", self.errors(PAINT, "mac")[0])

    def test_keys_the_mac_takes_are_warnings(self):
        self.write("shortcuts/paint.toml", PAINT + shortcut('["⇧⌘V"]', "Paste plain"))
        errors, warnings = sheets.problems(self.src)
        self.assertEqual(errors, [])
        self.assertEqual(len(warnings), 1)
        self.assertIn("Raycast", warnings[0])


class Pages(Source):
    def page(self, id_):
        return next(p for p in sheets.pages(self.src) if p["id"] == id_)

    def rows(self, page):
        return {s["action"]: s for sec in page["section"] for s in sec["shortcut"]}

    def test_order_and_mac_last(self):
        self.write("shortcuts/zebra.toml", PAINT)
        self.write("shortcuts/apple.toml", PAINT.replace("order = 1", "order = 2"))
        self.assertEqual([p["id"] for p in sheets.pages(self.src)], ["zebra", "apple", "mac"])

    def test_taken_keys(self):
        self.write("shortcuts/paint.toml", PAINT + shortcut('["⇧⌘V"]', "Paste plain")
                   + shortcut('["⌃⇧⌘V"]', "Scoped") + shortcut('["⌘W"]', "Close") + shortcut('["⌃⌥←"]', "Nudge"))
        rows = self.rows(self.page("paint"))
        self.assertEqual(rows["Paste plain"]["taken"], "Raycast")
        self.assertEqual(rows["Nudge"]["taken"], "BetterTouchTool")
        for action in ("Draw a line", "Scoped", "Close"):  # another app's key; the standard menus
            self.assertNotIn("taken", rows[action])

    def test_a_sequence_is_not_taken_by_its_second_step(self):
        self.write("shortcuts/paint.toml", PAINT + shortcut('["⌘K ⇧⌘V"]', "Chord"))
        self.assertNotIn("taken", self.rows(self.page("paint"))["Chord"])

    def test_aliases_are_filled_in(self):
        self.write("shortcuts/paint.toml", HEAD + SECTION + 'aliases = ["gst"]\n')
        self.assertEqual(self.page("paint")["section"][0]["shortcut"], [{"command": "gst", "action": "git status -sb"}])

    def test_mac_groups_triggers_then_the_registry(self):
        mac = self.page("mac")
        self.assertEqual([(s["id"], s["name"]) for s in mac["section"]],
                         [("calls", "Calls"), ("windows", "Windows"), ("raycast", "Raycast"), ("zoom", "Zoom"),
                          ("app-menus", "In most apps")])
        rows = self.rows(mac)
        self.assertEqual(rows["Mic: toggle mute"]["keys"], ["⌃⌥⇧⌘M", "⌃⌥⌘M"])  # two at most
        self.assertEqual(rows["Mic: toggle mute"]["when"], "all apps")  # the aside goes on its own line
        self.assertIn("Left half", rows)  # "Window: " only repeats the section's name


class Build(Source):
    """The site: read the written files, not how they're made."""
    def build(self, *files):
        for name, text in files or [("paint", PAINT)]:
            self.write(f"shortcuts/{name}.toml", text)
        shutil.copytree(os.path.join(REPO, "shortcuts/site"), os.path.join(self.src, "shortcuts/site"), dirs_exist_ok=True)
        self.out = os.path.join(self.src, "out")
        sheets.build(self.src, self.out)

    def read(self, path):
        with open(os.path.join(self.out, path), encoding="utf-8") as f:
            return f.read()

    def text(self, path):
        """The page's words, tags dropped."""
        return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", self.read(path))))

    def test_a_page_for_each_app_and_the_mac(self):
        self.build(("paint", PAINT), ("draw", PAINT.replace("order = 1", "order = 2").replace("com.example.paint", "com.example.draw")))
        for id_ in ("paint", "draw", "mac"):
            page = self.read(f"{id_}/index.html")
            for other in ("paint", "draw", "mac"):
                self.assertIn(f'href="../{other}/"', page)
            self.assertEqual(page.count('aria-current="page"'), 1)
        self.assertIn("Draw a line", self.text("paint/index.html"))

    def test_the_root_lists_the_pages_first_one_first(self):
        self.build(("zebra", PAINT), ("apple", PAINT.replace("order = 1", "order = 2").replace("com.example.paint", "com.example.b")))
        self.assertEqual(re.findall(r'href="([a-z-]+)/"', self.read("index.html")), ["zebra", "apple", "mac"])

    def test_nothing_is_addressed_from_the_domain_root(self):
        self.build()  # the site lives under /dotfiles/
        for path in ("index.html", "paint/index.html", "sheet.js", "sw.js"):
            self.assertNotRegex(self.read(path), r"""(href|src)=["']/|["']/(sheet|sw)\.""")
        for asset in re.findall(r'(?:href|src)="(\.\./[^"]+\.(?:css|js))"', self.read("paint/index.html")):
            self.assertTrue(os.path.exists(os.path.join(self.out, "paint", asset)), asset)

    def test_text_cant_become_markup(self):
        self.build(("paint", PAINT + shortcut("['⌘<']", "</script><b>&") + '\nwhen = "a \\"quoted\\" <i>"\n'))
        page = self.read("paint/index.html")
        self.assertNotIn("</script><b>", page)
        self.assertNotIn("<i>", page.split("<main", 1)[1].replace("<i></i>", ""))
        self.assertIn('</script><b>&', self.text("paint/index.html") + html.unescape(page))

    def test_a_quote_key_stays_inside_its_attributes(self):
        self.build(("paint", PAINT + shortcut("['⌘\"']", 'Say \\"hi\\"')))
        page = self.read("paint/index.html")
        self.assertIn('aria-label="Command Quote"', page)
        self.assertIn('data-name="Say &quot;hi&quot;"', page)

    def test_punctuation_keys_have_spoken_names(self):
        self.build(("paint", PAINT + "".join(shortcut(f'["⌘{c}"]', "Do it") for c in ",./;'[]-+`")))
        for spoken in re.findall(r'aria-label="Command ([^":]*)', self.read("paint/index.html")):
            self.assertRegex(spoken, r"^[A-Z][a-z ]+$")

    def source(self, path):
        with open(os.path.join(REPO, path)) as f:
            return f.read()

    def test_ids_are_unique_whatever_the_sections_are_called(self):
        page_ids = re.findall(r'\bid="([^"{]+)"', self.source("shortcuts/site/page.html") + self.source("dot_local/bin/executable_sheets"))
        self.assertTrue(page_ids)
        for id_ in page_ids:  # a section id can't have an underscore
            self.assertIn("_", id_)

    def test_section_links(self):
        self.build()
        page = self.read("paint/index.html")
        self.assertIn('id="draw"', page)
        self.assertIn('href="#draw"', page)
        self.assertIn("https://mkhnsn.github.io/dotfiles/paint/", page)

    def test_rows_say_when_and_who_has_the_key(self):
        self.build(("paint", PAINT + shortcut('["⇧⌘V"]', "Paste plain", 'when = "in a text box"')))
        self.assertIn("in a text box", self.text("paint/index.html"))
        self.assertIn("Raycast has this key", self.text("paint/index.html"))

    def test_caps(self):
        self.build(("paint", PAINT + shortcut('["C-a h", "C-a j"]', "Move") + shortcut('["⌃⌥⇧⌘Q"]', "Quit it")
                    + shortcut('["⇧⎋"]', "Stop")))
        words = self.text("paint/index.html")
        self.assertIn("⌃ A h / j", words)  # the shared first step once
        self.assertIn("Hyper Q", words)
        self.assertIn("Esc", words)

    def test_windows_modifiers(self):
        self.build(("paint", 'platform = "windows"\n' + PAINT + shortcut('["⌃⇧S"]', "Save as")))
        self.assertIn("Ctrl Shift S", self.text("paint/index.html"))

    def test_arrows_with_a_modifier_take_one_key(self):
        self.build(("paint", PAINT + shortcut('["⌃⇧Arrows"]', "Nudge")))
        self.assertIn("⌃ ⇧ Arrows", self.text("paint/index.html"))
        self.write("shortcuts/paint.toml", PAINT + shortcut('["Arrows"]', "Nudge", 'label = "Nudge"'))
        self.assertIn("Arrows needs a modifier", " ".join(sheets.problems(self.src)[0]))

    def test_a_windows_keyboard(self):
        self.build(("paint", 'platform = "windows"\n' + PAINT + shortcut('["⌃L"]', "Layers") + shortcut('["⌥↩"]', "Properties") + shortcut('["⇧⎋"]', "Stop")))
        page = self.read("paint/index.html")
        self.assertNotRegex(self.text("paint/index.html").split("Draw a line")[0], "[⌃⌥⌘]")
        for legend in ("Ctrl", "Alt", "Win", "Enter"):
            self.assertIn(f"<b>{legend}</b>", page)
        self.assertIn("Ctrl L: Layers", page)
        self.assertIn('aria-label="Alt Enter"', page)
        self.assertIn('aria-label="Shift Escape"', page)
        self.assertIn("<kbd>Enter</kbd>", page)
        self.assertIn("<b>⌘</b>", self.read("mac/index.html"))

    def key(self, legend):
        return re.search(rf'<button[^>]*data-key="{re.escape(html.escape(legend))}".*?</button>', self.read("paint/index.html"), re.S)

    def test_keyboard(self):
        self.build(("paint", PAINT + shortcut('["⇧L"]', "Lock") + shortcut('["`", "~"]', "Net", 'label = "Net"')
                    + shortcut('["+"]', "Next", 'label = "Layer"') + shortcut('["⌘<"]', "Router")
                    + shortcut('["Space"]', "Zero", 'label = "Zero"') + shortcut('["↑"]', "Up", 'label = "Up"')))
        self.assertIn("Line", self.key("L").group())
        self.assertEqual(self.key("L").group().count("<u"), 1)  # ⇧L is a dot
        for legend, label in (("`", "Net"), ("+", "Layer"), ("Space", "Zero"), ("↑", "Up")):
            self.assertIn(label, self.key(legend).group())
        self.assertIsNotNone(self.key(","))  # < is on the , key
        self.assertIsNone(self.key("K"))  # nothing on it: not a button

    def test_a_key_with_two_jobs_shows_the_essential_one(self):
        self.build(("paint", PAINT + 'when = "drawing"\n'
                    + shortcut('["L"]', "Lock", 'label = "Lock"\nessential = true\nwhen = "not drawing"')))
        self.assertIn("<span>Lock</span>", self.key("L").group())

    def test_dots_show_each_section_once(self):
        self.build(("paint", PAINT + shortcut('["⇧L"]', "Lock") + shortcut('["⌥L"]', "Loop")))
        self.assertEqual(self.key("L").group().count("<u"), 1)

    def test_essentials_only_needs_essentials(self):
        self.build(("paint", PAINT + "essential = true\n"))
        self.assertIn('id="essential_"', self.read("paint/index.html"))
        self.assertNotIn('id="essential_"', self.read("mac/index.html"))

    def test_a_page_of_sequences_has_no_keyboard(self):
        self.build(("paint", HEAD + SECTION + shortcut('["C-a c"]', "New tab")))
        self.assertNotIn('class="board"', self.read("paint/index.html"))

    def test_the_offline_copy_covers_every_file_and_changes_with_them(self):
        self.build()
        before = self.read("sw.js")
        listed = json.loads(re.search(r"const FILES = (\[.*?\]);", before).group(1))
        self.assertEqual(sorted(listed), ["./", "mac/", "paint/", "sheet.css", "sheet.js"])
        self.build(("paint", PAINT.replace("Draw a line", "Draw a curve")))
        self.assertNotEqual(self.read("sw.js"), before)
        again = self.read("sw.js")
        self.build(("paint", PAINT.replace("Draw a line", "Draw a curve")))
        self.assertEqual(self.read("sw.js"), again)


class Open(Source):
    SITE = "https://mkhnsn.github.io/dotfiles/"

    def setUp(self):
        super().setUp()
        self.bin = os.path.join(self.src, "bin")
        os.makedirs(self.bin)
        self.stub("open", f'printf "%s\\n" "$@" > {self.src}/opened')
        self.stub("osascript", "exit 1")
        self.write("shortcuts/paint.toml", PAINT)
        self.front("com.example.paint")

    def stub(self, name, body):
        p = os.path.join(self.bin, name)
        with open(p, "w") as f:
            f.write(f"#!/bin/sh\n{body}\n")
        os.chmod(p, 0o755)

    def front(self, bundle):
        self.stub("lsappinfo", f"""case "$*" in front) echo ASN:0x1 ;; *bundleid*) echo 'bundleID="{bundle}"' ;; esac""")

    def open(self, *args, python=sys.executable, path=None):
        env = {"HOME": self.src, "PATH": path or self.bin + ":" + os.environ["PATH"], "CHEZMOI_SOURCE_DIR": self.src}
        return subprocess.run([python, SHEETS, "open", *args], capture_output=True, text=True, env=env)

    def assertOpens(self, address, *args, **kw):
        r = self.open(*args, **kw)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(os.path.join(self.src, "opened")) as f:
            self.assertEqual(f.read().split("\n")[:-1], ["-na", "Google Chrome", "--args", f"--app={self.SITE}{address}"])

    def test_a_page_and_a_section(self):
        self.assertOpens("paint/", "paint")
        self.assertOpens("paint/#draw", "paint#draw")
        self.assertOpens("mac/#calls", "mac#calls")

    def test_the_app_in_front_or_the_root(self):
        self.assertOpens("paint/")
        self.front("com.example.nothing")
        self.assertOpens("")

    def test_the_page_that_opens_when_apps_share_one(self):
        self.write("shortcuts/other.toml", "opens = true\n" + PAINT.replace("order = 1", "order = 2"))
        self.assertOpens("other/")

    def test_the_window_title_picks_the_page(self):
        self.write("shortcuts/paint.toml", 'opens = true\nwindow = "Canvas"\n' + PAINT)
        self.write("shortcuts/other.toml", 'window = "Layers"\n' + PAINT.replace("order = 1", "order = 2"))
        self.stub("osascript", 'echo "a file — Layers"')
        self.assertOpens("other/")
        self.stub("osascript", "exit 1")  # no Accessibility access: the page that opens
        self.assertOpens("paint/")

    def test_broken_mac_files_dont_stop_the_apps(self):
        for path, text in (("macos/btt/triggers.toml", "trigger = "), ("macos/shortcuts.toml", REGISTRY.replace("⇧⌘V", "⌘Enter", 1)),
                           ("macos/shortcuts.toml", "[[shortcut]]\nkeys = 5\n")):
            with self.subTest(text[:40]):
                self.write("macos/btt/triggers.toml", TRIGGERS)
                self.write("macos/shortcuts.toml", REGISTRY)
                self.write(path, text)
                self.assertOpens("paint/", "paint")
                self.assertOpens("paint/")
                r = self.open("mac")
                self.assertEqual(r.returncode, 1)
                self.assertIn(path, r.stderr)
                self.assertNotIn("Traceback", r.stderr)
                self.assertIn(path, " ".join(sheets.problems(self.src)[0]))

    def test_unknown_names_list_the_known_ones(self):
        for arg, words in (("pain", "paint"), ("paint#drew", "draw")):
            r = self.open(arg)
            self.assertEqual(r.returncode, 1)
            self.assertIn(words, r.stderr)
            self.assertFalse(os.path.exists(os.path.join(self.src, "opened")))

    def test_a_broken_file_doesnt_stop_the_others(self):
        self.write("shortcuts/other.toml", "title = ")
        self.assertOpens("paint/")

    @unittest.skipUnless(os.path.exists("/opt/homebrew/bin/python3"), "needs macOS with Homebrew's Python")
    def test_opens_from_btts_bare_path(self):
        self.assertOpens("paint/", python="/usr/bin/python3", path=self.bin + ":/usr/bin:/bin")


TMUX = HEAD.replace('title = "Paint"', 'title = "tmux"') + '''
[[section]]
id = "tabs"
name = "Tabs"
''' + shortcut('["C-a c"]', "New tab") + shortcut('["C-a n", "C-a p"]', "Next / previous") + shortcut('["C-a 1–9"]', "Go to tab") + '''
[[section]]
id = "copy"
name = "Copy"
''' + shortcut('["C-a [ v"]', "Select", 'when = "in scroll mode"') + shortcut('["C-a $"]', 'Say \\"hi\\" to `x`') + '''
[[section]]
id = "other"
name = "Other"
''' + shortcut('["C-a ?"]', "Help") + shortcut('["C-a C-s"]', "Save") + shortcut('["Drag"]', "Copy too")


class TmuxHelp(Source):
    POPUP = 'bind ? display-popup -E -T " keys " -w {} -h {} "~/.config/tmux/keys.sh"\n'
    HINT_ROW = 'set -g status-format[1] "#[dim] ^a #[bold]#[fg=blue]{}#[nobold]#[dim]#[fg=default] tab"\n'

    def setUp(self):
        super().setUp()
        self.write("shortcuts/tmux.toml", TMUX)
        self.write("dot_config/tmux/portable.conf", self.HINT_ROW.format("c"))
        self.write("dot_config/tmux/executable_keys.sh", "")
        self.write("dot_config/tmux/tmux.conf", self.POPUP.format(66, 26))

    def generate(self):
        r = subprocess.run([sys.executable, "-I", SHEETS, "generate"], capture_output=True, text=True,
                           env={**os.environ, "CHEZMOI_SOURCE_DIR": self.src})
        self.assertEqual(r.returncode, 0, r.stderr)

    def screen(self):
        """What the popup shows, without colors."""
        self.generate()
        r = subprocess.run(["zsh", "-f", os.path.join(self.src, "dot_config/tmux/executable_keys.sh")],
                           input="x", capture_output=True, text=True)
        return re.sub(r"\x1b\[[\d;]*m", "", r.stdout)

    @unittest.skipUnless(shutil.which("zsh"), "needs zsh")
    def test_two_columns_then_the_last_section(self):
        lines = [l.split() for l in self.screen().splitlines() if l.strip()]
        self.assertEqual(lines[1:7], [["Tabs", "Copy"], ["c", "New", "tab", "v", "Select"],
                                      ["n", "p", "Next", "/", "previous", "$", "Say", '"hi"', "to", "`x`"],
                                      ["1-9", "Go", "to", "tab"], ["Other"],
                                      ["?", "Help", "drag", "Copy", "too"]])
        self.assertEqual(lines[7], ["C-s", "Save"])

    @unittest.skipUnless(shutil.which("zsh"), "needs zsh")
    def test_the_screen_prints_text_as_it_is(self):
        text = r"$HOME \n %d $(id) ${b} \e[1m !!"
        self.write("shortcuts/tmux.toml", TMUX + shortcut('["C-a z"]').replace('"Do it"', f"'{text}'"))
        self.assertIn(text, self.screen())

    def test_only_keys_pressed_after_c_a_are_colored(self):
        self.generate()
        with open(os.path.join(self.src, "dot_config/tmux/executable_keys.sh")) as f:
            script = f.read()
        self.assertRegex(script, r"\$\{b\}c +\$\{r\}New tab")
        self.assertRegex(script, r"\$\{g\}Copy")  # the second section's color
        self.assertRegex(script, r"\$\{r\}New tab +v +Select")  # in scroll mode
        self.assertRegex(script, r"[^}]drag +Copy too")

    def test_missing_pieces_are_errors(self):
        self.generate()
        for path, text in (("shortcuts/tmux.toml", None), ("dot_config/tmux/portable.conf", None), ("dot_config/tmux/tmux.conf", None),
                           ("dot_config/tmux/tmux.conf", "# no popup\n"), ("dot_config/tmux/portable.conf", "# no row\n")):
            with self.subTest(path=path, text=text):
                self.setUp()
                self.generate()
                if text is None:
                    os.remove(os.path.join(self.src, path))
                else:
                    self.write(path, text)
                self.assertIn(os.path.basename(path), " ".join(sheets.problems(self.src)[0]))

    def test_the_popup_size_comes_from_tmux_conf(self):
        self.generate()
        self.write("dot_config/tmux/tmux.conf", self.POPUP.format(40, 12))
        self.assertIn("room for 38 × 10", " ".join(sheets.problems(self.src)[0]))

    def test_generate_says_when_the_list_is_broken(self):
        self.write("shortcuts/tmux.toml", "title = ")
        r = subprocess.run([sys.executable, "-I", SHEETS, "generate"], capture_output=True, text=True,
                           env={**os.environ, "CHEZMOI_SOURCE_DIR": self.src})
        self.assertEqual(r.returncode, 1)
        self.assertIn("run sheets check", r.stderr)

    def test_check_wants_the_generated_file(self):
        self.assertIn("run sheets generate", " ".join(sheets.problems(self.src)[0]))
        self.generate()
        self.assertEqual(sheets.problems(self.src)[0], [])

    def test_a_screen_too_big_for_the_popup_is_an_error(self):
        self.generate()
        for more in (shortcut('["C-a z"]', "A name much too long for half of the popup's width"),
                     "".join(shortcut(f'["C-a {c}"]', "More") for c in "abdefghijklmoqrstuvwxyzABCDEFGHIJKLMNOPQRSTU")):
            with self.subTest(more[:60]):
                self.write("shortcuts/tmux.toml", TMUX + more)
                self.assertIn("doesn't fit", " ".join(sheets.problems(self.src)[0]))

    def test_the_hint_row_names_only_listed_keys(self):
        self.generate()
        for keys, missing in (("c n p", None), ("np", None), ("1-9", None), ("v", None), ("k", "k"), ("nk", "nk")):
            with self.subTest(keys):
                self.write("dot_config/tmux/portable.conf", self.HINT_ROW.format(keys))
                errors = sheets.problems(self.src)[0]
                self.assertEqual(len(errors), 0 if missing is None else 1, errors)
                if missing:
                    self.assertIn(f"hint row has {missing}", errors[0])


class Command(Source):
    def run_check(self):
        return subprocess.run([sys.executable, "-I", SHEETS, "check"], capture_output=True, text=True,
                              env={**os.environ, "CHEZMOI_SOURCE_DIR": self.src})

    def test_check_exits_by_result(self):
        self.write("shortcuts/paint.toml", PAINT)
        ok = self.run_check()
        self.assertEqual((ok.returncode, ok.stdout), (0, "ok: 1 shortcut in 1 app\n"), ok.stderr)
        self.write("shortcuts/paint.toml", PAINT + "esential = true\n")
        bad = self.run_check()
        self.assertEqual(bad.returncode, 1)
        self.assertIn("esential", bad.stderr)

    def test_help_describes_the_fields(self):
        r = subprocess.run([sys.executable, "-I", SHEETS, "--help"], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0)
        self.assertIn("essential      true", r.stdout)
        r = subprocess.run([sys.executable, "-I", SHEETS, "nope"], capture_output=True, text=True)
        self.assertEqual(r.returncode, 2)
        self.assertIn("or the one viewed last when it has none", r.stdout)

    def test_the_real_files_pass(self):
        self.assertEqual(sheets.problems(REPO)[0], [])


if __name__ == "__main__":
    unittest.main()
