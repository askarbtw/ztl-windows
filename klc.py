"""Read `Tork Latin.klc` and write everything the Windows build needs from it.

The .klc is the only source of the letters (DESIGN.md). This file:

- parses the parts of the .klc format the layout uses, and refuses the rest
  (dead keys, SGCAPS) loudly, so a changed source cannot be built wrongly;
- writes the C tables, resource script and export list for the layout DLL;
- writes the expectations the CI checks the built DLLs against:
  `keys.tsv` (what the typing harness presses), `expected.tsv` (what every key
  must type in every state, Caps Lock off and on) and `tables.tsv` (the tables
  as the dumper must read them back);
- compares harness and dumper output with those expectations.

Standard library only. Usage:

    python klc.py generate  "Tork Latin.klc" OUTDIR
    python klc.py typing    expected.tsv actual.tsv
    python klc.py tables    tables.tsv dump.tsv
"""

from __future__ import annotations

import sys
from dataclasses import dataclass, field

# kbd.h values.
WCH_NONE = 0xF000
WCH_LGTR = 0xF002
CAPLOK = 0x01
SGCAPS = 0x02
CAPLOKALTGR = 0x04
KBDSHIFT, KBDCTRL, KBDALT = 1, 2, 4
KLLF_ALTGR = 0x0001
KBD_VERSION = 1

# Sentinels for a parsed cell.
NONE = "none"
LGTR = "lgtr"

# Virtual-key names used in .klc files (winuser.h values).
VK_NAMES = {
    "SPACE": 0x20, "DECIMAL": 0x6E,
    "OEM_1": 0xBA, "OEM_PLUS": 0xBB, "OEM_COMMA": 0xBC, "OEM_MINUS": 0xBD,
    "OEM_PERIOD": 0xBE, "OEM_2": 0xBF, "OEM_3": 0xC0, "OEM_4": 0xDB,
    "OEM_5": 0xDC, "OEM_6": 0xDD, "OEM_7": 0xDE, "OEM_8": 0xDF, "OEM_102": 0xE2,
}

# The C spelling of each VK we emit.
VK_C = {v: "VK_" + k for k, v in VK_NAMES.items()}

# The US scan-code -> VK map in kbd.h (T02..T56). A .klc row that agrees with it
# needs no override; one that does not is rejected (the layout has none).
US_SC_TO_VK = {
    **{0x02 + i: ord(c) for i, c in enumerate("1234567890")},
    0x0C: 0xBD, 0x0D: 0xBB,
    **{0x10 + i: ord(c) for i, c in enumerate("QWERTYUIOP")},
    0x1A: 0xDB, 0x1B: 0xDD,
    **{0x1E + i: ord(c) for i, c in enumerate("ASDFGHJKL")},
    0x27: 0xBA, 0x28: 0xDE, 0x29: 0xC0, 0x2B: 0xDC,
    **{0x2C + i: ord(c) for i, c in enumerate("ZXCVBNM")},
    0x33: 0xBC, 0x34: 0xBE, 0x35: 0xBF, 0x39: 0x20, 0x56: 0xE2,
    0x53: 0x6E,  # numpad decimal: kbd.h maps it as DELETE + KBDNUMPAD
}

# The harness presses only these modifier states (SHIFTSTATE values).
TESTED_STATES = (0, 1, 2, 6, 7)

# Rows every Windows layout carries besides the .klc's own (kbdutool adds them too).
STANDARD_ROWS = [
    ("VK_TAB", 0x09, ["\t", "\t"]),
    ("VK_ADD", 0x6B, ["+", "+"]),
    ("VK_DIVIDE", 0x6F, ["/", "/"]),
    ("VK_MULTIPLY", 0x6A, ["*", "*"]),
    ("VK_SUBTRACT", 0x6D, ["-", "-"]),
    ("VK_BACK", 0x08, ["\b", "\b", "\x7f"]),
    ("VK_ESCAPE", 0x1B, ["\x1b", "\x1b", "\x1b"]),
    ("VK_RETURN", 0x0D, ["\r", "\r", "\n"]),
    ("VK_CANCEL", 0x03, ["\x03", "\x03", "\x03"]),
]

