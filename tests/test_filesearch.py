import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "lib"))
import filesearch as fs  # noqa: E402


class Words(unittest.TestCase):
    def test_type_words_filter_instead_of_search(self):
        self.assertEqual(fs._types(["pdf", "factura"]), (["factura"], {"pdf"}))
        self.assertEqual(fs._types(["sovol"]), (["sovol"], set()))

    def test_snippet_is_the_piece_with_the_word(self):
        a = "first bit without...the saved z_offset 0.127 here...more"
        self.assertEqual(fs._snippet(a, ["z_offset"]), "the saved z_offset 0.127 here")
        self.assertEqual(fs._snippet("", ["x"]), "")

    def test_noise_and_old_copies(self):
        self.assertTrue(fs.NOISE_RE.search("/projects/x/node_modules/a.js"))
        self.assertTrue(fs.NOISE_RE.search("/.cache/thing"))
        self.assertFalse(fs.NOISE_RE.search("/projects/3d_printer/MACHINE.md"))
        self.assertTrue(fs.OLD_RE.search("/projects/3d_printer/backups/HANDOFF.md.bak-1"))


if __name__ == "__main__":
    unittest.main()
