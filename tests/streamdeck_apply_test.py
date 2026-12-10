"""Tests for streamdeck-apply (dot_local/bin/executable_streamdeck-apply). Standard library only:
python3 -I tests/streamdeck_apply_test.py

Validation, the hotkey glyphs and the plan are pure and tested directly. Applying runs against a
fake helper that speaks the same newline-delimited JSON-RPC on stdio as the app's, so the real
Stream Deck is never touched."""
import importlib.machinery, importlib.util, io, json, os, shutil, stat, sys, tempfile, textwrap, unittest

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOL = os.path.join(REPO, "dot_local/bin/executable_streamdeck-apply")

sys.dont_write_bytecode = True
_loader = importlib.machinery.SourceFileLoader("streamdeck_apply_mod", TOOL)
S = importlib.util.module_from_spec(importlib.util.spec_from_loader("streamdeck_apply_mod", _loader))
_loader.exec_module(S)

FAKE = textwrap.dedent('''\
    #!%(python)s
    """A stand-in for the Stream Deck helper. State and a call log live in the directory in FAKE_DIR."""
    import json, os, sys, time
    D = os.environ["FAKE_DIR"]
    CFG = json.load(open(os.path.join(D, "config.json")))
    log = open(os.path.join(D, "calls.log"), "a")
    n = {"id": 0}
    state = {"front": None, "actions": {}, "layers": {}, "profiles": list(CFG.get("profiles", [])), "fails": CFG.get("not_displayed", 0)}


    def uid(prefix):
        n["id"] += 1
        return "%%s-%%d" %% (prefix, n["id"])


    def text(obj, error=False):
        return {"content": [{"type": "text", "text": obj if isinstance(obj, str) else json.dumps(obj)}], "isError": error}


    def tool(name, a):
        if name != "generation_start" and a.get("generation_id") != "gen-1":
            return text("generation_id is required", True)
        if name == "generation_start":
            return text({"generation_id": "gen-1"})
        if name == "device_list":
            return text({"devices": CFG["devices"]})
        if name == "profile_list":
            if CFG.get("bad_profile_list"):
                return text({"items": []})
            return text({"profiles": [dict(app_path="", device_id="dev-xl", layer_count=1, **p) for p in state["profiles"]]})
        if name == "profile_create":
            pid = uid("profile")
            state["profiles"].append({"id": pid, "name": a["name"]})
            state["layers"][pid] = [{"id": "pin-" + pid, "page_index": -1, "is_pinned": True},
                                    {"id": "layer-" + pid, "page_index": 0, "is_pinned": False}]
            return text({"device_id": a["device_id"], "id": pid, "layers": state["layers"][pid]})
        if name == "layer_list":
            return text({"layers": state["layers"][a["profile_id"]]})
        if name == "layer_create":
            layers = state["layers"][a["profile_id"]]
            layer = {"id": uid("layer"), "page_index": len(layers) - 1, "is_pinned": False}
            layers.append(layer)
            return text({"name": "", "layer_summary": True} if CFG.get("quiet_layer") else layer)
        if name == "profile_switch":
            state["front"] = a["layer_id"]
            return text({"ok": True})
        if name in ("action_place", "action_set_icon", "container_add_action", "action_delete"):
            owner = state["actions"].get(a.get("action_id") or a.get("container_id"), {})
            layer = a.get("layer_id") or owner.get("layer")
            if state["fails"] > 0:  # the front app changed: the deck flips back to its own page
                state["fails"] -= 1
                state["front"] = None
            if state["front"] != layer:
                return text("Layer is not displayed on its device; call profile_switch with layer_id='%%s' first" %% layer, True)
            if name == "action_place":
                aid = uid("action")
                state["actions"][aid] = {"layer": layer, "col": a["col"], "row": a["row"]}
                return text({"id": aid} if not CFG.get("quiet_place") else {"placed": True})
            return text({"ok": True})
        if name == "layer_list_actions":
            return text({"actions": [dict(id=k, col=v["col"], row=v["row"]) for k, v in state["actions"].items()
                                     if v["layer"] == a["layer_id"]]})
        if name == "profile_set_app":
            return text({"ok": True})
        return text("unknown tool " + name, True)


    def send(obj):
        if CFG.get("noise"):
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/message", "params": {}}) + "\\n")
            sys.stdout.write("not json at all\\n")
            sys.stdout.write("[1, 2]\\n")
        sys.stdout.write(json.dumps(obj) + "\\n")
        sys.stdout.flush()


    for line in sys.stdin:
        msg = json.loads(line)
        if "id" not in msg:
            continue
        if msg["method"] == "initialize":
            res = {"protocolVersion": "2025-03-26", "capabilities": {}, "serverInfo": {"name": "fake"}}
        else:
            p = msg["params"]
            log.write(json.dumps([p["name"], p["arguments"]]) + "\\n")
            log.flush()
            if p["name"] == CFG.get("silent"):
                time.sleep(2)
                continue
            if p["name"] == CFG.get("rpc_error"):
                send({"jsonrpc": "2.0", "id": msg["id"], "error": {"code": -32000, "message": "boom"}})
                continue
            res = tool(p["name"], p["arguments"])
        send({"jsonrpc": "2.0", "id": msg["id"], "result": res})
''')

