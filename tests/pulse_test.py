#!/usr/bin/env python3
"""pulse: what it reports to the SidePulse app, against a stub that saves each event."""
import json
import os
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
        self.stub.write_text(f'#!/bin/sh\n[ "$*" = "hook-log --provider claude" ] || exit 1\ncat >> "{self.log}"\necho >> "{self.log}"\n')
        self.stub.chmod(0o755)
        self.env = {"HOME": str(self.home), "PATH": os.environ["PATH"]}

    def pulse(self, *args, **env):
        return subprocess.run([sys.executable, "-I", str(PULSE), *args], env={**self.env, **env},
                              capture_output=True, text=True, timeout=30)

    def events(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []

    def names(self):
        return [event["hook_event_name"] for event in self.events()]

    def test_success(self):
        done = self.pulse("run", "sh", "-c", "echo out; echo err >&2")
        self.assertEqual((done.returncode, done.stdout, done.stderr), (0, "out\n", "err\n"))
        self.assertEqual(self.names(), ["UserPromptSubmit", "Stop"])
        self.assertEqual(len({event["session_id"] for event in self.events()}), 1)

    def test_failure_keeps_status_and_clears(self):
        self.assertEqual(self.pulse("run", "sh", "-c", "exit 3").returncode, 3)
        self.assertEqual(self.names(), ["UserPromptSubmit", "StopFailure"])
        self.pulse("clear")
        self.pulse("clear")
        self.assertEqual(self.names()[2:], ["Interrupt"])
        self.assertEqual(self.events()[2]["session_id"], self.events()[0]["session_id"])

    def test_next_run_clears_failure(self):
        self.pulse("run", "false")
        self.pulse("run", "true")
        self.assertEqual(self.names(), ["UserPromptSubmit", "StopFailure", "Interrupt", "UserPromptSubmit", "Stop"])

    def test_title_leaves_out_arguments(self):
        self.pulse("run", "/bin/echo", "site", "--password=hunter2")
        self.pulse("run", "echo", "--token=hunter2")
        self.pulse("run", "--name", "Deploy docs", "--", "echo", "x")
        titles = [event["session_title"] for event in self.events() if "session_title" in event]
        self.assertEqual(titles, ["echo site", "echo", "Deploy docs"])
        self.assertNotIn("hunter2", self.log.read_text())

    def test_ctrl_c_is_not_a_failure(self):
        process = self.start("sleep", "20")
        os.killpg(process.pid, signal.SIGINT)
        self.assertEqual(process.wait(timeout=10), 130)
        self.assertEqual(self.names(), ["UserPromptSubmit", "Interrupt"])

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
        self.assertEqual(self.names(), ["UserPromptSubmit", "Interrupt"])

    def test_quit_is_reported(self):
        process = self.start("sleep", "20")
        os.killpg(process.pid, signal.SIGQUIT)
        self.assertEqual(process.wait(timeout=10), 131)
        self.assertEqual(self.names(), ["UserPromptSubmit", "Interrupt"])

    def test_nohup_survives_hangup(self):
        process = self.start("sleep", "1.5", ignore=[signal.SIGHUP])
        os.killpg(process.pid, signal.SIGHUP)
        self.assertEqual(process.wait(timeout=10), 0)
        self.assertEqual(self.names(), ["UserPromptSubmit", "Stop"])

    def test_folder_deleted_by_the_command(self):
        folder = self.home / "build"
        folder.mkdir()
        done = subprocess.run([sys.executable, "-I", str(PULSE), "run", "sh", "-c", f"rmdir '{folder}'; exit 7"],
                              env=self.env, cwd=folder, capture_output=True, text=True, timeout=30)
        self.assertEqual((done.returncode, done.stderr), (7, ""))
        self.assertEqual(self.names(), ["UserPromptSubmit", "StopFailure"])

    def test_term_reaches_the_command(self):
        process = self.start("sleep", "20")
        process.terminate()
        self.assertEqual(process.wait(timeout=10), 143)
        self.assertEqual(self.names(), ["UserPromptSubmit", "Interrupt"])

    def test_heartbeat(self):
        self.pulse("run", "sleep", "1", PULSE_HEARTBEAT="0.3")
        self.assertGreaterEqual(self.names().count("UserPromptSubmit"), 2)

    def test_without_the_app(self):
        self.stub.unlink()
        self.assertEqual(self.pulse("run", "sh", "-c", "exit 4").returncode, 4)

    def test_broken_app(self):
        self.stub.write_text("#!/bin/sh\nexit 1\n")
        self.assertEqual(self.pulse("run", "true").returncode, 0)

    def test_missing_command_and_usage(self):
        self.assertEqual(self.pulse("run", "no-such-command").returncode, 127)
        self.assertEqual(self.names(), [])
        for args in ([], ["run"], ["run", "--name"], ["nope"]):
            self.assertEqual(self.pulse(*args).returncode, 2, args)


if __name__ == "__main__":
    unittest.main()
