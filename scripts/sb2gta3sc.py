#!/usr/bin/env python3
"""Generate gta3sc (thelink2012/gta3sc) XML config from Sanny Builder's library.

usage: sb2gta3sc.py <sa.json> <enums.json> <gta3sc config dir> <out dir>

  <gta3sc config dir>  the gta3sc "config" directory (with gta3sc.xml and gtasa/)
  <out dir>            receives sb-commands.xml, sb-constants.xml, sb2gta3sc-report.txt

Python 3 standard library only.  Nothing from the Sanny Builder library is
stored permanently: it is read at run time and turned into gta3sc XML.

What is generated
  * sb-commands.xml: every command of every sa.json extension (default, CLEO,
    CLEO+, CLEO 5 plugins, NewOpcodes, ...) whose opcode AND name are not
    already defined by stock gta3sc.  Stock definitions always win.
    Argument types are derived from sa.json (input params then output params,
    which is the on-disk order); plain "int" params of extension commands
    (CLEO, CLEO+, plugins) become PARAM, because Sanny Builder does not
    type-check them and scripts pass floats to e.g. WRITE_STRUCT_PARAM; enum / entity annotations are learned from the
    commands that both sa.json and stock gta3sc define (majority vote on
    "sa.json type X <-> gta3sc Enum/Entity Y").
    Plus a short fixed table of GTA3script keywords that gta3sc's stock config
    lacks but Sanny Builder / CLEO scripts use (TRUE, FALSE, RETURN_TRUE,
    RETURN_FALSE) - see COMPAT_COMMANDS.
  * sb-constants.xml: every integer enum of enums.json as a Global enum, with
    names PREFIX_MEMBER, where PREFIX is the enum name in SNAKE_CASE
    and also joined (PedStat -> PED_STAT_ and PEDSTAT_), members in SNAKE_CASE
    (BeachGirl -> BEACH_GIRL), plus PREFIX_ALIASES for CLEO+ names that do not
    derive from the Sanny enum name.  Names already known to stock gta3sc (any
    enum, including default models) are skipped, so stock values/semantics win.
"""
import collections
import json
import os
import re
import sys
import xml.etree.ElementTree as ET
from xml.sax.saxutils import quoteattr

EXT_PRIORITY = ["default", "CLEO", "CLEO+", "file", "ini", "input", "math", "memory",
                "audio", "bitwise", "clipboard", "debug", "text", "NewOpcodes",
                "imgui", "SAMPFUNCS", "Sphere"]

STOCK_FILES = ["gta3sc.xml", "gtasa/alternators.xml", "gtasa/commands.xml",
               "gtasa/constants.xml", "gtasa/default.xml", "gtasa/cleo.xml",
               "gtasa/extensions.xml", "gtasa/sounds.xml", "gtasa/eventchoices.xml",
               "gtasa/taskchoices.xml", "gtasa/taskopcodes.xml"]

COMPAT_COMMANDS = [("TRUE", 0x485), ("FALSE", 0x59A),
                   ("RETURN_TRUE", 0x485), ("RETURN_FALSE", 0x59A)]

PREFIX_ALIASES = {"ListType": ["DATATYPE"]}


def snake(name):
    s = re.sub(r"[^0-9A-Za-z]+", "_", name)
    s = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", s)
    s = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", s)
    return s.strip("_").upper()


def load_stock(cfg_dir):
    cmd_names, cmd_ids, const_names, unsupported = set(), {}, set(), set()
    for rel in STOCK_FILES:
        path = os.path.join(cfg_dir, rel)
        if not os.path.exists(path):
            continue
        root = ET.parse(path).getroot()
        for c in root.iter("Command"):
            cmd_names.add(c.get("Name").upper())
            if c.get("Supported") == "false":
                unsupported.add(c.get("Name").upper())
            if c.get("ID") is not None:
                cmd_ids.setdefault(int(c.get("ID"), 0) & 0x7FFF, []).append(c)
        for k in root.iter("Constant"):
            const_names.add(k.get("Name").upper())
    return cmd_names, cmd_ids, const_names, unsupported - {
        c.get("Name").upper() for rel in STOCK_FILES if os.path.exists(os.path.join(cfg_dir, rel))
        for c in ET.parse(os.path.join(cfg_dir, rel)).getroot().iter("Command")
        if c.get("Supported") != "false"}