XL = {"id": "dev-xl", "type": "Stream Deck XL", "button_layout": {"columns": 8, "rows": 4}}

SPEC = textwrap.dedent('''\
    name = "Demo"
    device = "Stream Deck XL"
    app = "/Applications/Demo.app"

    [style]
    font_size = 10

    [[page]]
    [[page.key]]
    at = [0, 0]
    title = "One"
    group = "app"
    hotkey = "⌘T"
    [[page.key]]
    at = [1, 0]
    title = "Two\\nlines"
    size = 16
    hotkey = "⌃⌥⇧⌘H"
    [[page.key]]
    at = [2, 0]
    title = "Multi"
    group = "tmux"
    steps = ["⌃A", "C"]

    [[page]]
    [[page.key]]
    at = [0, 0]
    hotkey = "⌘K"
''')


def make_src(spec_text=SPEC, groups=("app", "tmux")):
    src = tempfile.mkdtemp()
    os.makedirs(os.path.join(src, "macos/streamdeck/profiles"))
    os.makedirs(os.path.join(src, "macos/streamdeck/icons"))
    for g in groups:
        open(os.path.join(src, f"macos/streamdeck/icons/{g}.png"), "wb").close()
    if spec_text is not None:
        with open(os.path.join(src, "macos/streamdeck/profiles/Demo.toml"), "w", encoding="utf-8") as f:
            f.write(spec_text)
    return src


def problems_for(spec_text, groups=("app", "tmux")):
    src = make_src(spec_text, groups)
    try:
        return S.load_specs(src)[1]
    finally:
        shutil.rmtree(src)


class Hotkeys(unittest.TestCase):
    def test_modifiers_come_out_in_one_order(self):
        want = {"press": {"modifiers": ["Ctrl", "Opt", "Shift", "Cmd"], "key": "H"}}
        self.assertEqual(S.parse_hotkey("⌃⌥⇧⌘H"), want)
        self.assertEqual(S.parse_hotkey("⌘⇧⌥⌃H"), want)

    def test_keys_and_glyphs(self):
        for glyphs, mods, key in [
            ("⌘T", ["Cmd"], "T"), ("C", [], "C"), ("⌃⌥←", ["Ctrl", "Opt"], "Left"),
            ("⌃⌥→", ["Ctrl", "Opt"], "Right"), ("⌃⌥⇧↑", ["Ctrl", "Opt", "Shift"], "Up"),
            ("⌃⌥⇧↓", ["Ctrl", "Opt", "Shift"], "Down"), ("⇧⌘↩", ["Shift", "Cmd"], "Return"),
            ("⌘[", ["Cmd"], "BracketLeft"), ("⌘]", ["Cmd"], "BracketRight"),
            ("⇧\\", ["Shift"], "Backslash"), ("⌘-", ["Cmd"], "Minus"), ("⌘=", ["Cmd"], "Equal"),
            ("⇧⌘,", ["Shift", "Cmd"], "Comma"), ("⇧/", ["Shift"], "Slash"), ("⌘0", ["Cmd"], "0"),
            ("⌃F13", ["Ctrl"], "F13"),
        ]:
            self.assertEqual(S.parse_hotkey(glyphs), {"press": {"modifiers": mods, "key": key}}, glyphs)

    def test_unreadable_hotkeys(self):
        for bad in ("", "⌘", "⌘⌘T", "⌘t", "⌘F21", "⌘Tab", "T⌘", "⌘TT", None, 5):
            self.assertIsNone(S.parse_hotkey(bad), repr(bad))


