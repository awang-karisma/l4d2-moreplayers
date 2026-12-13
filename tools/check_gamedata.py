#!/usr/bin/env python3
"""Static consistency checks for l4d2-moreplayers (run by `make check`).

Gamedata
  - every key the code looks up exists in gamedata/l4d2_moreplayers.txt, in the
    right section, with a Linux value;
  - every gamedata entry is used by the code or referenced by another entry;
  - no Windows values (Linux only in 1.x), detour functions are prefixed "l4d2mp::";
  - memory patches (Keys "patch:<module>:<name>:sig|offset|verify|patch") are
    complete, and verify/patch are hex byte strings of equal length ("??" in
    verify = any byte; "??" in patch = computed by the module at Enable time).

Module registry (core/modules.sp)
  - every module file in fixes/ and slots/ is included, and every ModuleId has a
    Modules_Register line plus a case in both Modules_CallSetup and Modules_CallEnable;
  - every registered module has a row in CREDITS.md and a "replaced" conflict entry.

Conflict list (core/conflicts.sp)
  - "replaced" targets are module ids from CREDITS.md;
  - no marker cvar/command is a name this plugin registers itself;
  - no "allowed" plugin also appears as replaced/incompatible.

Warnings (not failures): signatures that Left4DHooks' gamedata also defines.

Stdlib only. Exit status 0 = clean, 1 = errors.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GAME = "left4dead2"
SECTIONS = ("Offsets", "Signatures", "Addresses", "Functions", "Keys")
PATCH_PARTS = ("sig", "offset", "verify", "patch")


# --------------------------------------------------------------------------- KeyValues

class KVError(Exception):
    pass


def kv_tokens(text: str):
    i, n, line = 0, len(text), 1
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif c.isspace():
            i += 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            if j < 0:
                raise KVError(f"line {line}: unterminated /* comment")
            line += text.count("\n", i, j)
            i = j + 2
        elif c in "{}":
            yield c, line
            i += 1
        elif c == '"':
            j = i + 1
            buf = []
            while j < n and text[j] != '"':
                if text[j] == "\\" and j + 1 < n:
                    buf.append(text[j:j + 2])
                    j += 2
                    continue
                if text[j] == "\n":
                    raise KVError(f"line {line}: newline inside a quoted string")
                buf.append(text[j])
                j += 1
            if j >= n:
                raise KVError(f"line {line}: unterminated string")
            yield ("str", "".join(buf)), line
            i = j + 1
        else:
            j = i
            while j < n and not text[j].isspace() and text[j] not in '{}"':
                j += 1
            yield ("str", text[i:j]), line
            i = j


def kv_parse(text: str) -> list:
    """Parse KeyValues into nested lists of (key, value|list, line) to keep duplicates."""
    tokens = list(kv_tokens(text))
    pos = 0

    def block(depth: int) -> list:
        nonlocal pos
        items = []
        while pos < len(tokens):
            tok, line = tokens[pos]
            if tok == "}":
                if depth == 0:
                    raise KVError(f"line {line}: unexpected }}")
                pos += 1
                return items
            if tok == "{":
                raise KVError(f"line {line}: unexpected {{")
            key = tok[1]
            pos += 1
            if pos >= len(tokens):
                raise KVError(f"line {line}: key {key!r} has no value")
            nxt, _ = tokens[pos]
            if nxt == "{":
                pos += 1
                items.append((key, block(depth + 1), line))
            elif nxt == "}":
                raise KVError(f"line {line}: key {key!r} has no value")
            else:
                items.append((key, nxt[1], line))
                pos += 1
        if depth != 0:
            raise KVError("unexpected end of file (missing })")
        return items

    return block(0)


def kv_get(items: list, key: str):
    for k, v, _ in items:
        if k.lower() == key.lower():
            return v
    return None


# --------------------------------------------------------------------------- SourcePawn source

def strip_comments(src: str) -> str:
    """Remove // and /* */ comments, keeping string and char literals intact."""
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if c in "\"'":
            j = i + 1
            while j < n and src[j] != c and src[j] != "\n":
                j += 2 if src[j] == "\\" else 1
            out.append(src[i:j + 1])
            i = j + 1
        elif src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            seg = src[i:n if j < 0 else j + 2]
            out.append("\n" * seg.count("\n"))
            i = n if j < 0 else j + 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def source_files() -> list[Path]:
    files = [ROOT / "scripting" / "l4d2_moreplayers.sp"]
    files += sorted((ROOT / "scripting" / "l4d2mp").rglob("*.sp"))
    return files


