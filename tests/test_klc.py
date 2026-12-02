"""Tests for klc.py. Run from the repo root:  python -m unittest discover -s tests"""

import hashlib
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, ROOT)

import klc  # noqa: E402

KLC = os.path.join(ROOT, "Tork Latin.klc")

# SHA-256 of the .klc's text (UTF-8, CRLF) without its KBD, COPYRIGHT and COMPANY
# lines. The original file (f82c4b96...7c9f) and this branch's copy give the same
# value: proof that only those three lines changed and no letter did.
BODY_SHA256 = "42d4e77bdb8d8f45875b6db58a2bd38dc924aa19f99838b26007f2d6032e5ed7"


def layout():
    return klc.parse(klc.read_klc(KLC))


def mini(rows="", lig="", states="0\n1\n2\n6\n7\n"):
    return ("KBD\tkbdx\t\"X\"\r\nVERSION\t1.0\r\nSHIFTSTATE\r\n" + states.replace("\n", "\r\n")
            + "LAYOUT\r\n" + rows + "LIGATURE\r\n" + lig + "ENDKBD\r\n")


class SourceTests(unittest.TestCase):
    def test_only_the_three_header_lines_changed(self):
        text = klc.read_klc(KLC)
        body = "\r\n".join(l for l in text.split("\r\n")
                           if l.split("\t", 1)[0] not in ("KBD", "COPYRIGHT", "COMPANY"))
        self.assertEqual(hashlib.sha256(body.encode("utf-8")).hexdigest(), BODY_SHA256)

    def test_header(self):
        lay = layout()
        self.assertEqual(lay.name, "kbdztl")
        self.assertEqual(lay.description, "Törk Latin")
        self.assertEqual(lay.localename, "kk-KZ")
        self.assertEqual(lay.localeid, "0000043f")
        self.assertEqual(lay.version, "2.0")
        self.assertEqual(lay.states, [0, 1, 2, 6, 7])

    def test_no_email_address_anywhere(self):
        lay = layout()
        self.assertNotIn("@", lay.copyright + lay.company)
        self.assertNotIn("@", klc.generate_rc(lay, lay.name))
        self.assertNotIn("@", klc.read_klc(KLC).split("SHIFTSTATE")[0])

    def test_keys(self):
        lay = layout()
        # 48 printing keys plus Space and the numpad decimal point.
        self.assertEqual(len(lay.keys), 50)
        self.assertEqual(len({k.sc for k in lay.keys}), 50)


