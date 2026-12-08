#!/usr/bin/env python3
"""Generate the Round-5 micro-bisect variants from the faithful Repro4.swift.

No macro rebuild: each variant replaces either `@UnionValue` or `@AppEntity` with the exact
text that macro generated, so a passing variant identifies the legal change.

Usage: diag-round5-gen.py <Repro4.swift> <out-dir>
"""

from __future__ import annotations

import pathlib
import re
import sys

UNION_BOTH = '''
extension AudioItem: AppIntents._IntentValueRepresentable, AppIntents.AppUnionValue {
    typealias ValueType = Self
    typealias UnwrappedType = Self
    typealias Specification = AppIntents.EmptyResolverSpecification<Self>
    nonisolated static var defaultResolverSpecification: AppIntents.EmptyResolverSpecification<Self> {
        AppIntents.EmptyResolverSpecification()
    }
    nonisolated static var allIntentValueTypes: [any AppIntents._IntentValue.Type] {
        [(SongEntity).self, (AlbumEntity).self, (ArtistEntity).self]
    }
    nonisolated var asIntentValue: any AppIntents._IntentValue {
        switch self {
        case .song(let v): return v
        case .album(let v): return v
        case .artist(let v): return v
        }
    }
    enum Cases: String, AppIntents.AppUnionValueCasesProviding {
        typealias UnionValue = AudioItem
        case song
        case album
        case artist
    }
}
'''

ENTITY_MANUAL = '''
extension AlbumEntity: AppIntents.AppEntity, AppIntents.AssistantSchemaEntity {
    static let __appSchemaEntity = AppIntents.AppSchema(.audio.album)
}
extension ArtistEntity: AppIntents.AppEntity, AppIntents.AssistantSchemaEntity {
    static let __appSchemaEntity = AppIntents.AppSchema(.audio.artist)
}
'''


def main() -> int:
    src = pathlib.Path(sys.argv[1]).read_text()
    out = pathlib.Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)

    no_union = re.sub(r"^@UnionValue\n", "", src, flags=re.M)
    no_entity_macro = re.sub(
        r"^@AppEntity\(schema: \.audio\.(album|artist)\)\n", "", src, flags=re.M
    )

    variants = {
        # T1: manual union extension identical to the macro output, @AppEntity still live
        "T1_inline_union": no_union + UNION_BOTH,
        # T2a: only _IntentValueRepresentable
        "T2a_ivr_only": no_union
        + '''
extension AudioItem: AppIntents._IntentValueRepresentable {
    typealias ValueType = Self
    typealias UnwrappedType = Self
    nonisolated static var allIntentValueTypes: [any AppIntents._IntentValue.Type] {
        [(SongEntity).self, (AlbumEntity).self, (ArtistEntity).self]
    }
    nonisolated var asIntentValue: any AppIntents._IntentValue {
        switch self { case .song(let v): return v; case .album(let v): return v; case .artist(let v): return v }
    }
}
''',
        # T2b: only AppUnionValue
        "T2b_union_only": no_union
        + '''
extension AudioItem: AppIntents.AppUnionValue {
    typealias ValueType = Self
    typealias UnwrappedType = Self
    enum Cases: String, AppIntents.AppUnionValueCasesProviding {
        typealias UnionValue = AudioItem
        case song
        case album
        case artist
    }
}
''',
        # T2c: both protocols, empty body
        "T2c_empty_body": no_union
        + "\nextension AudioItem: AppIntents._IntentValueRepresentable, AppIntents.AppUnionValue {}\n",
        # T2d: both protocols, no Cases enum
        "T2d_no_cases": no_union + UNION_BOTH.split("    enum Cases")[0] + "}\n",
        # T4: two separate extensions
        "T4_two_extensions": no_union
        + '''
extension AudioItem: AppIntents._IntentValueRepresentable {
    nonisolated static var allIntentValueTypes: [any AppIntents._IntentValue.Type] {
        [(SongEntity).self, (AlbumEntity).self, (ArtistEntity).self]
    }
    nonisolated var asIntentValue: any AppIntents._IntentValue {
        switch self { case .song(let v): return v; case .album(let v): return v; case .artist(let v): return v }
    }
}
extension AudioItem: AppIntents.AppUnionValue {
    typealias ValueType = Self
    typealias UnwrappedType = Self
}
''',
        # T3: @UnionValue live, manual combined entity extensions
        "T3_manual_entity_ext": no_entity_macro + ENTITY_MANUAL,
        # T3b: as T3 plus manual @AppIntents.EntityProperty on the entity-typed properties
        "T3b_manual_property": (no_entity_macro + ENTITY_MANUAL).replace(
            "    var artists: [ArtistEntity]\n    var album: AlbumEntity?",
            "    @AppIntents.EntityProperty var artists: [ArtistEntity]\n"
            "    @AppIntents.EntityProperty var album: AlbumEntity?",
        ),
        # T5: manual entity extensions without @available on the extension (struct keeps its own)
        "T5_no_available": no_entity_macro + ENTITY_MANUAL,
    }

    for name, text in variants.items():
        (out / f"{name}.swift").write_text(text)
    print(f"wrote {len(variants)} variants to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