class Validation(unittest.TestCase):
    def test_the_demo_spec_is_valid(self):
        self.assertEqual(problems_for(SPEC), [])

    def test_the_committed_specs_are_valid(self):
        self.assertEqual(S.load_specs(REPO)[1], [])

    def test_unknown_keys(self):
        p = problems_for(SPEC.replace('[style]', 'colour = 1\n[style]\nbogus = 1', 1).replace('size = 16', 'size = 16\nwhat = 1'))
        self.assertTrue(any("unknown key 'colour'" in x for x in p), p)
        self.assertTrue(any("unknown style key 'bogus'" in x for x in p), p)
        self.assertTrue(any("unknown key 'what'" in x for x in p), p)

    def test_position_outside_the_device(self):
        p = problems_for(SPEC.replace("at = [2, 0]", "at = [8, 0]"))
        self.assertEqual(len(p), 1)
        self.assertIn("outside Stream Deck XL's 8×4 keys", p[0])
        self.assertTrue(any("outside" in x for x in problems_for(SPEC.replace("at = [2, 0]", "at = [2, 4]"))))

    def test_two_keys_on_one_position(self):
        p = problems_for(SPEC.replace("at = [2, 0]", "at = [0, 0]"))
        self.assertEqual(len(p), 1)
        self.assertIn("already key 1", p[0])

    def test_hotkeys_and_steps(self):
        self.assertTrue(any("can't read hotkey" in x for x in problems_for(SPEC.replace('"⌘T"', '"⌘Tab"'))))
        self.assertTrue(any("can't read step 'Ctrl'" in x for x in problems_for(SPEC.replace('"⌃A"', '"Ctrl"'))))
        self.assertTrue(any("needs one of hotkey or steps" in x for x in problems_for(SPEC.replace('hotkey = "⌘T"', ''))))
        both = SPEC.replace('hotkey = "⌘T"', 'hotkey = "⌘T"\nsteps = ["C"]')
        self.assertTrue(any("needs one of hotkey or steps" in x for x in problems_for(both)))

    def test_icons_must_exist(self):
        p = problems_for(SPEC, groups=("app",))
        self.assertEqual(len(p), 1)
        self.assertIn("no background macos/streamdeck/icons/tmux.png", p[0])

    def test_device_style_and_app(self):
        self.assertTrue(any("device must be" in x for x in problems_for(SPEC.replace("Stream Deck XL", "Stream Deck 9000"))))
        self.assertTrue(any("font_size" in x for x in problems_for(SPEC.replace("font_size = 10", "font_size = 30"))))
        self.assertTrue(any("font_size" in x for x in problems_for(SPEC.replace("size = 16", "size = 2"))))
        self.assertTrue(any("color" in x for x in problems_for(SPEC.replace("font_size = 10", 'color = "red"'))))
        self.assertTrue(any("app must be" in x for x in problems_for(SPEC.replace("/Applications/Demo.app", "Demo"))))

    def test_oddly_shaped_specs_are_reported_not_crashed_on(self):
        head = 'name = "Demo"\ndevice = "Stream Deck XL"\n'
        for text in ('name = "Demo"\ndevice = ["x"]\n[[page]]\n', 'name = 5\ndevice = "Stream Deck XL"\n[[page]]\n',
                     head + 'style = "x"\n[[page]]\n', head + "page = [1]\n", head + '[[page]]\nkey = "x"\n',
                     head + "[[page]]\nkey = [1]\n", head + "[[page]]\n[page.key]\nat = [0, 0]\n",
                     head + '[[page]]\n[[page.key]]\nat = "x"\ngroup = 3\nsteps = 4\n'):
            self.assertTrue(problems_for(text), text)

    def test_toml_that_doesnt_parse(self):
        p = problems_for("name = ")
        self.assertEqual(len(p), 1)
        self.assertTrue(p[0].startswith("Demo.toml: "))

    def test_a_page_is_required_and_names_are_unique(self):
        self.assertTrue(any("at least one [[page]]" in x for x in problems_for('name = "Demo"\ndevice = "Stream Deck XL"\n')))
        src = make_src()
        try:
            shutil.copy(os.path.join(src, "macos/streamdeck/profiles/Demo.toml"), os.path.join(src, "macos/streamdeck/profiles/Other.toml"))
            self.assertTrue(any("more than one spec" in x for x in S.load_specs(src)[1]))
        finally:
            shutil.rmtree(src)


