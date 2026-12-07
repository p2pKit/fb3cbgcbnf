"""Minimal, dependency-free reader for Xcode's OpenStep-style project.pbxproj.

The qualification harness must never modify the application's project file.  This
module only reads it so the external xtool manifest and the static audit are
derived from the exact target membership Xcode itself uses.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path


class PBXParseError(RuntimeError):
    pass


def _load(path: Path) -> dict:
    text = Path(path).read_text(encoding="utf-8")
    index = 0
    length = len(text)

    def skip() -> None:
        nonlocal index
        while index < length:
            char = text[index]
            if char in " \t\r\n":
                index += 1
            elif text.startswith("/*", index):
                end = text.find("*/", index + 2)
                if end < 0:
                    raise PBXParseError("unterminated block comment")
                index = end + 2
            elif text.startswith("//", index):
                end = text.find("\n", index + 2)
                index = length if end < 0 else end + 1
            else:
                return

    def parse():
        nonlocal index
        skip()
        if index >= length:
            raise PBXParseError("unexpected end of file")
        char = text[index]
        if char == "{":
            index += 1
            result: dict = {}
            while True:
                skip()
                if index >= length:
                    raise PBXParseError("unterminated dictionary")
                if text[index] == "}":
                    index += 1
                    return result
                key = parse()
                skip()
                if index >= length or text[index] != "=":
                    raise PBXParseError(f"expected '=' at byte {index}")
                index += 1
                value = parse()
                skip()
                if index >= length or text[index] != ";":
                    raise PBXParseError(f"expected ';' at byte {index}")
                index += 1
                result[str(key)] = value
        if char == "(":
            index += 1
            result_list = []
            while True:
                skip()
                if index >= length:
                    raise PBXParseError("unterminated array")
                if text[index] == ")":
                    index += 1
                    return result_list
                result_list.append(parse())
                skip()
                if index < length and text[index] == ",":
                    index += 1
        if char == '"':
            index += 1
            out = []
            while index < length and text[index] != '"':
                if text[index] == "\\" and index + 1 < length:
                    out.append(text[index + 1])
                    index += 2
                else:
                    out.append(text[index])
                    index += 1
            if index >= length:
                raise PBXParseError("unterminated string")
            index += 1
            return "".join(out)
        start = index
        while index < length and text[index] not in ' \t\r\n=;,(){}"':
            index += 1
        if start == index:
            raise PBXParseError(f"unexpected byte {text[index]!r} at {index}")
        return text[start:index]

    document = parse()
    if not isinstance(document, dict):
        raise PBXParseError("project is not a dictionary")
    return document


@dataclass
class Target:
    name: str
    identifier: str
    product_type: str
    product_name: str
    sources: list[str] = field(default_factory=list)
    resources: list[str] = field(default_factory=list)
    settings: dict[str, dict] = field(default_factory=dict)


class Project:
    def __init__(self, path: Path):
        self.path = Path(path)
        self.document = _load(self.path)
        self.objects: dict[str, dict] = self.document.get("objects", {})
        self.root_id: str = self.document.get("rootObject", "")
        self._parents: dict[str, str] = {}
        for object_id, obj in self.objects.items():
            for child in obj.get("children", []) or []:
                self._parents[str(child)] = object_id

    # ------------------------------------------------------------------ paths
    def _is_variant_group(self, object_id: str) -> bool:
        return self.objects.get(object_id, {}).get("isa") == "PBXVariantGroup"

    def resolve_path(self, object_id: str) -> str | None:
        obj = self.objects.get(object_id, {})
        if obj.get("sourceTree") == "SOURCE_ROOT" and obj.get("path"):
            return str(obj["path"])
        if obj.get("sourceTree") == "<absolute>" and obj.get("path"):
            return str(obj["path"])
        parts: list[str] = []
        current: str | None = object_id
        while current:
            obj = self.objects.get(current, {})
            isa = obj.get("isa")
            path = obj.get("path")
            if path:
                # A variant group's ``name`` is the resource name; its ``path``
                # (when present) is the directory that holds the localizations.
                parts.append(str(path))
            elif isa in ("PBXFileReference", "PBXFileSystemSynchronizedRootGroup"):
                parts.append(str(obj.get("name") or current))
            current = self._parents.get(current)
        if not parts:
            return None
        return "/".join(reversed(parts))

    # ---------------------------------------------------------------- targets
    def _configuration_ids(self, target: dict) -> dict[str, str]:
        config_list = self.objects.get(str(target.get("buildConfigurationList", "")), {})
        result = {}
        for config_id in config_list.get("buildConfigurations", []) or []:
            config = self.objects.get(str(config_id), {})
            result[str(config.get("name"))] = str(config_id)
        return result

    def _phase_entries(self, target: dict, phase_isa: str) -> list[str]:
        result: list[str] = []
        for phase_id in target.get("buildPhases", []) or []:
            phase = self.objects.get(str(phase_id), {})
            if phase.get("isa") != phase_isa:
                continue
            for build_file_id in phase.get("files", []) or []:
                build_file = self.objects.get(str(build_file_id), {})
                file_ref = build_file.get("fileRef")
                if not file_ref:
                    continue
                file_ref = str(file_ref)
                if self._is_variant_group(file_ref):
                    group = self.objects.get(file_ref, {})
                    for child in group.get("children", []) or []:
                        resolved = self.resolve_path(str(child))
                        if resolved:
                            result.append(resolved)
                else:
                    resolved = self.resolve_path(file_ref)
                    if resolved:
                        result.append(resolved)
        return result

    def targets(self) -> list[Target]:
        result: list[Target] = []
        for object_id, obj in self.objects.items():
            if obj.get("isa") != "PBXNativeTarget":
                continue
            settings = {}
            for name, config_id in self._configuration_ids(obj).items():
                config = self.objects.get(config_id, {})
                settings[name] = dict(config.get("buildSettings", {}))
            result.append(
                Target(
                    name=str(obj.get("name")),
                    identifier=object_id,
                    product_type=str(obj.get("productType", "")),
                    product_name=str(obj.get("productName", "")),
                    sources=self._phase_entries(obj, "PBXSourcesBuildPhase"),
                    resources=self._phase_entries(obj, "PBXResourcesBuildPhase"),
                    settings=settings,
                )
            )
        return sorted(result, key=lambda target: target.name)

    def target(self, name: str) -> Target:
        for target in self.targets():
            if target.name == name:
                return target
        raise KeyError(name)

    # -------------------------------------------------------------- build refs
    def remote_packages(self) -> list[dict]:
        packages = []
        for obj in self.objects.values():
            if obj.get("isa") != "XCRemoteSwiftPackageReference":
                continue
            requirement = obj.get("requirement", {})
            packages.append(
                {
                    "reference": obj.get("repositoryURL", ""),
                    "requirement": requirement,
                }
            )
        return packages

    def resolved_pins(self) -> list[dict]:
        resolved = self.path.parent / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        if not resolved.exists():
            return []
        import json

        data = json.loads(resolved.read_text(encoding="utf-8"))
        return data.get("pins", [])