# (regex, section) for gamedata lookups. The key must be a string literal.
LOOKUPS = [
    (r'MP_GD_GetOffset\s*\(\s*[^,]+,\s*"([^"]+)"', "Offsets"),
    (r'MP_GD_GetAddress\s*\(\s*[^,]+,\s*"([^"]+)"', "Addresses"),
    (r'MP_GD_GetMemSig\s*\(\s*[^,]+,\s*"([^"]+)"', "Signatures"),
    (r'MP_GD_GetKeyValue\s*\(\s*[^,]+,\s*"([^"]+)"', "Keys"),
    (r'MP_GD_StartSDKCall\s*\([^;]*?SDKConf_Signature\s*,\s*"([^"]+)"', "Signatures"),
    (r'MP_GD_StartSDKCall\s*\([^;]*?SDKConf_Virtual\s*,\s*"([^"]+)"', "Offsets"),
    (r'MP_GD_StartSDKCall\s*\([^;]*?SDKConf_Address\s*,\s*"([^"]+)"', "Addresses"),
    (r'PrepSDKCall_SetFromConf\s*\([^,]+,\s*SDKConf_Signature\s*,\s*"([^"]+)"', "Signatures"),
    (r'PrepSDKCall_SetFromConf\s*\([^,]+,\s*SDKConf_Virtual\s*,\s*"([^"]+)"', "Offsets"),
    (r'PrepSDKCall_SetFromConf\s*\([^,]+,\s*SDKConf_Address\s*,\s*"([^"]+)"', "Addresses"),
    (r'\.GetOffset\s*\(\s*"([^"]+)"', "Offsets"),
    (r'\.GetAddress\s*\(\s*"([^"]+)"', "Addresses"),
    (r'\.GetMemSig\s*\(\s*"([^"]+)"', "Signatures"),
    (r'\.GetKeyValue\s*\(\s*"([^"]+)"', "Keys"),
    (r'(?:DynamicDetour|DynamicHook)\.FromConf\s*\(\s*[^,]+,\s*"([^"]+)"', "Functions"),
    (r'MP_Detour_\w+\s*\(\s*[^,]+,\s*"([^"]+)"', "Functions"),
]
PATCH_LOOKUP = r'MP_Patch_Setup\s*\(\s*[^,]+,\s*"([^"]+)"'


# --------------------------------------------------------------------------- checks

class Report:
    def __init__(self):
        self.errors: list[str] = []
        self.warnings: list[str] = []

    def error(self, msg: str):
        self.errors.append(msg)

    def warn(self, msg: str):
        self.warnings.append(msg)


# Signatures Left4DHooks' gamedata also has, but that no Left4DHooks native exposes.
L4DH_NO_NATIVE = {
    "KeyValues::GetString": "transition_restore reads raw KeyValues* from the saved-data arrays",
    "KeyValues::SetString": "transition_restore writes raw KeyValues* in the saved-data arrays",
}

PATCH_BYTES = re.compile(r"^(?:[0-9A-Fa-f]{2}|\?\?)(?:\s+(?:[0-9A-Fa-f]{2}|\?\?))*$")


def has_linux(value) -> bool:
    if isinstance(value, list):
        return kv_get(value, "linux") is not None
    return False


