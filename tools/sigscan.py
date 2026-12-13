#!/usr/bin/env python3
"""Check gamedata/l4d2_moreplayers.txt against real L4D2 server binaries (`make sigscan`).

For every Linux signature:
  "@symbol"         must exist in the library's ELF symbol tables (.dynsym or .symtab);
  "\\x55\\x8B..."    byte pattern (\\x2A = wildcard) must match exactly once in the
                    library's executable segments.
For every memory patch (Keys patch:<module>:<name>:sig|offset|verify|patch):
  the bytes at signature + offset must equal "verify" ("??" = any byte).

The library comes from the signature's "library" value ("server" or "engine";
default "server"). Prints one line per key and exits non-zero on any failure.

Usage:
  sigscan.py --server-dir /path/to/l4d2-server
  sigscan.py --server left4dead2/bin/server_srv.so --engine bin/engine_srv.so

Stdlib only; ELF is parsed with struct.
"""

from __future__ import annotations

import argparse
import re
import struct
import sys
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_gamedata import GAME, KVError, kv_get, kv_parse  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent

# Where the libraries live inside a server install. The first existing path wins.
SERVER_CANDIDATES = ("left4dead2/bin/server_srv.so", "left4dead2/bin/server.so")
ENGINE_CANDIDATES = ("bin/engine_srv.so", "bin/engine.so")

PT_LOAD, PF_X = 1, 1
SHT_SYMTAB, SHT_DYNSYM = 2, 11


@dataclass
class Segment:
    vaddr: int
    offset: int
    filesz: int
    executable: bool