# E0- and E1-prefixed scan codes, as in Microsoft's kbdus sample (kbd.h X.. / Y.. macros).
E0_CODES = [0x10, 0x19, 0x1D, 0x20, 0x21, 0x22, 0x24, 0x2E, 0x30, 0x32, 0x35, 0x37,
            0x38, 0x47, 0x48, 0x49, 0x4B, 0x4D, 0x4F, 0x50, 0x51, 0x52, 0x53, 0x5B,
            0x5C, 0x5D, 0x5F, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A, 0x6B, 0x6C, 0x6D,
            0x1C, 0x46]


class KlcError(ValueError):
    pass


@dataclass
class Key:
    sc: int
    vk: int
    attr: int
    cells: list  # one per shift-state column: int code point, NONE or LGTR


@dataclass
class Layout:
    name: str = ""
    description: str = ""
    copyright: str = ""
    company: str = ""
    localename: str = ""
    localeid: str = ""
    version: str = ""
    states: list = field(default_factory=list)  # SHIFTSTATE values, in column order
    keys: list = field(default_factory=list)
    ligatures: dict = field(default_factory=dict)  # (vk, column) -> tuple of code units
    keynames: list = field(default_factory=list)
    keynames_ext: list = field(default_factory=list)
    descriptions: dict = field(default_factory=dict)
    languagenames: dict = field(default_factory=dict)

    def column(self, state: int):
        return self.states.index(state) if state in self.states else None

    def key(self, vk: int) -> Key:
        return next(k for k in self.keys if k.vk == vk)


# ---------------------------------------------------------------- parsing

def read_klc(path: str) -> str:
    raw = open(path, "rb").read()
    if raw[:2] != b"\xff\xfe":
        raise KlcError("a .klc must be UTF-16LE with a byte-order mark")
    return raw[2:].decode("utf-16-le")


def _strip_comment(line: str) -> str:
    return line.split("//", 1)[0].strip()


def _unquote(s: str) -> str:
    s = s.strip()
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        return s[1:-1]
    return s


def _vk(token: str) -> int:
    if len(token) == 1 and (token.isdigit() or "A" <= token <= "Z"):
        return ord(token)
    if token in VK_NAMES:
        return VK_NAMES[token]
    raise KlcError(f"unknown virtual key {token!r}")


def _cell(token: str):
    if token == "-1":
        return NONE
    if token == "%%":
        return LGTR
    if token.endswith("@"):
        raise KlcError(f"dead key {token!r}: the generator does not support dead keys")
    if len(token) == 1:
        return ord(token)
    if len(token) == 4:
        try:
            return int(token, 16)
        except ValueError:
            pass
    raise KlcError(f"cannot read character cell {token!r}")


SECTIONS = {"SHIFTSTATE", "LAYOUT", "LIGATURE", "KEYNAME", "KEYNAME_EXT",
            "KEYNAME_DEAD", "DESCRIPTIONS", "LANGUAGENAMES", "DEADKEY", "ENDKBD"}


def parse(text: str) -> Layout:
    lay = Layout()
    section = None
    for lineno, raw in enumerate(text.replace("\r\n", "\n").split("\n"), 1):
        line = raw.lstrip("﻿")
        head = line.split("\t", 1)[0].split(" ", 1)[0].strip()
        if head in SECTIONS:
            section = head
            if head in ("DEADKEY", "KEYNAME_DEAD"):
                raise KlcError(f"line {lineno}: {head} is not supported")
            if head == "ENDKBD":
                break
            continue
        body = _strip_comment(line)
        if not body:
            continue
        try:
            if section is None:
                _header(lay, body)
            elif section == "SHIFTSTATE":
                lay.states.append(int(body.split()[0]))
            elif section == "LAYOUT":
                _layout_row(lay, body)
            elif section == "LIGATURE":
                _ligature_row(lay, body)
            elif section in ("KEYNAME", "KEYNAME_EXT"):
                sc, name = body.split(None, 1)
                (lay.keynames if section == "KEYNAME" else lay.keynames_ext).append(
                    (int(sc, 16), _unquote(name)))
            elif section in ("DESCRIPTIONS", "LANGUAGENAMES"):
                lang, text_ = body.split(None, 1)
                (lay.descriptions if section == "DESCRIPTIONS" else lay.languagenames)[
                    lang.lower()] = text_.strip()
        except KlcError as e:
            raise KlcError(f"line {lineno}: {e}") from None
        except (ValueError, IndexError) as e:
            raise KlcError(f"line {lineno}: cannot read {body!r} ({e})") from None
    _validate(lay)
    return lay