def check_gamedata(rep: Report, sources: dict[Path, str]) -> dict:
    path = ROOT / "gamedata" / "l4d2_moreplayers.txt"
    try:
        tree = kv_parse(path.read_text(encoding="utf-8"))
    except (OSError, KVError) as e:
        rep.error(f"{path.relative_to(ROOT)}: {e}")
        return {}

    games = kv_get(tree, "Games")
    if not isinstance(games, list):
        rep.error("gamedata: missing \"Games\" root")
        return {}
    for key, _, line in games:
        if key != GAME:
            rep.error(f"gamedata line {line}: only a \"{GAME}\" section is allowed, found {key!r}")
    game = kv_get(games, GAME)
    if not isinstance(game, list):
        rep.error(f"gamedata: missing \"{GAME}\" section")
        return {}

    defined: dict[str, dict[str, tuple]] = {s: {} for s in SECTIONS}
    for section, body, line in game:
        if section not in SECTIONS:
            rep.error(f"gamedata line {line}: unexpected section {section!r}")
            continue
        if not isinstance(body, list):
            rep.error(f"gamedata line {line}: {section} must be a block")
            continue
        for key, value, kline in body:
            if key in defined[section]:
                rep.error(f"gamedata line {kline}: duplicate {section} key {key!r}")
            defined[section][key] = (value, kline)

    def walk_windows(items, where):
        for key, value, line in items:
            if key.lower() in ("windows", "mac"):
                rep.error(f"gamedata line {line}: {where}: {key} values aren't maintained (Linux only)")
            if isinstance(value, list):
                walk_windows(value, where)

    walk_windows(game, GAME)

    # Entry shape
    for key, (value, line) in defined["Offsets"].items():
        if not has_linux(value):
            rep.error(f"gamedata line {line}: offset {key!r} has no linux value")
    for key, (value, line) in defined["Signatures"].items():
        if not has_linux(value):
            rep.error(f"gamedata line {line}: signature {key!r} has no linux value")
    for key, (value, line) in defined["Addresses"].items():
        if not isinstance(value, list) or (kv_get(value, "signature") is None and not has_linux(value)):
            rep.error(f"gamedata line {line}: address {key!r} needs a signature or a linux block")
    for key, (value, line) in defined["Functions"].items():
        if not key.startswith("l4d2mp::"):
            rep.error(f"gamedata line {line}: detour function {key!r} must be prefixed \"l4d2mp::\"")
        if not isinstance(value, list) or (kv_get(value, "signature") is None and kv_get(value, "offset") is None):
            rep.error(f"gamedata line {line}: function {key!r} needs a signature or an offset")

    # Keys used by the code
    used: dict[str, set[str]] = {s: set() for s in SECTIONS}
    for file, text in sources.items():
        rel = file.relative_to(ROOT)
        for pattern, section in LOOKUPS:
            for m in re.finditer(pattern, text, re.S):
                key = m.group(1)
                used[section].add(key)
                if key not in defined[section]:
                    rep.error(f"{rel}: uses {section[:-1].lower()} {key!r}, which gamedata doesn't define")
        for m in re.finditer(PATCH_LOOKUP, text):
            name = m.group(1)
            for part in PATCH_PARTS:
                k = f"patch:{name}:{part}"
                used["Keys"].add(k)
                if k not in defined["Keys"]:
                    rep.error(f"{rel}: patch {name!r} has no gamedata key {k!r}")

    # Patches defined in Keys
    patches: dict[str, dict[str, tuple]] = {}
    for key, (value, line) in defined["Keys"].items():
        if key.startswith("patch:"):
            parts = key.split(":")
            if len(parts) != 4 or parts[3] not in PATCH_PARTS:
                rep.error(f"gamedata line {line}: patch key {key!r} must be patch:<module>:<name>:{'|'.join(PATCH_PARTS)}")
                continue
            if isinstance(value, list):
                rep.error(f"gamedata line {line}: patch key {key!r} must be a plain value")
                continue
            patches.setdefault(f"{parts[1]}:{parts[2]}", {})[parts[3]] = (value, line)

    for name, parts in patches.items():
        missing = [p for p in PATCH_PARTS if p not in parts]
        if missing:
            rep.error(f"gamedata: patch {name!r} is missing {', '.join(missing)}")
            continue
        sig = parts["sig"][0]
        if sig not in defined["Signatures"]:
            rep.error(f"gamedata line {parts['sig'][1]}: patch {name!r} uses undefined signature {sig!r}")
        try:
            int(parts["offset"][0], 0)
        except ValueError:
            rep.error(f"gamedata line {parts['offset'][1]}: patch {name!r} offset {parts['offset'][0]!r} is not a number")
        verify, patch = parts["verify"][0].strip(), parts["patch"][0].strip()
        # "??" in verify bytes = any byte (e.g. a call's relative address).
        if not PATCH_BYTES.match(verify) or not re.search(r"[0-9A-Fa-f]{2}", verify):
            rep.error(f"gamedata line {parts['verify'][1]}: patch {name!r} verify bytes must be hex pairs or ??, with at least one hex pair")
        # "??" in patch bytes = computed by the module at Enable time (e.g. a MaxClients byte).
        if not PATCH_BYTES.match(patch):
            rep.error(f"gamedata line {parts['patch'][1]}: patch {name!r} replacement bytes must be hex pairs or ??")
        if PATCH_BYTES.match(verify) and PATCH_BYTES.match(patch) and len(verify.split()) != len(patch.split()):
            rep.error(f"gamedata: patch {name!r} verify and patch have different lengths")

    # Unused entries (references between entries count as use)
    referenced: dict[str, set[str]] = {s: set() for s in SECTIONS}
    for section in ("Addresses", "Functions"):
        for value, _ in defined[section].values():
            if isinstance(value, list):
                sig = kv_get(value, "signature")
                linux = kv_get(value, "linux")
                if sig is None and isinstance(linux, list):
                    sig = kv_get(linux, "signature")  # Addresses: "linux" { "signature" ... }
                if isinstance(sig, str):
                    referenced["Signatures"].add(sig)
                    if sig not in defined["Signatures"]:
                        rep.error(f"gamedata: {section[:-1].lower()} entry references undefined signature {sig!r}")
                off = kv_get(value, "offset")
                if isinstance(off, str):
                    referenced["Offsets"].add(off)
                    if off not in defined["Offsets"]:
                        rep.error(f"gamedata: {section[:-1].lower()} entry references undefined offset {off!r}")
    for parts in patches.values():
        if "sig" in parts:
            referenced["Signatures"].add(parts["sig"][0])

    for section in SECTIONS:
        for key, (_, line) in defined[section].items():
            if key not in used[section] and key not in referenced[section]:
                rep.error(f"gamedata line {line}: {section[:-1].lower()} {key!r} is not used by any module")

    return defined