def learn_annotations(lib_cmds, stock_ids):
    """Vote sa.json param type -> stock gta3sc (Enum, Entity) per argument."""
    votes = collections.defaultdict(collections.Counter)
    for ext, c in lib_cmds:
        op = int(c["id"], 16)
        if op not in stock_ids:
            continue
        params = c.get("input", []) + c.get("output", [])
        for node in stock_ids[op]:
            if node.get("Name").upper() != c["name"].upper():
                continue
            args = list(node.iter("Arg"))
            if len(args) != len(params):
                continue
            for p, a in zip(params, args):
                votes[p["type"]][(a.get("Enum"), a.get("Entity"))] += 1
    table = {}
    for ty, ctr in votes.items():
        (enum, entity), n = ctr.most_common(1)[0]
        if n >= 1 and (enum or entity):
            table[ty] = (enum, entity)
    return table


def arg_xml(p, is_out, annotations, known_enums, loose_int=False):
    ty = p["type"]
    src = p.get("source")
    attrs = []
    variadic = ty == "arguments"
    if variadic:
        attrs = [("Type", "PARAM"), ("Optional", "true")]
        if is_out:
            attrs.append(("Out", "true"))
        else:
            attrs += [("AllowTextLabel", "true"), ("PreserveCase", "true")]
        return attrs
    if ty == "float":
        gtype = "FLOAT"
    elif ty == "label":
        gtype = "LABEL"
    elif ty in ("string", "string128"):
        gtype = "STRING"
    elif ty in ("gxt_key", "zone_key"):
        gtype = "TEXT_LABEL"
    elif ty == "any" or (ty == "int" and loose_int):
        gtype = "PARAM"
    else:
        gtype = "INT"
    attrs.append(("Type", gtype))
    if is_out:
        attrs.append(("Out", "true"))
    if gtype == "STRING":
        attrs += [("AllowPointer", "true"), ("PreserveCase", "true")]
    if gtype == "LABEL":
        return attrs
    if not is_out:
        if src == "var_any":
            attrs.append(("AllowConst", "false"))
        elif src == "var_local":
            attrs += [("AllowConst", "false"), ("AllowGlobalVar", "false")]
        elif src == "var_global":
            attrs += [("AllowConst", "false"), ("AllowLocalVar", "false")]
        elif src == "literal":
            attrs += [("AllowGlobalVar", "false"), ("AllowLocalVar", "false")]
    else:
        if src == "var_local":
            attrs.append(("AllowGlobalVar", "false"))
        elif src == "var_global":
            attrs.append(("AllowLocalVar", "false"))
    if gtype == "INT" and ty in annotations:
        enum, entity = annotations[ty]
        if enum and enum.upper() in known_enums:
            attrs.append(("Enum", enum))
        if entity:
            attrs.append(("Entity", entity))
    return attrs


def fmt_cmd(name, op, args, supported=True, comment=None):
    head = f'    <Command ID="0x{op:x}" Name={quoteattr(name)}'
    if not supported:
        head += ' Supported="false"'
    lines = []
    if comment:
        lines.append(f"    <!-- {comment} -->")
    if not args:
        lines.append(head + "/>")
        return lines
    lines.append(head + ">")
    lines.append("      <Args>")
    for a in args:
        lines.append("        <Arg " + " ".join(f"{k}={quoteattr(v)}" for k, v in a) + "/>")
    lines.append("      </Args>")
    lines.append("    </Command>")
    return lines


