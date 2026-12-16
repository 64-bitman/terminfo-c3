#!/usr/bin/env python3
"""Turn the C tables from `infocmp -E` into C3 enums with associated values.

Usage:
    infocmp -E linux | python3 infocmp2c3.py > linux.c3
    python3 infocmp2c3.py tables.c > linux.c3
"""

import re
import sys

# One C string literal assigned to a variable:  static char NAME[] = "...";
STRING_DEF = re.compile(r'static\s+char\s+(\w+)\s*\[\]\s*=\s*"((?:\\.|[^"\\])*)";')

# One table:  static <type> <term>_<kind>_data[] = { ... };
TABLE = re.compile(
    r"static\s[^=;]*?\b(\w+)_(bool|number|string)_data\s*\[\]\s*=\s*\{(.*?)\};", re.S
)

# One table row:  /*  1: am */ TRUE,
ROW = re.compile(r"/\*\s*\d+:\s*(\w+)\s*\*/\s*([^,\n]+),")

# kind -> (C3 enum suffix, C3 type of the associated value)
KINDS = {
    "bool": ("Bool", "bool"),
    "number": ("Number", "int"),
    "string": ("String", "String"),
}


def decode_c(text):
    """C string literal contents -> the real characters."""
    simple = {"a": 7, "b": 8, "f": 12, "n": 10, "r": 13, "t": 9, "v": 11}

    def replace(m):
        esc = m.group(1)
        if esc[0] in "01234567":  # octal, e.g. \033
            return chr(int(esc, 8))
        if esc[0] == "x" and len(esc) > 1:  # hex, e.g. \x1b
            return chr(int(esc[1:], 16))
        return chr(simple[esc]) if esc in simple else esc  # \\ and \"

    return re.sub(r"\\([0-7]{1,3}|x[0-9a-fA-F]+|.)", replace, text)


def encode_c3(text):
    """Real characters -> C3 string literal (C3 has no octal escapes)."""
    out = []
    for ch in text:
        if ch in '"\\':
            out.append("\\" + ch)
        elif " " <= ch <= "~":
            out.append(ch)
        else:
            out.append(f"\\x{ord(ch):02x}")
    return '"' + "".join(out) + '"'


def c3_name(cap, used):
    """C3 enum values must be UPPERCASE, and kbeg / kBEG would then collide."""
    if re.fullmatch(r"k[A-Z]+", cap):  # shifted keys: kBEG, kDC, ...
        name = "K_SHIFT_" + cap[1:]
    else:
        name = cap.upper()
    while name in used:  # safety net for any other clash
        name += "_2"
    used.add(name)
    return name


def c3_value(kind, raw, strings):
    if kind == "bool":
        return "true" if raw == "TRUE" else "false"
    if kind == "number":
        special = {"ABSENT_NUMERIC": "-1", "CANCELLED_NUMERIC": "-2"}
        return special.get(raw, raw)
    if raw in ("ABSENT_STRING", "CANCELLED_STRING"):
        return '""'  # empty string = not supported
    return encode_c3(strings[raw])


def convert(source):
    strings = {name: decode_c(body) for name, body in STRING_DEF.findall(source)}
    out = [
        "module terminfo;",
        "",
    ]  # Make sure to change this! (too fucking lazy to do it here...)

    for term, kind, body in TABLE.findall(source):
        suffix, c3_type = KINDS[kind]
        type_name = "".join(part.capitalize() for part in term.split("_")) + suffix
        rows = ROW.findall(body)
        used = set()
        entries = [
            (c3_name(cap, used), c3_value(kind, raw.strip(), strings))
            for cap, raw in rows
        ]
        width = max(len(name) for name, _ in entries)

        out.append(f"enum {type_name} : int ({c3_type} val)")
        out.append("{")
        out += [
            f"\t{name:<{width}} {{ {"{}" if value == '""' else value} }},"
            for name, value in entries
        ]
        out += ["}", ""]

    if len(out) == 2:
        sys.exit("error: no tables found (expected `infocmp -E` output)")
    return "\n".join(out)


def main():
    if len(sys.argv) > 1:
        with open(sys.argv[1]) as f:
            source = f.read()
    else:
        source = sys.stdin.read()
    print(convert(source), end="")


if __name__ == "__main__":
    main()