class Elf:
    def __init__(self, path: Path):
        self.path = path
        self.data = path.read_bytes()
        d = self.data
        if d[:4] != b"\x7fELF":
            raise ValueError(f"{path}: not an ELF file")
        self.is64 = d[4] == 2
        if d[5] != 1:
            raise ValueError(f"{path}: big-endian ELF is not supported")

        if self.is64:
            (e_phoff, e_shoff) = struct.unpack_from("<QQ", d, 0x20)
            (e_phentsize, e_phnum, e_shentsize, e_shnum) = struct.unpack_from("<HHHH", d, 0x36)
        else:
            (e_phoff, e_shoff) = struct.unpack_from("<II", d, 0x1C)
            (e_phentsize, e_phnum, e_shentsize, e_shnum) = struct.unpack_from("<HHHH", d, 0x2A)

        self.segments: list[Segment] = []
        for i in range(e_phnum):
            off = e_phoff + i * e_phentsize
            if self.is64:
                p_type, p_flags, p_offset, p_vaddr, _, p_filesz = struct.unpack_from("<IIQQQQ", d, off)
            else:
                p_type, p_offset, p_vaddr, _, p_filesz, _, p_flags = struct.unpack_from("<IIIIIII", d, off)
            if p_type == PT_LOAD:
                self.segments.append(Segment(p_vaddr, p_offset, p_filesz, bool(p_flags & PF_X)))

        self.symbols: dict[str, int] = {}
        sections = []
        for i in range(e_shnum):
            off = e_shoff + i * e_shentsize
            if self.is64:
                _, sh_type, _, _, sh_offset, sh_size, sh_link, _, _, sh_entsize = struct.unpack_from("<IIQQQQIIQQ", d, off)
            else:
                _, sh_type, _, _, sh_offset, sh_size, sh_link, _, _, sh_entsize = struct.unpack_from("<IIIIIIIIII", d, off)
            sections.append((sh_type, sh_offset, sh_size, sh_link, sh_entsize))

        for sh_type, sh_offset, sh_size, sh_link, sh_entsize in sections:
            if sh_type not in (SHT_SYMTAB, SHT_DYNSYM) or not sh_entsize:
                continue
            str_off = sections[sh_link][1]
            for j in range(sh_size // sh_entsize):
                off = sh_offset + j * sh_entsize
                if self.is64:
                    st_name, _, _, st_shndx, st_value = struct.unpack_from("<IBBHQ", d, off)
                else:
                    st_name, st_value, _, _, _, st_shndx = struct.unpack_from("<IIIBBH", d, off)
                if st_shndx == 0 or not st_name:  # undefined or unnamed
                    continue
                end = d.index(b"\0", str_off + st_name)
                name = d[str_off + st_name:end].decode("utf-8", "replace")
                self.symbols.setdefault(name, st_value)

    def vaddr_to_offset(self, vaddr: int) -> int | None:
        for s in self.segments:
            if s.vaddr <= vaddr < s.vaddr + s.filesz:
                return s.offset + (vaddr - s.vaddr)
        return None

    def find_pattern(self, pattern: re.Pattern) -> list[int]:
        """File offsets of every match inside executable segments."""
        hits = []
        for s in self.segments:
            if not s.executable:
                continue
            chunk = self.data[s.offset:s.offset + s.filesz]
            # Overlapping matches count too: a pattern must be unique at every position.
            pos = 0
            while True:
                m = pattern.search(chunk, pos)
                if not m:
                    break
                hits.append(s.offset + m.start())
                pos = m.start() + 1
        return hits


def parse_signature(sig: str) -> re.Pattern:
    """SourceMod signature text ("\\x55\\x2A\\x8B") -> bytes regex; \\x2A is a wildcard."""
    parts = re.findall(r"\\x([0-9A-Fa-f]{2})|(.)", sig, re.S)
    out = []
    for hexpair, literal in parts:
        if hexpair:
            b = int(hexpair, 16)
            out.append(b"." if b == 0x2A else re.escape(bytes([b])))
        else:
            out.append(re.escape(literal.encode("latin-1")))
    return re.compile(b"".join(out), re.S)


def resolve(elf: Elf, sig: str) -> tuple[str, int | None]:
    """Returns (status, file offset)."""
    if sig.startswith("@"):
        vaddr = elf.symbols.get(sig[1:])
        if vaddr is None:
            return "missing (symbol not found)", None
        off = elf.vaddr_to_offset(vaddr)
        return ("ok", off) if off is not None else ("missing (symbol outside loaded segments)", None)
    hits = elf.find_pattern(parse_signature(sig))
    if not hits:
        return "missing (pattern not found)", None
    if len(hits) > 1:
        return f"ambiguous ({len(hits)} matches)", None
    return "ok", hits[0]


def find_library(root: Path, candidates) -> Path | None:
    for c in candidates:
        if (root / c).is_file():
            return root / c
    return None


def main() -> int:
    ap = argparse.ArgumentParser(description="Verify gamedata signatures and patches against server binaries.")
    ap.add_argument("--server-dir", type=Path, help="L4D2 dedicated server install (contains left4dead2/ and bin/)")
    ap.add_argument("--server", type=Path, help="path to server_srv.so")
    ap.add_argument("--engine", type=Path, help="path to engine_srv.so")
    ap.add_argument("--gamedata", type=Path, default=ROOT / "gamedata" / "l4d2_moreplayers.txt")
    args = ap.parse_args()

    libs: dict[str, Path | None] = {"server": args.server, "engine": args.engine}
    if args.server_dir:
        libs["server"] = libs["server"] or find_library(args.server_dir, SERVER_CANDIDATES)
        libs["engine"] = libs["engine"] or find_library(args.server_dir, ENGINE_CANDIDATES)
    if not libs["server"] and not libs["engine"]:
        ap.error("give --server-dir, or --server and/or --engine")

    try:
        tree = kv_parse(args.gamedata.read_text(encoding="utf-8"))
    except (OSError, KVError) as e:
        print(f"sigscan: {args.gamedata}: {e}", file=sys.stderr)
        return 2
    game = kv_get(kv_get(tree, "Games") or [], GAME) or []
    signatures = kv_get(game, "Signatures") or []
    keys = kv_get(game, "Keys") or []

    elves: dict[str, Elf] = {}

    def elf_for(library: str) -> Elf | None:
        if library not in elves:
            path = libs.get(library)
            elves[library] = Elf(path) if path else None
        return elves[library]

    failures = 0
    offsets: dict[str, tuple[Elf, int]] = {}

    for name, body, _ in signatures:
        if not isinstance(body, list):
            continue
        sig = kv_get(body, "linux")
        library = (kv_get(body, "library") or "server").lower()
        if not isinstance(sig, str):
            continue
        elf = elf_for(library)
        if elf is None:
            print(f"skip     {name} (no {library} library given)")
            continue
        status, off = resolve(elf, sig)
        print(f"{'ok' if status == 'ok' else 'FAIL':8} {name} [{library}] {'' if status == 'ok' else status}".rstrip())
        if status == "ok":
            offsets[name] = (elf, off)
        else:
            failures += 1

    patches: dict[str, dict[str, str]] = {}
    for key, value, _ in keys:
        parts = key.split(":")
        if len(parts) == 4 and parts[0] == "patch" and isinstance(value, str):
            patches.setdefault(f"{parts[1]}:{parts[2]}", {})[parts[3]] = value

    for name, p in sorted(patches.items()):
        if not all(k in p for k in ("sig", "offset", "verify")):
            print(f"FAIL     patch {name} (incomplete; run make check)")
            failures += 1
            continue
        if p["sig"] not in offsets:
            print(f"FAIL     patch {name} (signature {p['sig']} unresolved)")
            failures += 1
            continue
        elf, base = offsets[p["sig"]]
        expected = [None if b == "??" else int(b, 16) for b in p["verify"].split()]
        at = base + int(p["offset"], 0)
        actual = elf.data[at:at + len(expected)]
        if len(actual) == len(expected) and all(e is None or e == a for e, a in zip(expected, actual)):
            print(f"ok       patch {name}")
        else:
            want = " ".join("??" if e is None else f"{e:02X}" for e in expected)
            print(f"FAIL     patch {name} verify mismatch: expected {want}, found {actual.hex(' ').upper()}")
            failures += 1

    total = sum(1 for _, b, _ in signatures if isinstance(b, list)) + len(patches)
    print(f"sigscan: {total - failures}/{total} ok" + ("" if total else " (no signatures or patches defined yet)"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