def _header(lay: Layout, body: str) -> None:
    parts = body.split(None, 1)
    word, rest = parts[0], (parts[1] if len(parts) > 1 else "")
    if word == "KBD":
        name, desc = rest.split(None, 1)
        lay.name, lay.description = name, _unquote(desc)
    elif word == "COPYRIGHT":
        lay.copyright = _unquote(rest)
    elif word == "COMPANY":
        lay.company = _unquote(rest)
    elif word == "LOCALENAME":
        lay.localename = _unquote(rest)
    elif word == "LOCALEID":
        lay.localeid = _unquote(rest)
    elif word == "VERSION":
        lay.version = rest.strip()
    else:
        raise KlcError(f"unknown header {word!r}")


def _layout_row(lay: Layout, body: str) -> None:
    t = body.split()
    sc, vk = int(t[0], 16), _vk(t[1])
    attr_token = t[2]
    if attr_token.upper() == "SGCAP":
        raise KlcError("SGCAP keys are not supported")
    attr = int(attr_token)
    if attr & SGCAPS or attr & ~(CAPLOK | CAPLOKALTGR):
        raise KlcError(f"unsupported key attribute {attr}")
    cells = [_cell(c) for c in t[3:]]
    if len(cells) != len(lay.states):
        raise KlcError(f"{len(cells)} cells for {len(lay.states)} shift states")
    lay.keys.append(Key(sc, vk, attr, cells))


def _ligature_row(lay: Layout, body: str) -> None:
    t = body.split()
    vk, col = _vk(t[0]), int(t[1])
    units = tuple(int(c, 16) for c in t[2:])
    if not 2 <= len(units) <= 4:
        raise KlcError("a ligature must have 2 to 4 UTF-16 units")
    lay.ligatures[(vk, col)] = units


def _validate(lay: Layout) -> None:
    if not lay.name or not lay.keys:
        raise KlcError("no KBD line or no LAYOUT rows")
    if lay.states[:3] != [0, 1, 2]:
        raise KlcError("SHIFTSTATE must start with 0, 1, 2")
    if any(s not in TESTED_STATES for s in lay.states):
        raise KlcError(f"shift states {lay.states} include one the tests do not press")
    seen = set()
    for k in lay.keys:
        if k.vk in seen:
            raise KlcError(f"VK 0x{k.vk:02x} appears twice")
        seen.add(k.vk)
        if US_SC_TO_VK.get(k.sc) != k.vk:
            raise KlcError(f"scan code 0x{k.sc:02x} is not mapped to VK 0x{k.vk:02x} in kbd.h; "
                           "overrides are not supported")
        for col, c in enumerate(k.cells):
            if c == LGTR and (k.vk, col) not in lay.ligatures:
                raise KlcError(f"%% on VK 0x{k.vk:02x} column {col} has no LIGATURE row")
    for (vk, col) in lay.ligatures:
        if vk not in seen or lay.key(vk).cells[col] != LGTR:
            raise KlcError(f"LIGATURE for VK 0x{vk:02x} column {col} has no %% cell")


# ---------------------------------------------------------------- expectations