class Plan(unittest.TestCase):
    def setUp(self):
        self.src = make_src()
        self.addCleanup(shutil.rmtree, self.src)
        self.spec = S.load_specs(self.src)[0][0][1]

    def test_order_and_count(self):
        steps = S.plan(self.spec, self.src)
        self.assertEqual([s["tool"] for s in steps], [
            "profile_create",
            "profile_switch", "action_place", "action_set_icon", "action_place",
            "action_place", "container_add_action", "container_add_action", "action_set_icon",
            "layer_create", "profile_switch", "action_place",
            "profile_set_app"])

    def test_keys_carry_their_settings_and_style(self):
        steps = S.plan(self.spec, self.src)
        one, two, multi = [s for s in steps if s["tool"] == "action_place"][:3]
        self.assertEqual(one["args"]["settings"], {"press": {"modifiers": ["Cmd"], "key": "T"}})
        self.assertEqual(one["args"]["action_type"], S.HOTKEY)
        self.assertEqual((one["args"]["col"], one["args"]["row"], one["args"]["title"]), (0, 0, "One"))
        self.assertEqual(one["args"]["style"], {"alignment": "middle", "bold": True, "color": "#d8d8d8", "font_family": "Arial",
                                                "font_size": 10, "italic": False, "outline": 0, "underline": False, "visible": True})
        self.assertEqual(two["args"]["style"]["font_size"], 16)
        self.assertEqual(multi["args"]["action_type"], S.ROUTINE)
        self.assertNotIn("settings", multi["args"])
        kids = [s["args"]["settings"]["press"] for s in steps if s["tool"] == "container_add_action"]
        self.assertEqual(kids, [{"modifiers": ["Ctrl"], "key": "A"}, {"modifiers": [], "key": "C"}])

    def test_icons_are_absolute_paths_under_the_source(self):
        icons = [s["args"]["icon"] for s in S.plan(self.spec, self.src) if s["tool"] == "action_set_icon"]
        self.assertEqual(icons, [os.path.join(self.src, "macos/streamdeck/icons/app.png"),
                                 os.path.join(self.src, "macos/streamdeck/icons/tmux.png")])

    def test_app_link_is_last_and_optional(self):
        self.assertEqual(S.plan(self.spec, self.src)[-1]["args"], {"profile_id": "$profile", "app_path": "/Applications/Demo.app"})
        self.assertNotIn("profile_set_app", [s["tool"] for s in S.plan({**self.spec, "app": ""}, self.src)])

    def test_the_ghostty_spec(self):
        specs, problems = S.load_specs(REPO)
        self.assertEqual(problems, [])
        spec = dict(specs)["Ghostty.toml"]
        steps = S.plan(spec, REPO)
        tools = [s["tool"] for s in steps]
        self.assertEqual(tools[:2], ["profile_create", "profile_switch"])
        self.assertEqual(tools[-1], "profile_set_app")
        self.assertEqual(tools.count("action_place"), 31)
        self.assertEqual(tools.count("container_add_action"), 20)  # 10 tmux keys, a prefix and a key each
        self.assertEqual(tools.count("action_set_icon"), 31)
        self.assertEqual(len(steps), 1 + 1 + 31 + 20 + 31 + 1)
        # Each key's calls come together, in file order: place, its steps, its icon.
        placed = [s for s in steps if s["tool"] == "action_place"]
        self.assertEqual([(s["args"]["col"], s["args"]["row"]) for s in placed][:3], [(0, 0), (1, 0), (2, 0)])
        self.assertEqual(placed[0]["args"]["title"], "?")
        self.assertEqual(placed[0]["args"]["style"]["font_size"], 18)
        self.assertEqual(placed[0]["args"]["settings"]["press"], {"modifiers": ["Ctrl", "Opt", "Shift", "Cmd"], "key": "H"})
        self.assertEqual(spec["app"], "/Applications/Ghostty.app")

    def test_plan_lines_start_with_the_shared_calls(self):
        lines = S.plan_lines(S.load_specs(self.src)[0], self.src)
        self.assertTrue(lines[1].startswith("generation_start "))
        self.assertEqual(lines[2], "device_list {}")
        self.assertTrue(lines[4].startswith("profile_list "))
        self.assertTrue(lines[5].startswith("profile_create "))


