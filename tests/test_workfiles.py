import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "lib"))
import workfiles as wf  # noqa: E402


def folder(title, files, at, app=""):
    return {"dir": "/h/" + title, "title": title, "where": "~/" + title, "files": files, "app": app, "at": at}


ALL = [folder("elf / kitten", ["kitten.kdenlive", "Poster - Crăciun.jpg"], 30, "Kdenlive"),
       folder("shelf bracket", ["shelf.stl"], 20),
       folder("elf / robin", ["robin.kdenlive"], 10, "Kdenlive")]


class Search(unittest.TestCase):
    def titles(self, *terms):
        return [f["title"] for f in wf.search(terms, among=ALL)]

    def test_folder_app_and_file(self):
        self.assertEqual(self.titles("kitten"), ["elf / kitten"])
        self.assertEqual(self.titles("kdenlive", "robin"), ["elf / robin"])
        self.assertEqual(self.titles("craciun"), ["elf / kitten"])
        self.assertEqual(wf.search(["craciun"], among=ALL)[0]["matched"], ["Poster - Crăciun.jpg"])

    def test_short_words_match_whole_words(self):
        self.assertEqual(self.titles("elf"), ["elf / kitten", "elf / robin"])

    def test_typo_and_no_match(self):
        self.assertEqual(self.titles("kittenn"), ["elf / kitten"])
        self.assertEqual(self.titles("kitten", "thermostat"), [])
        self.assertEqual(self.titles(), [])


class Apps(unittest.TestCase):
    def test_document(self):
        for cls, title, want in (
                ("md.obsidian.Obsidian", "local_devices - notes - Obsidian 1.15.1", "local_devices"),
                ("md.obsidian.Obsidian", "New tab - notes - Obsidian 1.15.1", ""),
                ("mpv", "crina.mp4 - mpv", "crina.mp4"),
                ("org.gnome.Papers", "Ruhtar (disguise) – Ruhtar (disguise).pdf", "Ruhtar (disguise).pdf"),
                ("omawrite", "* Untitled.md - Write", ""),
                ("org.kde.kdenlive", "Untitled */ HD 1080p 25 fps — Kdenlive", "")):
            self.assertEqual(wf.document(cls, title), want)

    def test_list(self):
        def rec(cls, title, end):
            return {"t": "focus", "class": cls, "title": title, "end": end}
        recs = [rec("mpv", "a.mp4 - mpv", "2026-12-14T10:00"), rec("foot", "x", "2026-12-16T10:00"),
                rec("chat-abc123", "(2) Chat", "2026-12-15T10:00"), rec("chat-abc123", "Chat", "2026-12-16T09:00")]
        ent = [("mpv", "mpv Media Player", "", False), ("chat-x", "Other", "", False), ("chatx", "No", "", False),
               ("chat", "Chat", "chat-abc123", False)]
        self.assertEqual([(a["title"], a["url"], a["day"]) for a in wf.apps(recs=recs, entries=ent)],
                         [("Chat", "app:chat", "2026-12-16"), ("a.mp4", "app:mpv", "2026-12-14")])
        self.assertEqual(len(wf.apps(["mpv"], recs=recs, entries=ent)), 1)


class Files(unittest.TestCase):
    def test_noise(self):
        self.assertTrue(wf.is_work("/h/elf/kitten.kdenlive"))
        self.assertFalse(wf.is_work("/h/elf/1797440816358/videothumbs/ab#0.jpg"))
        self.assertFalse(wf.is_work("/h/.cache/a.png"))
        self.assertFalse(wf.is_work("/h/notes.md"))

    def test_folder_is_read_from_disk_and_gone_ones_dropped(self):
        with tempfile.TemporaryDirectory() as d:
            old = wf.records, wf.kdenlive_recent, wf.xbel_recent, wf.HOME
            try:
                wf.HOME = Path(d)
                (Path(d) / "clip").mkdir()
                for n in ("a.kdenlive", "a.mp4", "notes.txt"):
                    (Path(d) / "clip" / n).touch()
                wf.records = lambda: [{"t": "save", "path": f"{d}/clip/a.mp4"}, {"t": "save", "path": f"{d}/gone/b.mp4"}]
                wf.kdenlive_recent = wf.xbel_recent = lambda: []
                got = wf.folders()
                self.assertEqual([(f["app"], sorted(f["files"])) for f in got], [("Kdenlive", ["a.kdenlive", "a.mp4"])])
            finally:
                wf.records, wf.kdenlive_recent, wf.xbel_recent, wf.HOME = old


if __name__ == "__main__":
    unittest.main()