def typed(lay: Layout, key: Key, state: int, caps: bool):
    """What Windows must type for `key` in `state`: a tuple of UTF-16 units (empty
    for nothing), following win32k: Caps Lock flips Shift for CAPLOK keys in the
    plain/Shift states and for CAPLOKALTGR keys in the AltGr states."""
    if caps and ((key.attr & CAPLOK and state in (0, 1)) or
                 (key.attr & CAPLOKALTGR and state in (6, 7))):
        state ^= KBDSHIFT
    col = lay.column(state)
    if col is None:
        return ()
    cell = key.cells[col]
    if cell == NONE:
        return ()
    if cell == LGTR:
        return lay.ligatures[(key.vk, col)]
    return tuple(_utf16(cell))


def _utf16(cp: int):
    if cp < 0x10000:
        return [cp]
    cp -= 0x10000
    return [0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF)]


def _units(units) -> str:
    return " ".join(f"{u:04x}" for u in units) if units else "-"


def expected_rows(lay: Layout):
    """One row per key x tested state x Caps. Mode 'eq' must match exactly; 'log'
    is reported only: with Ctrl alone Windows supplies its own control codes where
    the .klc names nothing (DESIGN.md, Tests)."""
    for k in lay.keys:
        for state in TESTED_STATES:
            for caps in (0, 1):
                units = typed(lay, k, state, bool(caps))
                mode = "log" if state == 2 and not units else "eq"
                yield k.sc, k.vk, state, caps, mode, _units(units)


# ---------------------------------------------------------------- C, RC, DEF

def _cchar(c) -> str:
    if c == NONE:
        return "WCH_NONE"
    if c == LGTR:
        return "WCH_LGTR"
    return f"0x{c:04x}"


def _attr(a: int) -> str:
    names = [n for bit, n in ((CAPLOK, "CAPLOK"), (CAPLOKALTGR, "CAPLOKALTGR")) if a & bit]
    return " | ".join(names) if names else "0"


def _vkc(vk: int) -> str:
    if 0x30 <= vk <= 0x39 or 0x41 <= vk <= 0x5A:
        return f"'{chr(vk)}'"
    if vk in VK_C:
        return VK_C[vk]
    return _std_vk(vk)


def _cstr(s: str) -> str:
    out = []
    for ch in s:
        if ch in '"\\' or not (0x20 <= ord(ch) < 0x7F):
            out.append(f'\\x{ord(ch):04x}" L"')
        else:
            out.append(ch)
    return 'L"' + "".join(out) + '"'


def mod_numbers(lay: Layout):
    """ModNumber[] for bit masks 0..7: the column for each state, or None."""
    return [lay.column(m) for m in range(8)]


def table_rows(lay: Layout):
    """The rows of the single wide VK_TO_WCHARS table, in emitted order:
    (vk, attr, cells), cells padded to the column count with NONE."""
    width = len(lay.states)
    rows = [(k.vk, k.attr, list(k.cells)) for k in lay.keys]
    for _, vk, chars in STANDARD_ROWS:
        cells = [ord(c) for c in chars] + [NONE] * (width - len(chars))
        rows.append((vk, 0, cells))
    return rows


def ligature_rows(lay: Layout):
    width = max(len(u) for u in lay.ligatures.values())
    for (vk, col), units in lay.ligatures.items():
        yield vk, col, list(units) + [WCH_NONE] * (width - len(units))