class Apply(unittest.TestCase):
    def setUp(self):
        self.src = make_src()
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.src)
        self.addCleanup(shutil.rmtree, self.dir)
        self.helper = os.path.join(self.dir, "helper")
        with open(self.helper, "w") as f:
            f.write(FAKE % {"python": sys.executable})
        os.chmod(self.helper, os.stat(self.helper).st_mode | stat.S_IXUSR)
        self.env = {"STREAMDECK_MCP": self.helper, "FAKE_DIR": self.dir, "STREAMDECK_SETTLE": "0"}

    def run_tool(self, *argv, **config):
        with open(os.path.join(self.dir, "config.json"), "w") as f:
            json.dump({"devices": [XL], **config}, f)
        open(os.path.join(self.dir, "calls.log"), "w").close()
        old = {k: os.environ.get(k) for k in self.env}
        os.environ.update(self.env)
        out = io.StringIO()
        try:
            code = S.main(["--source", self.src, *argv], out=out)
        finally:
            for k, v in old.items():
                if v is None:
                    os.environ.pop(k, None)
                else:
                    os.environ[k] = v
        return code, out.getvalue(), self.calls()

    def calls(self):
        with open(os.path.join(self.dir, "calls.log")) as f:
            return [json.loads(line) for line in f]

    def test_builds_the_profile(self):
        code, out, calls = self.run_tool()
        self.assertEqual(code, 0, out)
        self.assertEqual([c[0] for c in calls], [
            "generation_start", "device_list", "profile_list", "profile_create",
            "profile_switch", "action_place", "action_set_icon", "action_place",
            "action_place", "container_add_action", "container_add_action", "action_set_icon",
            "layer_list", "layer_create", "layer_list", "profile_switch", "action_place", "profile_set_app"])
        self.assertIn("Demo: created on the Stream Deck XL: 2 page(s), 4 keys, 2 steps, 2 backgrounds, linked to /Applications/Demo.app", out)
        by = {}
        for name, args in calls:
            by.setdefault(name, []).append(args)
        self.assertEqual(by["profile_create"][0]["device_id"], "dev-xl")
        pid = "profile-1"
        # Ids from earlier results reach later calls: the first page, the new page, the keys.
        # Keys go to the page_index 0 layer, not the pinned one the app lists first.
        self.assertEqual(by["action_place"][0]["layer_id"], "layer-" + pid)
        self.assertNotEqual(by["action_place"][0]["layer_id"], "pin-" + pid)
        self.assertEqual(by["action_place"][3]["layer_id"], "layer-5")
        self.assertEqual(by["container_add_action"][0]["container_id"], "action-4")
        self.assertEqual(by["action_set_icon"][0]["action_id"], "action-2")
        self.assertEqual(by["action_set_icon"][1]["action_id"], "action-4")
        self.assertEqual(by["profile_set_app"][0], {"generation_id": "gen-1", "profile_id": pid, "app_path": "/Applications/Demo.app"})
        self.assertEqual(by["layer_create"][0]["profile_id"], pid)

    def test_skips_a_profile_that_exists(self):
        code, out, calls = self.run_tool(profiles=[{"id": "p9", "name": "Demo"}])
        self.assertEqual(code, 0, out)
        self.assertIn("Demo: already on the Stream Deck XL, skipped", out)
        self.assertEqual([c[0] for c in calls], ["generation_start", "device_list", "profile_list"])

    def test_replace_deletes_nothing(self):
        code, out, calls = self.run_tool("--replace", profiles=[{"id": "p9", "name": "Demo"}])
        self.assertEqual(code, 1)
        self.assertIn("Remove it in the Stream Deck app", out)
        self.assertEqual([c[0] for c in calls], ["generation_start", "device_list", "profile_list"])

    def test_skips_a_device_that_isnt_connected(self):
        code, out, calls = self.run_tool(devices=[{"id": "d", "type": "Stream Deck +", "button_layout": {"columns": 4, "rows": 2}}])
        self.assertEqual(code, 0, out)
        self.assertIn("skipped, no Stream Deck XL is connected", out)
        self.assertEqual([c[0] for c in calls], ["generation_start", "device_list"])

    def test_retries_when_the_page_isnt_displayed(self):
        code, out, calls = self.run_tool(not_displayed=3)  # the deck flips away on the first 3 live calls
        self.assertEqual(code, 0, out)
        names = [c[0] for c in calls]
        # Each refusal is followed by a switch back to the page and the same call again.
        self.assertEqual(names.count("profile_switch"), 2 + 3)
        self.assertEqual(names.count("action_place"), 4 + 3)
        first = [c for c in calls if c[0] == "action_place"][:4]
        self.assertEqual(first[0], first[1])
        self.assertEqual(first[1], first[2])
        self.assertEqual(first[2], first[3])
        self.assertEqual(names[names.index("action_place") + 1], "profile_switch")

    def test_gives_up_when_the_page_wont_stay(self):
        code, out, calls = self.run_tool(not_displayed=999)
        self.assertEqual(code, 1)
        self.assertIn("page wouldn't stay on screen", out)
        self.assertIn("remove 'Demo' in the Stream Deck app", out)

    def test_finds_a_key_the_placing_answer_didnt_name(self):
        code, out, calls = self.run_tool(quiet_place=True)
        self.assertEqual(code, 0, out)
        self.assertIn("layer_list_actions", [c[0] for c in calls])
        icons = [c[1]["action_id"] for c in calls if c[0] == "action_set_icon"]
        self.assertEqual(icons, ["action-2", "action-4"])  # looked up by column and row

    def test_a_position_outside_the_connected_device(self):
        small = {"id": "d", "type": "Stream Deck XL", "button_layout": {"columns": 2, "rows": 1}}
        code, out, calls = self.run_tool(devices=[small])
        self.assertEqual(code, 1)
        self.assertIn("outside this Stream Deck XL's 2×1 keys", out)
        self.assertNotIn("profile_create", [c[0] for c in calls])

    def test_a_new_page_is_found_by_listing_not_by_the_answer(self):
        code, out, calls = self.run_tool(quiet_layer=True)
        self.assertEqual(code, 0, out)
        place = [c for c in calls if c[0] == "action_place"][3]
        self.assertEqual(place[1]["layer_id"], "layer-5")

    def test_a_json_rpc_error(self):
        code, out, _ = self.run_tool(rpc_error="device_list")
        self.assertEqual(code, 1)
        self.assertIn("device_list failed: boom", out)

    def test_a_helper_that_never_answers(self):
        self.env["STREAMDECK_TIMEOUT"] = "0.3"
        code, out, _ = self.run_tool(silent="device_list")
        self.assertEqual(code, 1)
        self.assertIn("didn't answer in 0.3s", out)

    def test_notifications_and_junk_between_replies(self):
        code, out, _ = self.run_tool(noise=True)
        self.assertEqual(code, 0, out)
        self.assertIn("Demo: created", out)

    def test_an_unknown_profile_list_shape_creates_nothing(self):
        code, out, calls = self.run_tool(bad_profile_list=True)
        self.assertEqual(code, 1)
        self.assertIn("profile_list answered an unknown shape", out)
        self.assertNotIn("profile_create", [c[0] for c in calls])

    def test_no_devices(self):
        code, out, _ = self.run_tool(devices=[])
        self.assertEqual(code, 1)
        self.assertIn("no Stream Deck is connected", out)

    def test_a_bad_timeout(self):
        self.env["STREAMDECK_TIMEOUT"] = "soon"
        code, out, _ = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn("STREAMDECK_TIMEOUT must be a number", out)

    def test_no_specs(self):
        os.remove(os.path.join(self.src, "macos/streamdeck/profiles/Demo.toml"))
        for cmd in ("check", "plan", "apply"):
            code, out, _ = self.run_tool(cmd)
            self.assertEqual(code, 1, cmd)
            self.assertIn("no specs", out)

    def test_missing_helper(self):
        self.env["STREAMDECK_MCP"] = os.path.join(self.dir, "nope")
        code, out, _ = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn("no Stream Deck helper at", out)

    def test_a_helper_that_exits(self):
        quit_ = os.path.join(self.dir, "quit")
        with open(quit_, "w") as f:
            f.write("#!/bin/sh\nexit 0\n")
        os.chmod(quit_, 0o755)
        self.env["STREAMDECK_MCP"] = quit_
        code, out, _ = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn("is the Stream Deck app running?", out)

    def test_check_and_plan_need_no_helper(self):
        self.env["STREAMDECK_MCP"] = os.path.join(self.dir, "nope")
        code, out, _ = self.run_tool("check")
        self.assertEqual((code, out), (0, "ok: 1 profile spec(s)\n"))
        code, out, calls = self.run_tool("plan")
        self.assertEqual(code, 0)
        self.assertIn("profile_create ", out)
        self.assertEqual(calls, [])

    def test_check_reports_problems_and_fails(self):
        with open(os.path.join(self.src, "macos/streamdeck/profiles/Demo.toml"), "a") as f:
            f.write('[[page.key]]\nat = [0, 0]\nhotkey = "⌘Tab"\n')
        code, out, _ = self.run_tool("check")
        self.assertEqual(code, 1)
        self.assertIn("2 problem(s)", out)


if __name__ == "__main__":
    unittest.main()
