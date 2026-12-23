"""Unit tests for history-collect's URL/title handling (no database needed).
Run: python3 -m unittest discover -s tests"""
import importlib.machinery, importlib.util, os, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
loader = importlib.machinery.SourceFileLoader("rc", os.path.join(HERE, "..", "bin", "history-collect"))
spec = importlib.util.spec_from_loader("rc", loader)
rc = importlib.util.module_from_spec(spec)
loader.exec_module(rc)


class Normalise(unittest.TestCase):
    def test_youtube_forms_are_one_video(self):
        keys = {rc.normalise(u)[0] for u in (
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s",
            "https://youtu.be/dQw4w9WgXcQ",
            "https://m.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://www.youtube.com/shorts/dQw4w9WgXcQ")}
        self.assertEqual(keys, {"yt:dQw4w9WgXcQ"})

    def test_artifact_drops_fragment(self):
        self.assertEqual(rc.normalise("https://claude.ai/artifact/AbC123#cum"),
                         ("artifact:AbC123", "https://claude.ai/artifact/AbC123", "artifact"))

    def test_skips_internal_and_iframes(self):
        for u in ("chrome://settings", "brave://history", "about:blank",
                  "https://x1.frame.claudeusercontent.com/_f/1/"):
            self.assertIsNone(rc.normalise(u))

    def test_web_keeps_query_drops_fragment(self):
        self.assertEqual(rc.normalise("https://a.com/p?q=1#top")[0], "https://a.com/p?q=1")


class Titles(unittest.TestCase):
    def test_strip_counters_and_suffix(self):
        self.assertEqual(rc.clean_title("(3) Ending Days - YouTube", "youtube"), "Ending Days")
        self.assertEqual(rc.clean_title("(12+) Inbox", "web"), "Inbox")


class CopyBlock(unittest.TestCase):
    def test_end_marker_inside_value_cannot_end_copy(self):
        block = rc.copy_block("t", ["a"], [["line\n\\.\nmore"]])
        lines = block.split("\n")
        self.assertEqual(lines.count("\\."), 1)          # only the real terminator
        self.assertEqual(lines[-2], "\\.")

    def test_none_is_quoted_empty_with_force_null(self):
        block = rc.copy_block("t", ["a", "b"], [[None, "x"]])
        self.assertIn('"",""x""'.replace('""x""', '"x"'), block)
        self.assertIn("force_null (a, b)", block)


if __name__ == "__main__":
    unittest.main()