def generate_c(lay: Layout) -> str:
    width = len(lay.states)
    lg_width = max(len(u) for u in lay.ligatures.values()) if lay.ligatures else 0
    o = []
    w = o.append
    w(f"/* {lay.name}.c: generated by klc.py from the .klc. Do not edit by hand. */")
    w("#include <windows.h>")
    w("#include <kbd.h>")
    w("")
    w('#pragma data_seg(".data")')
    w("#define ALLOC_SECTION_LDATA")
    w("")
    w("static ALLOC_SECTION_LDATA USHORT ausVK[] = {")
    w("    T00, T01, T02, T03, T04, T05, T06, T07, T08, T09, T0A, T0B, T0C, T0D, T0E, T0F,")
    w("    T10, T11, T12, T13, T14, T15, T16, T17, T18, T19, T1A, T1B, T1C, T1D, T1E, T1F,")
    w("    T20, T21, T22, T23, T24, T25, T26, T27, T28, T29, T2A, T2B, T2C, T2D, T2E, T2F,")
    w("    T30, T31, T32, T33, T34, T35,")
    w("    T36 | KBDEXT,                 /* right Shift */")
    w("    T37 | KBDMULTIVK,             /* numpad * or Print Screen */")
    w("    T38, T39, T3A, T3B, T3C, T3D, T3E, T3F, T40, T41, T42, T43, T44,")
    w("    T45 | KBDEXT | KBDMULTIVK,    /* Num Lock or Pause */")
    w("    T46 | KBDMULTIVK,")
    w("    T47 | KBDNUMPAD | KBDSPECIAL, T48 | KBDNUMPAD | KBDSPECIAL, T49 | KBDNUMPAD | KBDSPECIAL,")
    w("    T4A,")
    w("    T4B | KBDNUMPAD | KBDSPECIAL, T4C | KBDNUMPAD | KBDSPECIAL, T4D | KBDNUMPAD | KBDSPECIAL,")
    w("    T4E,")
    w("    T4F | KBDNUMPAD | KBDSPECIAL, T50 | KBDNUMPAD | KBDSPECIAL, T51 | KBDNUMPAD | KBDSPECIAL,")
    w("    T52 | KBDNUMPAD | KBDSPECIAL, T53 | KBDNUMPAD | KBDSPECIAL,")
    w("    T54, T55, T56, T57, T58, T59, T5A, T5B, T5C, T5D, T5E, T5F,")
    w("    T60, T61, T62, T63, T64, T65, T66, T67, T68, T69, T6A, T6B, T6C, T6D, T6E, T6F,")
    w("    T70, T71, T72, T73, T74, T75, T76, T77, T78, T79, T7A, T7B, T7C, T7D, T7E")
    w("};")
    w("")
    w("static ALLOC_SECTION_LDATA VSC_VK aE0VscToVk[] = {")
    for sc in E0_CODES:
        w(f"    {{ 0x{sc:02X}, X{sc:02X} | KBDEXT }},")
    w("    { 0, 0 }")
    w("};")
    w("")
    w("static ALLOC_SECTION_LDATA VSC_VK aE1VscToVk[] = {")
    w("    { 0x1D, Y1D },")
    w("    { 0, 0 }")
    w("};")
    w("")
    w("static ALLOC_SECTION_LDATA VK_TO_BIT aVkToBits[] = {")
    w("    { VK_SHIFT, KBDSHIFT },")
    w("    { VK_CONTROL, KBDCTRL },")
    w("    { VK_MENU, KBDALT },")
    w("    { 0, 0 }")
    w("};")
    w("")
    w("static ALLOC_SECTION_LDATA MODIFIERS CharModifiers = {")
    w("    &aVkToBits[0],")
    w("    7,")
    mods = ", ".join("SHFT_INVALID" if m is None else str(m) for m in mod_numbers(lay))
    w(f"    {{ {mods} }}")
    w("};")
    w("")
    w(f"static ALLOC_SECTION_LDATA VK_TO_WCHARS{width} aVkToWch{width}[] = {{")
    for vk, attr, cells in table_rows(lay):
        w(f"    {{ {_vkc(vk)}, {_attr(attr)}, "
          f"{{ {', '.join(_cchar(c) for c in cells)} }} }},")
    w(f"    {{ 0, 0, {{ {', '.join(['0'] * width)} }} }}")
    w("};")
    w("")
    w("static ALLOC_SECTION_LDATA VK_TO_WCHARS1 aVkToWch1[] = {")
    for d in range(10):
        w(f"    {{ VK_NUMPAD{d}, 0, {{ 0x{0x30 + d:04x} }} }},")
    w("    { 0, 0, { 0 } }")
    w("};")
    w("")
    w("/* The numpad table comes last, so that VkKeyScan finds digits on the main keys. */")
    w("static ALLOC_SECTION_LDATA VK_TO_WCHAR_TABLE aVkToWcharTable[] = {")
    w(f"    {{ (PVK_TO_WCHARS1)aVkToWch{width}, {width}, sizeof(aVkToWch{width}[0]) }},")
    w("    { (PVK_TO_WCHARS1)aVkToWch1, 1, sizeof(aVkToWch1[0]) },")
    w("    { NULL, 0, 0 }")
    w("};")
    w("")
    if lay.ligatures:
        w(f"static ALLOC_SECTION_LDATA LIGATURE{lg_width} aLigature[] = {{")
        for vk, col, units in ligature_rows(lay):
            w(f"    {{ {_vkc(vk)}, {col}, {{ {', '.join(_cchar(u) if u == WCH_NONE else f'0x{u:04x}' for u in units)} }} }},")
        w(f"    {{ 0, 0, {{ {', '.join(['0'] * lg_width)} }} }}")
        w("};")
        w("")
    for label, names in (("aKeyNames", lay.keynames), ("aKeyNamesExt", lay.keynames_ext)):
        w(f"static ALLOC_SECTION_LDATA VSC_LPWSTR {label}[] = {{")
        for sc, name in names:
            w(f"    {{ 0x{sc:02x}, {_cstr(name)} }},")
        w("    { 0, NULL }")
        w("};")
        w("")
    w("static ALLOC_SECTION_LDATA KBDTABLES KbdTables = {")
    w("    &CharModifiers,")
    w("    aVkToWcharTable,")
    w("    NULL,                 /* no dead keys */")
    w("    aKeyNames,")
    w("    aKeyNamesExt,")
    w("    NULL,                 /* no dead-key names */")
    w("    ausVK,")
    w("    sizeof(ausVK) / sizeof(ausVK[0]),")
    w("    aE0VscToVk,")
    w("    aE1VscToVk,")
    w("    MAKELONG(KLLF_ALTGR, KBD_VERSION),")
    if lay.ligatures:
        w(f"    {lg_width},")
        w("    sizeof(aLigature[0]),")
        w("    (PLIGATURE1)aLigature,")
    else:
        w("    0, 0, NULL,")
    w("    0, 0                  /* type and subtype */")
    w("};")
    w("")
    w("PKBDTABLES KbdLayerDescriptor(VOID)")
    w("{")
    w("    return &KbdTables;")
    w("}")
    return "\n".join(o) + "\n"


