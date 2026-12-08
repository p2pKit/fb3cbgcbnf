#!/usr/bin/env python3
"""Generate the Round-6 variants from the faithful Repro4.swift (both macros live).

Each variant perturbs only the application source, simulating a candidate AppEntityMacro
change without rebuilding OpenAppleMacros:
  R6a  @Property on 5 stored vars (Property is in kEntityExcludedAttrs)
  R6b  @AppIntents.EntityProperty on the same 5 vars (source-written attribute)
  R6c  { didSet {} } on the entity-typed vars only (accessorBlock != nil)
  R6d  { didSet {} } on all 5 stored vars
  R6e  @UnionValue replaced by `extension AudioItem: Sendable {}`
  R6f  @Property only on the three entity-typed vars

Usage: diag-round6-gen.py <Repro4.swift> <out-dir>
"""

from __future__ import annotations

import pathlib
import re
import sys

FIVE = {
    ("SongEntity", "artists"): "    var artists: [ArtistEntity]",
    ("SongEntity", "album"): "    var album: AlbumEntity?",
    ("AlbumEntity", "title"): "    var title: String",
    ("AlbumEntity", "artists"): "    var artists: [ArtistEntity]",
    ("ArtistEntity", "name"): "    var name: String",
}
THREE = {k: v for k, v in FIVE.items() if k[1] in ("artists", "album")}


def struct_span(text: str, name: str) -> tuple[int, int]:
    start = text.index(f"struct {name}")
    # find the closing brace at column 0 after the declaration
    end = text.index("\n}\n", start) + 3
    return start, end


def edit_in_struct(text: str, name: str, fn) -> str:
    start, end = struct_span(text, name)
    return text[:start] + fn(text[start:end]) + text[end:]


def prefix_var(text: str, name: str, var: str, attr: str) -> str:
    def fn(block: str) -> str:
        line = FIVE[(name, var)]
        assert line in block, (name, var)
        return block.replace(line, f"    {attr}\n{line}", 1)

    return edit_in_struct(text, name, fn)


def add_didset(text: str, name: str, var: str) -> str:
    def fn(block: str) -> str:
        line = FIVE[(name, var)]
        assert line in block, (name, var)
        return block.replace(line, f"{line} {{ didSet {{}} }}", 1)

    return edit_in_struct(text, name, fn)


def main() -> int:
    src = pathlib.Path(sys.argv[1]).read_text()
    out = pathlib.Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)

    def with_attrs(attr: str, mapping: dict) -> str:
        text = src
        for (struct, var) in mapping:
            text = prefix_var(text, struct, var, attr)
        return text

    variants = {}

    # R6a: @Property on all five stored vars
    variants["R6a_at_property"] = with_attrs("@Property", FIVE)

    # R6b: @AppIntents.EntityProperty on all five
    variants["R6b_explicit_ep"] = with_attrs("@AppIntents.EntityProperty", FIVE)

    # R6c: didSet only on entity-typed vars
    text = src
    for struct, var in THREE:
        text = add_didset(text, struct, var)
    variants["R6c_no_ep_on_entity_refs"] = text

    # R6d: didSet on all five
    text = src
    for struct, var in FIVE:
        text = add_didset(text, struct, var)
    variants["R6d_no_ep_anywhere"] = text

    # R6e: plain Sendable instead of @UnionValue
    text = re.sub(r"^@UnionValue\n", "", src, flags=re.M)
    text += "\nextension AudioItem: Sendable {}\n"
    variants["R6e_sendable_only"] = text

    # R6f: @Property only on entity-typed vars
    variants["R6f_property_only_on_refs"] = with_attrs("@Property", THREE)

    for name, text in variants.items():
        (out / f"{name}.swift").write_text(text)
    print(f"wrote {len(variants)} variants to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
