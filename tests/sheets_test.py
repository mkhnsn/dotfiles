"""Tests for sheets (dot_local/bin/executable_sheets). Standard library only:
python3 -I tests/sheets_test.py

The app files here are made up; the real ones only have to pass `sheets check`."""
import importlib.machinery, importlib.util, os, shutil, subprocess, sys, tempfile, unittest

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
action = "Mic: toggle mute"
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
        self.assertProblem("too long", PAINT.replace('label = "Line"', 'label = "Construction"'))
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
        self.assertIn("Left half", rows)  # "Window: " only repeats the section's name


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

    def test_the_real_files_pass(self):
        self.assertEqual(sheets.problems(REPO)[0], [])


if __name__ == "__main__":
    unittest.main()