def _std_vk(vk: int) -> str:
    for name, v, _ in STANDARD_ROWS:
        if v == vk:
            return name
    raise KlcError(f"no C name for VK 0x{vk:02x}")


def _version_parts(v: str):
    parts = [int(p) for p in v.split(".")]
    return (parts + [0, 0, 0, 0])[:4]


def _rcstr(s: str) -> str:
    return '"' + s.replace('"', '""') + '"'


def generate_rc(lay: Layout, dll_name: str) -> str:
    ver = _version_parts(lay.version)
    vs = ",".join(str(p) for p in ver)
    desc = lay.descriptions.get("0409", lay.description)
    langname = lay.languagenames.get("0409", "")
    return "\n".join([
        "/* Generated by klc.py. UTF-8. */",
        "#pragma code_page(65001)",
        "#include <windows.h>",
        "",
        "1 VERSIONINFO",
        f" FILEVERSION {vs}",
        f" PRODUCTVERSION {vs}",
        " FILEFLAGSMASK 0x3fL",
        " FILEFLAGS 0x0L",
        " FILEOS VOS_NT_WINDOWS32",
        " FILETYPE VFT_DLL",
        " FILESUBTYPE VFT2_DRV_KEYBOARD",
        "BEGIN",
        '    BLOCK "StringFileInfo"',
        "    BEGIN",
        '        BLOCK "000004B0"',
        "        BEGIN",
        f'            VALUE "CompanyName", {_rcstr(lay.company)}',
        f'            VALUE "FileDescription", {_rcstr(lay.description + " keyboard layout")}',
        f'            VALUE "FileVersion", {_rcstr(lay.version)}',
        f'            VALUE "InternalName", {_rcstr(dll_name)}',
        f'            VALUE "LegalCopyright", {_rcstr(lay.copyright)}',
        f'            VALUE "OriginalFilename", {_rcstr(dll_name + ".dll")}',
        f'            VALUE "ProductName", {_rcstr(lay.description)}',
        f'            VALUE "ProductVersion", {_rcstr(lay.version)}',
        "        END",
        "    END",
        '    BLOCK "VarFileInfo"',
        "    BEGIN",
        '        VALUE "Translation", 0x0000, 0x04B0',
        "    END",
        "END",
        "",
        "LANGUAGE LANG_ENGLISH, SUBLANG_ENGLISH_US",
        "STRINGTABLE",
        "BEGIN",
        f"    1000 {_rcstr(desc)}",
        f"    1100 {_rcstr(langname)}",
        "END",
        "",
    ])


