#!/usr/bin/env python3
"""Extract the inventory of core Neovim from its reference documentation.

usage: extract.py DOC_DIR OUT_JSON

Reads index.txt (every key in every mode and every Ex command), options.txt
(every option with its type and scope), autocmd.txt (every event), api.txt
(every API function) and the Lua reference files (function tags by module).
Writes one JSON file. Nothing here knows about VimScenic.
"""
import json
import re
import sys
from pathlib import Path

doc = Path(sys.argv[1])
out = Path(sys.argv[2])


def read(name):
    return (doc / name).read_text(encoding="utf-8", errors="replace")


# ----------------------------------------------------------------- index.txt
def index_sections():
    text = read("index.txt").split("\n")
    # (start tag of the section, key in the output)
    marks = [
        ("*insert-index*", "insert"),
        ("*normal-index*", "normal"),
        ("*objects*", "objects"),
        ("*CTRL-W*", "ctrl_w"),
        ("*[* *]*", "brackets"),
        ("*g*", "g"),
        ("*z*", "z"),
        ("*operator-pending-index*", "operator_pending"),
        ("*visual-index*", "visual"),
        ("*ex-edit-index*", "cmdline_edit"),
        ("*terminal-mode-index*", "terminal"),
        ("*:index*", "ex"),
    ]
    starts = []
    for i, line in enumerate(text):
        for tag, key in marks:
            if line.rstrip().endswith(tag) and not any(k == key for _, k in starts):
                starts.append((i, key))
    starts.sort()
    sections = {}
    for n, (i, key) in enumerate(starts):
        end = starts[n + 1][0] if n + 1 < len(starts) else len(text)
        sections[key] = parse_table(text[i + 1 : end], ex=(key == "ex"))
    return sections


ROW = re.compile(r"^\|([^|]+)\|\s+(.*)$")


def parse_table(lines, ex=False):
    rows = []
    for line in lines:
        m = ROW.match(line)
        if m:
            tag, rest = m.group(1), m.group(2)
            parts = [p for p in re.split(r"\t+", rest) if p != ""]
            if ex:
                key = parts[0].strip() if parts else tag
                desc = " ".join(p.strip() for p in parts[1:])
            else:
                key = parts[0].strip() if parts else tag
                desc_parts = parts[1:]
                # a leading "1 " or "2 " is the note column (1 = motion, 2 = repeatable)
                desc = " ".join(p.strip() for p in desc_parts)
                desc = re.sub(r"^[12]\s+", "", desc)
            rows.append({"tag": tag, "key": key, "desc": desc.strip()})
        elif rows and re.match(r"^\t{2,}\S", line):
            rows[-1]["desc"] = (rows[-1]["desc"] + " " + line.strip()).strip()
    return rows


# --------------------------------------------------------------- options.txt
def options():
    text = read("options.txt").split("\n")
    quick = {}
    for line in read("quickref.txt").split("\n"):
        m = re.match(r"^'([a-z0-9]+)'\s+(?:'([a-z0-9]+)'\s+)?(.*)$", line)
        if m:
            quick[m.group(1)] = (m.group(2) or "", m.group(3).strip())
    found = {}
    head = re.compile(r"^'([a-z0-9]+)'(?:\s+'([a-z0-9]+)')*\s+(boolean|number|string)\b(.*)$")
    for i, line in enumerate(text):
        m = head.match(line)
        if not m:
            continue
        name, kind = m.group(1), m.group(3)
        scope = ""
        for nxt in text[i + 1 : i + 4]:
            s = nxt.strip()
            if s.startswith("global") or s.startswith("local to"):
                scope = re.sub(r"\s*\|.*", "", s)
                break
        short, desc = quick.get(name, ("", ""))
        if name not in found:
            found[name] = {"tag": "'%s'" % name, "short": short, "type": kind, "scope": scope, "desc": desc}
    for name, (short, desc) in quick.items():
        found.setdefault(name, {"tag": "'%s'" % name, "short": short, "type": "", "scope": "", "desc": desc})
    return [found[k] for k in sorted(found)]