class LetterTests(unittest.TestCase):
    def setUp(self):
        self.lay = layout()

    def t(self, vk, state, caps=False):
        return "".join(chr(u) for u in klc.typed(self.lay, self.lay.key(ord(vk)), state, caps))

    def test_ogonek_ligatures_on_altgr(self):
        self.assertEqual(self.t("G", 6), "g̨")
        self.assertEqual(self.t("G", 7), "G̨")
        self.assertEqual(self.t("K", 6), "k̨")
        self.assertEqual(self.t("K", 7), "K̨")
        self.assertEqual(len(self.lay.ligatures), 4)

    def test_turkish_pairs(self):
        self.assertEqual(self.t("Y", 0), "ı")
        self.assertEqual(self.t("Y", 1), "I")
        self.assertEqual(self.t("I", 0), "i")
        self.assertEqual(self.t("I", 1), "İ")

    def test_the_two_signs_follow_appendix_3(self):
        # ʽ is U+02BD and ʹ is U+02B9 (CLAUDE.md, the book's Appendix 3), never U+02BC or U+02C8.
        self.assertEqual(klc.typed(self.lay, self.lay.key(0xDB), 6, False), (0x02BD,))
        self.assertEqual(klc.typed(self.lay, self.lay.key(0xDD), 6, False), (0x02B9,))
        cells = {c for k in self.lay.keys for c in k.cells}
        self.assertFalse({0x02BC, 0x02C8} & cells)

    def test_tenge_and_precomposed_u_ogonek(self):
        self.assertEqual(self.t("Y", 6), "₸")
        self.assertEqual(self.t("U", 6), "ų")
        self.assertEqual(self.t("U", 7), "Ų")

    def test_schwa_is_cyrillic(self):
        self.assertEqual(self.t("Q", 6), "ә")
        self.assertEqual(self.t("Q", 7), "Ә")

    def test_caps_lock_letters(self):
        self.assertEqual(self.t("Y", 0, caps=True), "I")
        self.assertEqual(self.t("Y", 1, caps=True), "ı")
        self.assertEqual(self.t("A", 6, caps=True), "Ä")   # CAPLOKALTGR
        self.assertEqual(self.t("G", 6, caps=True), "G̨")
        self.assertEqual(self.t("4", 6, caps=True), "É")   # attribute 4 alone
        self.assertEqual(self.t("4", 0, caps=True), "4")        # ... leaves digits alone
        self.assertEqual(self.t("Y", 6, caps=True), "₸")   # CAPLOK only: AltGr unchanged

    def test_ctrl_and_none(self):
        self.assertEqual(self.t("R", 6), "")
        self.assertEqual(self.t("R", 2), "")
        oem4 = self.lay.key(0xDB)
        self.assertEqual(klc.typed(self.lay, oem4, 2, False), (0x1B,))

    def test_expected_rows(self):
        rows = list(klc.expected_rows(self.lay))
        self.assertEqual(len(rows), 50 * 5 * 2)
        logged = [r for r in rows if r[4] == "log"]
        self.assertTrue(all(r[2] == 2 for r in logged))
        self.assertIn((0x22, 0x47, 6, 1, "eq", "0047 0328"), rows)