def generate_tool_rc(lay: Layout, exe_name: str, what: str) -> str:
    """Version information for a program the installer ships (ztlsetup.exe). Its
    ProductName and ProductVersion are the layout DLL's, since code signing requires
    the same product name and version on every signed file."""
    ver = _version_parts(lay.version)
    vs = ",".join(str(p) for p in ver)
    return "\n".join([
        "/* Generated by klc.py. UTF-8. */",
        "#pragma code_page(65001)",
        "#include <windows.h>",
        "",
        "1 VERSIONINFO",
        f" FILEVERSION {vs}",
        f" PRODUCTVERSION {vs}",
        " FILEFLAGSMASK 0x3fL",
        " FILEFLAGS 0x0L",
        " FILEOS VOS_NT_WINDOWS32",
        " FILETYPE VFT_APP",
        " FILESUBTYPE 0x0L",
        "BEGIN",
        '    BLOCK "StringFileInfo"',
        "    BEGIN",
        '        BLOCK "000004B0"',
        "        BEGIN",
        f'            VALUE "CompanyName", {_rcstr(lay.company)}',
        f'            VALUE "FileDescription", {_rcstr(lay.description + " " + what)}',
        f'            VALUE "FileVersion", {_rcstr(lay.version)}',
        f'            VALUE "InternalName", {_rcstr(exe_name)}',
        f'            VALUE "LegalCopyright", {_rcstr(lay.copyright)}',
        f'            VALUE "OriginalFilename", {_rcstr(exe_name + ".exe")}',
        f'            VALUE "ProductName", {_rcstr(lay.description)}',
        f'            VALUE "ProductVersion", {_rcstr(lay.version)}',
        "        END",
        "    END",
        '    BLOCK "VarFileInfo"',
        "    BEGIN",
        '        VALUE "Translation", 0x0000, 0x04B0',
        "    END",
        "END",
        "",
    ])


def generate_def(dll_name: str) -> str:
    return f"LIBRARY {dll_name.upper()}\nEXPORTS\n    KbdLayerDescriptor @1\n"


def tables_lines(lay: Layout):
    """The tables as kbddump.c prints them back from a built DLL."""
    yield f"flags {MAKELONG(KLLF_ALTGR, KBD_VERSION):08x}"
    yield "mods 7 " + " ".join("x" if m is None else str(m) for m in mod_numbers(lay))
    for vk, attr, cells in table_rows(lay):
        yield f"vk {len(cells)} {vk:02x} {attr} " + " ".join(
            NONE if c == NONE else LGTR if c == LGTR else f"{c:04x}" for c in cells)
    for d in range(10):
        yield f"vk 1 {0x60 + d:02x} 0 {0x30 + d:04x}"
    if lay.ligatures:
        width = max(len(u) for u in lay.ligatures.values())
        yield f"lgmax {width}"
        for vk, col, units in ligature_rows(lay):
            yield f"lig {vk:02x} {col} " + " ".join(f"{u:04x}" for u in units)
    for k in lay.keys:
        if k.sc != 0x53:  # numpad decimal: ausVK holds DELETE, the char comes via VK_DECIMAL
            yield f"sc {k.sc:02x} {k.vk:02x}"


def MAKELONG(lo: int, hi: int) -> int:
    return (hi << 16) | lo


# ---------------------------------------------------------------- commands

