#!/usr/bin/env python3
"""pulse: what it reports to the SidePulse app, against a stub that saves each event."""
import json
import os
import resource
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

PULSE = Path(__file__).resolve().parent.parent / "dot_local/bin/executable_pulse"


class PulseTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.log = self.home / "events"
        self.stub = self.home / ".local/bin/sidepulse"
        self.stub.parent.mkdir(parents=True)
        self.writes = self.home / "writes"
        self.stub.write_text(f'''#!/bin/sh
case "$*" in
  "hook-log --provider claude") event=$(cat); printf '%s\\n' "$event" >> "{self.log}"
    case "$event" in *StopFailure*) [ ! -e "{self.home}/clear-now" ] || rm -f "{self.home}"/.local/state/pulse/failed/* ;; esac ;;
  "write --dry-run "*) [ -e "{self.home}/manual" ] || echo "note: the app will restore it at its next update" >&2 ;;
  "write "*) echo "$2" >> "{self.writes}" ;;
  *) exit 1 ;;
esac
''')
        self.stub.chmod(0o755)
        self.env = {"HOME": str(self.home), "PATH": os.environ["PATH"], "PULSE_FLASH": "0.6", "PULSE_RED": "20"}

    def pulse(self, *args, **env):
        return subprocess.run([sys.executable, "-I", str(PULSE), *args], env={**self.env, **env},
                              capture_output=True, text=True, timeout=30)

    def events(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []

    def names(self):
        return [event["hook_event_name"] for event in self.events()]

    def assertNames(self, expected):
        """The end of a run is reported in the background, so give it a moment."""
        for _ in range(100):
            if len(self.names()) >= len(expected):
                break
            time.sleep(0.05)
        self.assertEqual(self.names(), expected)

    def waitFor(self, event, count):
        for _ in range(200):
            if self.names().count(event) >= count:
                return
            time.sleep(0.05)
        self.fail(f"{event} came {self.names().count(event)} times, not {count}")

    def test_success(self):
        done = self.pulse("run", "sh", "-c", "echo out; echo err >&2")
        self.assertEqual((done.returncode, done.stdout, done.stderr), (0, "out\n", "err\n"))
        self.assertNames(["UserPromptSubmit", "Stop"])
        self.assertEqual(len({event["session_id"] for event in self.events()}), 1)

    def test_success_flashes_green_without_delay(self):
        started = time.monotonic()
        self.assertEqual(self.pulse("run", "true", PULSE_FLASH="2").returncode, 0)
        self.assertLess(time.monotonic() - started, 1.5)
        self.assertEqual(self.names(), ["UserPromptSubmit"])
        self.assertNames(["UserPromptSubmit", "Stop"])
        self.assertGreater(len(self.writes.read_text().splitlines()), 2)

    def test_no_flash_when_the_app_would_not_restore(self):
        (self.home / "manual").touch()
        self.pulse("run", "true")
        self.assertNames(["UserPromptSubmit", "Stop"])
        self.assertFalse(self.writes.exists())

    def test_red_clears_by_itself(self):
        self.assertEqual(self.pulse("run", "sh", "-c", "exit 3", PULSE_RED="0.5").returncode, 3)
        self.assertNames(["UserPromptSubmit", "StopFailure", "Interrupt"])
        self.assertEqual(len({event["session_id"] for event in self.events()}), 1)
        self.assertFalse(self.writes.exists())

    def test_cleared_red_is_not_cleared_again(self):
        self.pulse("run", "false", PULSE_RED="1")
        self.pulse("clear")
        time.sleep(1.5)
        self.assertNames(["UserPromptSubmit", "StopFailure", "Interrupt"])

    @unittest.skipIf(os.geteuid() == 0, "root can write anywhere")
    def test_unwritable_state_folder(self):
        failed = self.home / ".local/state/pulse/failed"
        failed.mkdir(parents=True)
        (failed / "pulse-old").touch()
        failed.chmod(0o500)
        self.addCleanup(failed.chmod, 0o700)
        done = self.pulse("run", "sh", "-c", "echo ran; exit 3", PULSE_RED="0.5")
        self.assertEqual((done.returncode, done.stdout, done.stderr), (3, "ran\n", ""))
        self.assertNames(["Interrupt", "UserPromptSubmit", "StopFailure", "Interrupt"])

    def test_clear_while_the_red_is_on_its_way(self):
        (self.home / "clear-now").touch()
        self.pulse("run", "false")
        self.assertEqual(self.names(), ["UserPromptSubmit", "StopFailure", "Interrupt"])

    def test_high_descriptor_is_released(self):
        limit = resource.getrlimit(resource.RLIMIT_NOFILE)
        resource.setrlimit(resource.RLIMIT_NOFILE, (max(limit[0], 512), limit[1]))
        self.addCleanup(resource.setrlimit, resource.RLIMIT_NOFILE, limit)
        reader, writer = os.pipe()
        os.dup2(writer, 300)
        started = time.monotonic()
        subprocess.run([sys.executable, "-I", str(PULSE), "run", "true"], env={**self.env, "PULSE_FLASH": "2"},
                       pass_fds=[300], timeout=30)
        os.close(writer)
        os.close(300)
        self.assertEqual(os.read(reader, 1), b"")
        os.close(reader)
        self.assertLess(time.monotonic() - started, 1.5)
        self.waitFor("Stop", 1)

    def test_failure_keeps_status_and_clears(self):
        self.assertEqual(self.pulse("run", "sh", "-c", "exit 3").returncode, 3)
        self.assertNames(["UserPromptSubmit", "StopFailure"])
        self.pulse("clear")
        self.pulse("clear")
        self.assertEqual(self.names()[2:], ["Interrupt"])
        self.assertEqual(self.events()[2]["session_id"], self.events()[0]["session_id"])

    def test_next_run_clears_failure(self):
        self.pulse("run", "false")
        self.pulse("run", "true")
        self.assertNames(["UserPromptSubmit", "StopFailure", "Interrupt", "UserPromptSubmit", "Stop"])

    def test_title_leaves_out_arguments(self):
        self.pulse("run", "/bin/echo", "site", "--password=hunter2")
        self.pulse("run", "echo", "--token=hunter2")
        self.pulse("run", "--name", "Deploy docs", "--", "echo", "x")
        self.waitFor("Stop", 3)
        titles = [event["session_title"] for event in self.events() if "session_title" in event]
        self.assertEqual(titles, ["echo site", "echo", "Deploy docs"])
        self.assertNotIn("hunter2", self.log.read_text())

    def test_ctrl_c_is_not_a_failure(self):
        process = self.start("sleep", "20")
        os.killpg(process.pid, signal.SIGINT)
        self.assertEqual(process.wait(timeout=10), 130)
        self.assertNames(["UserPromptSubmit", "Interrupt"])

    def start(self, *args, ignore=()):
        def signals():  # a background job starts with Ctrl-C ignored, so set each one
            for number in (signal.SIGINT, signal.SIGQUIT, signal.SIGHUP, signal.SIGTERM):
                signal.signal(number, signal.SIG_IGN if number in ignore else signal.SIG_DFL)

        process = subprocess.Popen([sys.executable, "-I", str(PULSE), "run", *args], env=self.env,
                                   start_new_session=True, preexec_fn=signals)
        self.addCleanup(self.stop, process)
        for _ in range(200):
            if self.names():
                break
            time.sleep(0.05)
        time.sleep(0.3)  # let the command set its traps
        return process

    @staticmethod
    def stop(process):
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()

    def test_ctrl_c_caught_by_the_command(self):
        process = self.start("sh", "-c", "trap 'exit 1' INT; while :; do sleep 0.1; done")
        os.killpg(process.pid, signal.SIGINT)
        self.assertEqual(process.wait(timeout=10), 1)
        self.assertNames(["UserPromptSubmit", "Interrupt"])

    def test_quit_is_reported(self):
        process = self.start("sleep", "20")
        os.killpg(process.pid, signal.SIGQUIT)
        self.assertEqual(process.wait(timeout=10), 131)
        self.assertNames(["UserPromptSubmit", "Interrupt"])

    def test_nohup_survives_hangup(self):
        process = self.start("sleep", "1.5", ignore=[signal.SIGHUP])
        os.killpg(process.pid, signal.SIGHUP)
        self.assertEqual(process.wait(timeout=10), 0)
        self.assertNames(["UserPromptSubmit", "Stop"])

    def test_folder_deleted_by_the_command(self):
        folder = self.home / "build"
        folder.mkdir()
        done = subprocess.run([sys.executable, "-I", str(PULSE), "run", "sh", "-c", f"rmdir '{folder}'; exit 7"],
                              env=self.env, cwd=folder, capture_output=True, text=True, timeout=30)
        self.assertEqual((done.returncode, done.stderr), (7, ""))
        self.assertNames(["UserPromptSubmit", "StopFailure"])

    def test_term_reaches_the_command(self):
        process = self.start("sleep", "20")
        process.terminate()
        self.assertEqual(process.wait(timeout=10), 143)
        self.assertNames(["UserPromptSubmit", "Interrupt"])

    def test_heartbeat(self):
        self.pulse("run", "sleep", "1", PULSE_HEARTBEAT="0.3")
        self.waitFor("Stop", 1)
        self.assertGreaterEqual(self.names().count("UserPromptSubmit"), 2)

    def test_without_the_app(self):
        self.stub.unlink()
        self.assertEqual(self.pulse("run", "sh", "-c", "exit 4").returncode, 4)

    def test_broken_app(self):
        self.stub.write_text("#!/bin/sh\nexit 1\n")
        self.assertEqual(self.pulse("run", "true").returncode, 0)

    def test_missing_command_and_usage(self):
        self.assertEqual(self.pulse("run", "no-such-command").returncode, 127)
        self.assertNames([])
        for args in ([], ["run"], ["run", "--name"], ["nope"]):
            self.assertEqual(self.pulse(*args).returncode, 2, args)


if __name__ == "__main__":
    unittest.main()