def main():
    if len(sys.argv) != 5:
        print(__doc__)
        sys.exit(2)
    sa_path, enums_path, cfg_dir, out_dir = sys.argv[1:5]
    lib = json.load(open(sa_path, encoding="utf-8"))
    enums = json.load(open(enums_path, encoding="utf-8"))
    os.makedirs(out_dir, exist_ok=True)

    stock_names, stock_ids, stock_consts, stock_unsupported = load_stock(cfg_dir)
    stock_enum_names = set()
    for rel in STOCK_FILES:
        path = os.path.join(cfg_dir, rel)
        if os.path.exists(path):
            for e in ET.parse(path).getroot().iter("Enum"):
                stock_enum_names.add(e.get("Name").upper())
    stock_enum_names |= {"MODEL", "DEFAULTMODEL", "SCRIPTSTREAM"}

    rank = {n: i for i, n in enumerate(EXT_PRIORITY)}
    exts = sorted(lib["extensions"], key=lambda e: (rank.get(e["name"], 99), e["name"]))
    lib_cmds = [(e["name"], c) for e in exts for c in e["commands"]]
    annotations = learn_annotations(lib_cmds, stock_ids)

    report = []
    out = ['<?xml version="1.0" encoding="UTF-8"?>',
           f"<!-- Generated by sb2gta3sc.py from Sanny Builder library sa.json "
           f"v{lib.get('meta', {}).get('version', '?')} - do not edit, do not redistribute -->",
           "<GTA3Script>", "  <Commands>"]
    for name, op in COMPAT_COMMANDS:
        out += fmt_cmd(name, op, [], comment=f"compat: {name} = opcode {op:04X}")
    compat_names = {n for n, _ in COMPAT_COMMANDS}

    seen_names, seen_ids = set(), set()
    counts = collections.Counter()
    skipped_name = []
    for ext, c in lib_cmds:
        op = int(c["id"], 16)
        name = c["name"].upper()
        if not re.fullmatch(r"[A-Z_][A-Z0-9_]*", name):
            report.append(f"invalid name: {ext} {c['id']} {c['name']!r}")
            continue
        if op in stock_ids:
            counts["stock-id"] += 1
            continue
        if name in seen_names:
            skipped_name.append(f"{ext} {c['id']} {name} (name taken by a higher-priority extension)")
            continue
        if name in stock_unsupported and name not in compat_names:
            report.append(f"override: {ext} {c['id']} {name} replaces stock unsupported command")
        elif name in stock_names or name in compat_names:
            skipped_name.append(f"{ext} {c['id']} {name} (name already in stock gta3sc with another opcode)")
            continue
        if op in seen_ids:
            counts["dup-id"] += 1
        seen_names.add(name)
        seen_ids.add(op)
        loose = ext != "default"
        args = [arg_xml(p, False, annotations, stock_enum_names, loose) for p in c.get("input", [])]
        args += [arg_xml(p, True, annotations, stock_enum_names, loose) for p in c.get("output", [])]
        supported = not c.get("attrs", {}).get("is_unsupported", False)
        out += fmt_cmd(name, op, args, supported)
        counts[ext] += 1
    out += ["  </Commands>", "</GTA3Script>", ""]
    with open(os.path.join(out_dir, "sb-commands.xml"), "w", encoding="utf-8") as f:
        f.write("\n".join(out))

    names = {}
    conflicts = set()
    for ename, members in enums.items():
        if any(isinstance(v, str) for v in members.values()):
            report.append(f"enum {ename}: string-valued, skipped")
            continue
        prefixes = [snake(ename), re.sub(r"[^0-9A-Za-z]", "", ename).upper()]
        prefixes += PREFIX_ALIASES.get(ename, [])
        prefixes = list(dict.fromkeys(prefixes))
        value = -1
        for m, v in members.items():
            value = value + 1 if v is None else int(v)
            ms = snake(m)
            if not ms:
                continue
            for p in prefixes:
                n = f"{p}_{ms}"
                if n in stock_consts or n in conflicts:
                    continue
                if n in names and names[n][0] != value:
                    conflicts.add(n)
                    del names[n]
                    continue
                names.setdefault(n, (value, ename))
    by_enum = collections.defaultdict(list)
    for n, (v, e) in names.items():
        by_enum[e].append((n, v))
    out = ['<?xml version="1.0" encoding="UTF-8"?>',
           "<!-- Generated by sb2gta3sc.py from Sanny Builder library enums.json - do not edit, do not redistribute -->",
           "<GTA3Script>", "  <Constants>"]
    for e in sorted(by_enum):
        out.append(f'    <Enum Name="SB_{snake(e)}" Global="true">')
        for n, v in by_enum[e]:
            out.append(f"      <Constant Name={quoteattr(n)} Value=\"{v}\"/>")
        out.append("    </Enum>")
    out += ["  </Constants>", "</GTA3Script>", ""]
    with open(os.path.join(out_dir, "sb-constants.xml"), "w", encoding="utf-8") as f:
        f.write("\n".join(out))

    total = sum(v for k, v in counts.items() if k not in ("stock-id", "dup-id"))
    report.insert(0, f"commands generated: {total} "
                     + ", ".join(f"{k}={v}" for k, v in sorted(counts.items())))
    report.append(f"learned type annotations: {len(annotations)}")
    report.append(f"constants generated: {len(names)} in {len(by_enum)} enums; "
                  f"ambiguous names dropped: {len(conflicts)}")
    report += [f"ambiguous constant: {n}" for n in sorted(conflicts)]
    report += [f"skipped command: {s}" for s in skipped_name]
    with open(os.path.join(out_dir, "sb2gta3sc-report.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(report) + "\n")
    print("\n".join(report[:4]))
    print(f"skipped commands (name clash): {len(skipped_name)}; see sb2gta3sc-report.txt")


if __name__ == "__main__":
    main()