def write(path: str, text: str) -> None:
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def cmd_generate(klc_path: str, outdir: str) -> int:
    import os
    lay = parse(read_klc(klc_path))
    os.makedirs(outdir, exist_ok=True)
    name = lay.name
    write(os.path.join(outdir, f"{name}.c"), generate_c(lay))
    write(os.path.join(outdir, f"{name}.rc"), generate_rc(lay, name))
    write(os.path.join(outdir, f"{name}.def"), generate_def(name))
    write(os.path.join(outdir, "ztlsetup.rc"),
          generate_tool_rc(lay, "ztlsetup", "keyboard layout setup helper"))
    write(os.path.join(outdir, "keys.tsv"),
          "".join(f"{k.sc:02x}\t{k.vk:02x}\n" for k in lay.keys))
    write(os.path.join(outdir, "expected.tsv"),
          "".join("\t".join([f"{sc:02x}", f"{vk:02x}", str(s), str(c), m, u]) + "\n"
                  for sc, vk, s, c, m, u in expected_rows(lay)))
    write(os.path.join(outdir, "tables.tsv"), "\n".join(tables_lines(lay)) + "\n")
    write(os.path.join(outdir, "layout.env"),
          f"NAME={name}\nVERSION={lay.version}\nLOCALEID={lay.localeid}\n"
          f"TEXT={lay.description}\nCOMPANY={lay.company}\nCOPYRIGHT={lay.copyright}\n")
    print(f"{name}: {len(lay.keys)} keys, {len(lay.ligatures)} ligatures, version {lay.version}")
    return 0


def _read_tsv(path: str):
    with open(path, encoding="utf-8") as f:
        return [line.rstrip("\r\n").split("\t") for line in f if line.strip()]


def cmd_typing(expected_path: str, actual_path: str) -> int:
    """Harness lines: sc vk state caps rc units (rc = ToUnicodeEx's return)."""
    actual = {}
    for row in _read_tsv(actual_path):
        if row[0].startswith("#"):
            continue
        sc, vk, state, caps, rc = row[:5]
        units = row[5] if len(row) > 5 else "-"
        n = int(rc)
        actual[(sc, vk, state, caps)] = "dead" if n < 0 else (units if n > 0 else "-")
    bad, logged, checked = [], [], 0
    for sc, vk, state, caps, mode, want in _read_tsv(expected_path):
        got = actual.get((sc, vk, state, caps))
        if got is None:
            bad.append(f"missing  sc={sc} vk={vk} state={state} caps={caps}")
        elif mode == "log":
            if got != "-":
                logged.append(f"sc={sc} vk={vk} state={state} caps={caps} -> {got}")
        else:
            checked += 1
            if got != want:
                bad.append(f"MISMATCH sc={sc} vk={vk} state={state} caps={caps}: want {want}, got {got}")
    print(f"typing: {checked} cells compared, {len(bad)} wrong, "
          f"{len(logged)} Ctrl cells with a Windows-supplied code (logged only)")
    for line in logged[:60]:
        print("  log  " + line)
    for line in bad:
        print("  " + line)
    return 1 if bad else 0


def cmd_tables(expected_path: str, dump_path: str) -> int:
    with open(expected_path, encoding="utf-8") as f:
        want = [l.rstrip("\r\n") for l in f if l.strip()]
    with open(dump_path, encoding="utf-8") as f:
        got = [l.rstrip("\r\n") for l in f if l.strip() and not l.startswith("#")]
    if want == got:
        print(f"tables: {len(want)} lines identical")
        return 0
    import difflib
    print("tables differ:")
    for line in difflib.unified_diff(want, got, "expected", "dump", lineterm="", n=1):
        print("  " + line)
    return 1


def main(argv) -> int:
    if len(argv) == 4 and argv[1] == "generate":
        return cmd_generate(argv[2], argv[3])
    if len(argv) == 4 and argv[1] == "typing":
        return cmd_typing(argv[2], argv[3])
    if len(argv) == 4 and argv[1] == "tables":
        return cmd_tables(argv[2], argv[3])
    print(__doc__)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except KlcError as e:
        print(f"klc.py: {e}", file=sys.stderr)
        sys.exit(1)