def parse_conflicts(rep: Report, text: str) -> list[dict]:
    entries = []
    row = re.compile(r'\{\s*' + r'\s*,\s*'.join([r'"([^"]*)"'] * 7) + r'\s*\}')
    for m in row.finditer(text):
        cat, file, name, cvar, cmd, lib, target = m.groups()
        if cat not in ("replaced", "incompatible", "allowed"):
            rep.error(f"conflicts.sp: unknown category {cat!r} for {file!r}")
        entries.append(dict(category=cat, file=file, name=name, cvar=cvar, command=cmd, library=lib, target=target))
    if not entries:
        rep.error("conflicts.sp: no conflict entries found (parser out of date?)")
    return entries


def check_registry(rep: Report, sources: dict[Path, str]):
    modules_sp = ROOT / "scripting" / "l4d2mp" / "core" / "modules.sp"
    text = sources.get(modules_sp, "")

    enum = re.search(r"enum\s+ModuleId\s*\{(.*?)\}", text, re.S)
    ids = []
    if not enum:
        rep.error("modules.sp: enum ModuleId not found")
    else:
        names = [t.strip() for t in enum.group(1).split(",") if t.strip()]
        if not names or names[-1] != "Module_Count":
            rep.error("modules.sp: Module_Count must be the last ModuleId")
        ids = [n for n in names if n != "Module_Count"]

    registered = {m.group(1): m.group(2) for m in re.finditer(r'Modules_Register\s*\(\s*(Module_\w+)\s*,\s*"([^"]+)"', text)}
    setup = re.search(r"Modules_CallSetup\s*\([^)]*\)\s*\{(.*?)\n\}", text, re.S)
    enable = re.search(r"Modules_CallEnable\s*\([^)]*\)\s*\{(.*?)\n\}", text, re.S)
    setup_cases = set(re.findall(r"case\s+(Module_\w+)\s*:", setup.group(1))) if setup else set()
    enable_cases = set(re.findall(r"case\s+(Module_\w+)\s*:", enable.group(1))) if enable else set()

    for mid in ids:
        if mid not in registered:
            rep.error(f"modules.sp: {mid} has no Modules_Register line")
        if mid not in setup_cases:
            rep.error(f"modules.sp: {mid} has no case in Modules_CallSetup")
        if mid not in enable_cases:
            rep.error(f"modules.sp: {mid} has no case in Modules_CallEnable")
    for mid in registered:
        if mid not in ids:
            rep.error(f"modules.sp: Modules_Register uses {mid}, which isn't a ModuleId")

    included = set(re.findall(r'#include\s+"l4d2mp/([^"]+)"', text))
    module_dir = ROOT / "scripting" / "l4d2mp"
    module_files = sorted((module_dir / "fixes").glob("*.sp"))
    slots = module_dir / "slots" / "slots.sp"
    if slots.exists():
        module_files.append(slots)
    for f in module_files:
        rel = f.relative_to(module_dir).as_posix()
        if rel not in included:
            rep.error(f"modules.sp: module file {rel} is not included")

    credits = (ROOT / "CREDITS.md").read_text(encoding="utf-8")
    credit_ids = set(re.findall(r"^\|\s*`([a-z0-9_]+)`", credits, re.M))

    conflicts = parse_conflicts(rep, sources.get(ROOT / "scripting" / "l4d2mp" / "core" / "conflicts.sp", ""))
    replaced_targets = {e["target"] for e in conflicts if e["category"] == "replaced"}

    for mid, module_id in registered.items():
        if module_id not in credit_ids:
            rep.error(f"CREDITS.md: module {module_id!r} has no row")
        if module_id not in replaced_targets:
            rep.error(f"conflicts.sp: module {module_id!r} has no \"replaced\" entry for its upstream plugin")

    for e in conflicts:
        if e["category"] == "replaced" and e["target"] not in credit_ids:
            rep.error(f"conflicts.sp: replaced entry {e['file']!r} targets {e['target']!r}, which isn't a module id in CREDITS.md")

    # Markers must not be names we register ourselves.
    own = set()
    for text in sources.values():
        own.update(re.findall(r'(?:CreateConVar|MP_Config_Create)\s*\(\s*"([^"]+)"', text))
        own.update(re.findall(r'Reg(?:Console|Admin|Server)Cmd\s*\(\s*"([^"]+)"', text))
        own.update(re.findall(r'RegPluginLibrary\s*\(\s*"([^"]+)"', text))
    own.update(f"l4d2mp_fix_{m}" for m in registered.values())
    for e in conflicts:
        for field in ("cvar", "command", "library"):
            if e[field] and e[field] in own:
                rep.error(f"conflicts.sp: marker {field} {e[field]!r} of {e['file']!r} is registered by this plugin too")

    allowed = {e["file"].lower() for e in conflicts if e["category"] == "allowed"}
    for e in conflicts:
        if e["category"] != "allowed" and e["file"].lower() in allowed:
            rep.error(f"conflicts.sp: {e['file']!r} is listed as allowed and as {e['category']}")
        if e["category"] != "allowed" and not e["file"]:
            rep.error(f"conflicts.sp: a {e['category']} entry has no file name")

    return registered


