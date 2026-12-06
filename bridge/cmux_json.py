"""Sets automation.socketControlMode = "password" in cmux.json, which is JSONC.

Comments and formatting are kept and nothing else is touched. A missing file
is created with just that setting. Used by shannon-bridge:

    python3 bridge/cmux_json.py ~/.config/cmux/cmux.json
"""
import json
import os
import re
import sys
import time

ENTRY = '"automation": { "socketControlMode": "password" }'


def strip_jsonc(t):
    out, i, n, in_str = [], 0, len(t), False
    while i < n:
        c = t[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(t[i + 1]); i += 2; continue
            if c == '"':
                in_str = False
            i += 1; continue
        if c == '"':
            in_str = True; out.append(c); i += 1; continue
        if t.startswith("//", i):
            j = t.find("\n", i); i = n if j < 0 else j; continue
        if t.startswith("/*", i):
            j = t.find("*/", i + 2); i = n if j < 0 else j + 2; continue
        out.append(c); i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


def code_index(t, ch, start=0):
    """Index of the first `ch` at or after `start` outside strings and comments."""
    i, n, in_str = start, len(t), False
    while i < n:
        c = t[i]
        if in_str:
            if c == "\\":
                i += 2; continue
            if c == '"':
                in_str = False
        elif t.startswith("//", i):
            j = t.find("\n", i); i = n if j < 0 else j; continue
        elif t.startswith("/*", i):
            j = t.find("*/", i + 2); i = n if j < 0 else j + 2; continue
        elif c == ch:
            return i
        elif c == '"':
            in_str = True
        i += 1
    return -1


def code_strings(t):
    """(start, end) of every string literal outside comments."""
    pos = 0
    while True:
        q = code_index(t, '"', pos)
        if q < 0:
            return
        end = q + 1
        while end < len(t) and t[end] != '"':
            end += 2 if t[end] == "\\" else 1
        yield q, end + 1
        pos = end + 1


def insert_after_brace(src, brace, text, empty):
    """Puts `text` as the first member of the object opened at `brace`."""
    head, rest = src[: brace + 1], src[brace + 1 :]
    sep = "" if empty else ","
    if rest.split("\n", 1)[0].strip() == "" and "\n" in rest:
        # `{` ends its line: add a line of its own.
        nl = rest.index("\n")
        return head + rest[:nl] + "\n  " + text + sep + rest[nl:]
    return head + " " + text + (sep + " " if not empty else " ") + rest.lstrip(" ")


def set_password_mode(src):
    """Returns the edited text, or None when nothing needs to change."""
    data = json.loads(strip_jsonc(src) or "{}")
    if not isinstance(data, dict):
        raise ValueError("the top level is not an object")
    auto = data.get("automation")
    if isinstance(auto, dict) and auto.get("socketControlMode") == "password":
        return None
    if not strip_jsonc(src).strip():
        return "{\n  " + ENTRY + "\n}\n"
    if auto is None:
        out = insert_after_brace(src, code_index(src, "{"), ENTRY, empty=not data)
    elif not isinstance(auto, dict):
        raise ValueError('"automation" is not an object')
    else:
        mode_re = re.compile(r'"socketControlMode"\s*:\s*"[^"]*"')
        keys = [q for q, _ in code_strings(src)]
        m = next((m for m in (mode_re.match(src, q) for q in keys) if m), None)
        if "socketControlMode" in auto and m:
            out = src[: m.start()] + '"socketControlMode": "password"' + src[m.end() :]
        else:
            q = next((q for q in keys if re.match(r'"automation"\s*:\s*\{', src[q:])), None)
            if q is None:
                raise ValueError('could not find "automation"')
            brace = code_index(src, "{", q)
            out = insert_after_brace(src, brace, '"socketControlMode": "password"', empty=not auto)
    d = json.loads(strip_jsonc(out))
    if d.get("automation", {}).get("socketControlMode") != "password":
        raise ValueError("edit failed")
    return out


def main(path):
    src = open(path).read() if os.path.exists(path) else ""
    try:
        out = set_password_mode(src)
    except (json.JSONDecodeError, ValueError) as e:
        sys.exit(f'could not edit {path} ({e}); set automation.socketControlMode to "password" by hand')
    if out is not None:
        # Back up only when something changes, so re-running setup doesn't
        # pile up copies.
        if src:
            stamp = time.strftime("%Y%m%d-%H%M%S")
            with open(f"{path}.bak.{stamp}", "w") as f:
                f.write(src)
        with open(path, "w") as f:
            f.write(out)


if __name__ == "__main__":
    main(sys.argv[1])