# --------------------------------------------------------------- autocmd.txt
def events():
    text = read("autocmd.txt")
    start = text.index("*autocmd-events*")
    end = text.index("*autocmd-pattern*") if "*autocmd-pattern*" in text else len(text)
    body = text[start:end].split("\n")
    rows, seen = [], set()
    for i, line in enumerate(body):
        for name in re.findall(r"\*([A-Z][A-Za-z]+)\*", line):
            if name in seen:
                continue
            seen.add(name)
            desc = ""
            # the description starts on the same line as the event name, or below
            for nxt in body[i + 1 : i + 6]:
                m = re.match(r"^%s\s+(\S.*)$" % re.escape(name), nxt)
                if m:
                    desc = m.group(1).strip()
                    break
            if not desc:
                for nxt in body[i + 1 : i + 4]:
                    s = nxt.strip()
                    if s and not s.startswith("*"):
                        desc = re.sub(r"^%s\s*" % re.escape(name), "", s)
                        break
            rows.append({"tag": name, "desc": desc})
    return rows


# ------------------------------------------------------------- function tags
def function_tags(name, pattern):
    rows, seen = [], set()
    text = read(name).split("\n")
    for i, line in enumerate(text):
        for tag in re.findall(r"\*(" + pattern + r")\*", line):
            if tag in seen:
                continue
            seen.add(tag)
            desc = ""
            for nxt in text[i + 1 : i + 8]:
                s = nxt.strip()
                if s and not s.startswith("*") and not s.startswith("Attributes") and not s.startswith("Parameters"):
                    desc = s
                    break
            rows.append({"tag": tag, "desc": desc})
    return rows


def lua_modules():
    files = ["lua.txt", "lsp.txt", "treesitter.txt", "diagnostic.txt", "pack.txt", "health.txt", "plugins.txt"]
    mods = {}
    for f in files:
        if not (doc / f).exists():
            continue
        for row in function_tags(f, r"vim\.[A-Za-z0-9_.:]+\(\)|[A-Za-z]+:[A-Za-z_]+\(\)"):
            tag = row["tag"]
            mod = ".".join(tag.split("(")[0].split(".")[:-1]) if tag.startswith("vim.") else tag.split(":")[0]
            mods.setdefault(mod, []).append(tag)
    return {k: sorted(v) for k, v in sorted(mods.items())}


def vimscript_functions():
    """Every built-in function, with the group the user manual files it under."""
    text = read("usr_41.txt").split("\n")
    start = next(i for i, l in enumerate(text) if "*function-list*" in l)
    group, groups, descs = "", {}, {}
    for line in text[start + 1 :]:
        if line.startswith("====="):
            break
        m = re.match(r"^([A-Z][A-Za-z ,/&()-]+):\s*(\*.*)?$", line)
        if m:
            group = m.group(1).strip()
            continue
        m = re.match(r"^\t([a-z][a-z0-9_]*)\(\)\s+(.*)$", line)
        if m and group:
            groups.setdefault(m.group(1), group)
            descs.setdefault(m.group(1), m.group(2).strip())
    rows = []
    for r in function_tags("vimfn.txt", r"[a-z][a-z0-9_]*\(\)"):
        name = r["tag"][:-2]
        rows.append({"tag": r["tag"], "group": groups.get(name, ""), "desc": descs.get(name, r["desc"])})
    return rows


def lua_functions():
    rows = []
    for mod, tags in lua_modules().items():
        for t in tags:
            rows.append({"tag": t, "module": mod, "desc": ""})
    return rows


def main():
    inv = index_sections()
    inv["options"] = options()
    inv["events"] = events()
    inv["api"] = function_tags("api.txt", r"nvim_[a-z0-9_]+\(\)")
    inv["functions"] = vimscript_functions()
    inv["lua"] = lua_functions()
    inv["vvars"] = [r["tag"] for r in function_tags("vvars.txt", r"v:[a-z_]+")]
    out.write_text(json.dumps(inv, indent=1, ensure_ascii=False))
    for k, v in inv.items():
        n = len(v)
        print("%-22s %d" % (k, n))


main()
