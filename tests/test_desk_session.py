"""Restore with an app whose window turns up late (like a browser waiting for the keyring)."""
import importlib.machinery
import importlib.util
import os
import unittest

HERE = os.path.dirname(__file__)
loader = importlib.machinery.SourceFileLoader("desk_session", os.path.join(HERE, "..", "bin", "desk-session"))
ds = importlib.util.module_from_spec(importlib.util.spec_from_loader("desk_session", loader))
loader.exec_module(ds)


class LateWindow(unittest.TestCase):
    def setUp(self):
        self.now, self.live, self.moves, self.logs = 0.0, [], [], []
        self.saved = {"saved_at": "x", "windows": [
            {"class": "chromium", "title": "a", "workspace": 1, "monitor": "HDMI-A-2", "pid": 1, "argv": ["chromium"], "cwd": "/"},
            {"class": "mpv", "title": "b", "workspace": 2, "monitor": "DP-1", "pid": 2, "argv": ["mpv"], "cwd": "/"}]}
        self.orig = {k: getattr(ds, k) for k in ("load", "clients", "hypr", "log", "plan", "launch_argv", "time", "subprocess")}
        t = self

        class Clock:
            def time(self):
                return t.now

            def sleep(self, s):
                t.now += s
                if t.now > 60 and not any(c["class"] == "chromium" for c in t.live):   # chromium: after 1 min
                    t.live.append({"class": "chromium", "title": "a", "address": "0xc", "pid": 9,
                                   "workspace": {"id": 7}, "floating": False})

        class Proc:
            DEVNULL = -3

            @staticmethod
            def Popen(argv, **kw):
                if "mpv" in argv:
                    t.live.append({"class": "mpv", "title": "b", "address": "0xm", "pid": 8,
                                   "workspace": {"id": 3}, "floating": False})

        ds.time, ds.subprocess = Clock(), Proc()
        ds.load = lambda: self.saved
        ds.clients = lambda: list(self.live)
        ds.hypr = lambda *a: self.moves.append(" ".join(a)) or ""
        ds.log = self.logs.append
        ds.plan = lambda snap: [{"class": w["class"], "windows": [w], "cwd": "/", "inner": None} for w in snap["windows"]]
        ds.launch_argv = lambda a: [a["class"]]

    def tearDown(self):
        for k, v in self.orig.items():
            setattr(ds, k, v)

    def test_late_window_is_still_placed(self):
        ds.restore()
        moved = [m for m in self.moves if "movetoworkspacesilent" in m]
        self.assertTrue(any("2,address:0xm" in m for m in moved), moved)
        self.assertTrue(any("1,address:0xc" in m for m in moved), moved)
        self.assertTrue(any("turned up late" in l for l in self.logs), self.logs)
        self.assertLess(self.now, ds.LATE_S)          # stopped waiting once everything was placed


if __name__ == "__main__":
    unittest.main()


class LaunchCommand(unittest.TestCase):
    def test_browser_restarts_with_plain_command(self):
        # 12-23: the saved argv was the prewarm process's, as one string with --no-startup-window.
        a = {"class": "brave-browser", "cwd": "/", "argv": [
            "/opt/brave-bin/brave --ozone-platform=wayland --no-startup-window --keep-alive-for-test"]}
        self.assertEqual(ds.launch_argv(a), ["brave", "--restore-last-session"])

    def test_one_string_cmdline_is_split(self):
        a = {"class": "mpv", "cwd": "/", "argv": ["/usr/bin/mpv --fs film.mkv"]}
        self.assertEqual(ds.launch_argv(a), ["/usr/bin/mpv", "--fs", "film.mkv"])