class GenerateTests(unittest.TestCase):
    def setUp(self):
        self.lay = layout()
        self.c = klc.generate_c(self.lay)

    def test_one_function_one_export(self):
        self.assertEqual(self.c.count("KbdLayerDescriptor(VOID)"), 1)
        self.assertEqual(klc.generate_def("kbdztl"),
                         "LIBRARY KBDZTL\nEXPORTS\n    KbdLayerDescriptor @1\n")

    def test_c_is_ascii(self):
        self.c.encode("ascii")

    def test_c_rows(self):
        self.assertIn("{ 'G', CAPLOK | CAPLOKALTGR, { 0x0067, 0x0047, WCH_NONE, WCH_LGTR, WCH_LGTR } },", self.c)
        self.assertIn("{ 'G', 3, { 0x0067, 0x0328 } },", self.c)
        self.assertIn("{ 0, 1, 2, SHFT_INVALID, SHFT_INVALID, SHFT_INVALID, 3, 4 }", self.c)
        self.assertIn("MAKELONG(KLLF_ALTGR, KBD_VERSION)", self.c)
        self.assertIn("{ VK_BACK, 0, { 0x0008, 0x0008, 0x007f, WCH_NONE, WCH_NONE } },", self.c)

    def test_rc(self):
        rc = klc.generate_rc(self.lay, "kbdztl")
        self.assertIn("FILEVERSION 2,0,0,0", rc)
        self.assertIn("FILESUBTYPE VFT2_DRV_KEYBOARD", rc)
        self.assertIn('1000 "Törk Latin"', rc)
        self.assertIn('VALUE "CompanyName", "zeinkakim.kz"', rc)

    def test_helper_rc_names_the_same_product(self):
        # Code signing: every signed file carries the same product name and version.
        rc = klc.generate_tool_rc(self.lay, "ztlsetup", "keyboard layout setup helper")
        dll = klc.generate_rc(self.lay, "kbdztl")
        for line in ('VALUE "ProductName", "Törk Latin"', 'VALUE "ProductVersion", "2.0"'):
            self.assertIn(line, rc)
            self.assertIn(line, dll)
        self.assertIn("FILETYPE VFT_APP", rc)
        self.assertIn('VALUE "OriginalFilename", "ztlsetup.exe"', rc)
        self.assertNotIn("@", rc)

    def test_tables_lines(self):
        lines = list(klc.tables_lines(self.lay))
        self.assertEqual(lines[0], "flags 00010001")
        self.assertIn("vk 5 47 5 0067 0047 none lgtr lgtr", lines)
        self.assertIn("lig 4b 4 004b 0328", lines)
        self.assertNotIn("sc 53 6e", lines)

    def test_generate_writes_files(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(klc.cmd_generate(KLC, d), 0)
            self.assertEqual(sorted(os.listdir(d)), sorted(
                ["kbdztl.c", "kbdztl.rc", "kbdztl.def", "ztlsetup.rc", "keys.tsv",
                 "expected.tsv", "tables.tsv", "layout.env"]))
            with open(os.path.join(d, "keys.tsv")) as f:
                self.assertEqual(len(f.readlines()), 50)


class RejectTests(unittest.TestCase):
    def test_dead_key(self):
        with self.assertRaisesRegex(klc.KlcError, "dead key"):
            klc.parse(mini("10\tQ\t1\tq\tQ\t-1\t005e@\t-1\r\n"))

    def test_sgcap(self):
        with self.assertRaisesRegex(klc.KlcError, "SGCAP"):
            klc.parse(mini("10\tQ\tSGCap\tq\tQ\t-1\t-1\t-1\r\n"))

    def test_ligature_without_row(self):
        with self.assertRaisesRegex(klc.KlcError, "no LIGATURE row"):
            klc.parse(mini("22\tG\t1\tg\tG\t-1\t%%\t-1\r\n"))

    def test_remapped_scan_code(self):
        with self.assertRaisesRegex(klc.KlcError, "overrides"):
            klc.parse(mini("10\tW\t1\tw\tW\t-1\t-1\t-1\r\n"))

    def test_wrong_cell_count(self):
        with self.assertRaisesRegex(klc.KlcError, "cells"):
            klc.parse(mini("10\tQ\t1\tq\tQ\r\n"))

    def test_minimal_layout_parses(self):
        lay = klc.parse(mini("22\tG\t5\tg\tG\t-1\t%%\t-1\r\n", "G\t3\t0067\t0328\r\n"))
        self.assertEqual(klc.typed(lay, lay.keys[0], 6, False), (0x67, 0x328))


class CompareTests(unittest.TestCase):
    def run_typing(self, expected, actual):
        with tempfile.TemporaryDirectory() as d:
            e, a = os.path.join(d, "e"), os.path.join(d, "a")
            open(e, "w").write(expected)
            open(a, "w").write(actual)
            return klc.cmd_typing(e, a)

    def test_typing_match_and_mismatch(self):
        exp = "22\t47\t6\t0\teq\t0067 0328\n22\t47\t2\t0\tlog\t-\n"
        self.assertEqual(self.run_typing(exp, "# hkl f0c1043f\n22\t47\t6\t0\t2\t0067 0328\n22\t47\t2\t0\t1\t0007\n"), 0)
        self.assertEqual(self.run_typing(exp, "22\t47\t6\t0\t1\t0067\n22\t47\t2\t0\t0\t-\n"), 1)
        self.assertEqual(self.run_typing(exp, "22\t47\t2\t0\t0\t-\n"), 1)  # missing row
        self.assertEqual(self.run_typing("10\t51\t0\t0\teq\t-\n", "10\t51\t0\t0\t-1\t005e\n"), 1)  # dead

    def test_tables(self):
        with tempfile.TemporaryDirectory() as d:
            e, a = os.path.join(d, "e"), os.path.join(d, "a")
            open(e, "w").write("flags 00010001\nvk 5 47 5 0067\n")
            open(a, "w").write("# dll x\nflags 00010001\nvk 5 47 5 0067\n")
            self.assertEqual(klc.cmd_tables(e, a), 0)
            open(a, "w").write("flags 00010001\nvk 5 47 1 0067\n")
            self.assertEqual(klc.cmd_tables(e, a), 1)


if __name__ == "__main__":
    unittest.main()