def warn_left4dhooks_overlap(rep: Report, defined: dict):
    path = ROOT / "upstream" / "_reference" / "left4dhooks" / "left4dhooks.l4d2.txt"
    if not path.exists() or not defined:
        return
    try:
        tree = kv_parse(path.read_text(encoding="utf-8", errors="replace"))
    except KVError:
        return
    games = kv_get(tree, "Games") or []
    l4dh = set()
    for key, value, _ in games:
        if key == GAME and isinstance(value, list):
            sigs = kv_get(value, "Signatures")
            if isinstance(sigs, list):
                l4dh.update(k for k, _, _ in sigs)
    detoured = set()
    for value, _ in defined.get("Functions", {}).values():
        if isinstance(value, list) and isinstance(kv_get(value, "signature"), str):
            detoured.add(kv_get(value, "signature"))
    patch_bases = {v for k, (v, _) in defined.get("Keys", {}).items() if k.startswith("patch:") and k.endswith(":sig")}
    for key in sorted((set(defined.get("Signatures", {})) & l4dh) - detoured - patch_bases - L4DH_NO_NATIVE.keys()):
        rep.warn(f"signature {key!r} is also in Left4DHooks' gamedata and isn't detoured here; call its native instead")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("-q", "--quiet", action="store_true", help="print only problems")
    args = ap.parse_args()

    rep = Report()
    sources = {}
    for f in source_files():
        try:
            sources[f] = strip_comments(f.read_text(encoding="utf-8"))
        except OSError as e:
            rep.error(f"{f}: {e}")

    defined = check_gamedata(rep, sources)
    registered = check_registry(rep, sources)
    warn_left4dhooks_overlap(rep, defined)

    for w in rep.warnings:
        print(f"warning: {w}")
    for e in rep.errors:
        print(f"error: {e}")
    if rep.errors:
        print(f"check_gamedata: {len(rep.errors)} error(s)")
        return 1
    if not args.quiet:
        n = sum(len(v) for v in defined.values()) if defined else 0
        print(f"check_gamedata: ok ({n} gamedata entries, {len(registered)} modules)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
