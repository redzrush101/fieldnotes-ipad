#!/usr/bin/env python3
"""Wire Swift sources under App/ and Tests/ into the Fieldnotes Xcode project.

The project lists every file explicitly, so each new file needs a file
reference, a build file, a group child, and a Sources build phase entry. This
script is append-only and idempotent: it never rewrites an existing object, it
only appends new objects and new children to existing lists. New object IDs are
derived from the file path, so a second run is a no-op.

  * App/**/*.swift  -> Fieldnotes app target
  * Tests/**/*.swift -> FieldnotesTests unit-test target

Run from the repository root:  python3 scripts/add-sources.py
Check without writing:        python3 scripts/add-sources.py --check
"""

from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT = ROOT / "Fieldnotes.xcodeproj" / "project.pbxproj"
APP_TARGET_SOURCES = "A90000000000000000000001"
TEST_TARGET_SOURCES = "A90000000000000000000002"
MAIN_GROUP = "A70000000000000000000001"
SOURCES_EXTENSIONS = {".swift", ".m", ".mm", ".c", ".metal"}
BUNDLE_SUFFIXES = {".xcassets", ".mlmodelc", ".bundle", ".framework", ".app"}

ID_RE = re.compile(r"\b[A-F0-9]{24,25}\b")
GROUP_RE = re.compile(
    r"^\t\t(?P<id>[A-F0-9]{24,25})(?: /\* (?P<comment>.*?) \*/)? = \{isa = PBXGroup; "
    r"children = \((?P<children>.*?)\); (?:name = (?P<name>.*?); )?"
    r"(?:path = (?P<path>.*?); )?sourceTree = \"<group>\"; \};$",
    re.MULTILINE,
)
PHASE_RE = re.compile(
    r"^\t\t(?P<id>[A-F0-9]{24,25}) /\* (?:Sources|Resources) \*/ = \{isa = "
    r"(?P<isa>PBXSourcesBuildPhase|PBXResourcesBuildPhase); ",
    re.MULTILINE,
)


def stable_id(seed: str) -> str:
    return hashlib.sha256(seed.encode()).hexdigest().upper()[:24]


def insert_before(text: str, marker: str, line: str) -> str:
    index = text.index(marker)
    return text[:index] + line + "\n" + text[index:]


def append_to_list(text: str, object_id: str, key: str, entry: str) -> str:
    """Append `entry` to the `key = (...)`` list of the object with `object_id`."""
    line_start = text.index(f"\t\t{object_id}")
    line_end = text.index("\n", line_start)
    line = text[line_start:line_end]
    pattern = re.compile(rf"({re.escape(key)} = \()(.*?)(\);)", re.DOTALL)
    match = pattern.search(line)
    if match is None:
        raise SystemExit(f"no {key} list on {object_id}")
    updated = line[: match.start()] + match.group(1) + match.group(2) + entry + match.group(3) + line[match.end():]
    return text[:line_start] + updated + text[line_end:]


def collect_files() -> list[Path]:
    files: list[Path] = []
    for directory in (ROOT / "App", ROOT / "Tests"):
        if not directory.exists():
            continue
        for path in sorted(directory.rglob("*")):
            if not path.is_file() or path.suffix not in SOURCES_EXTENSIONS:
                continue
            if any(part.endswith(tuple(BUNDLE_SUFFIXES)) for part in path.relative_to(ROOT).parts[:-1]):
                continue
            if any(part.startswith(".") for part in path.relative_to(ROOT).parts):
                continue
            files.append(path)
    return files


class Integrator:
    def __init__(self, text: str):
        self.text = text
        self.group_paths: dict[str, str] = {}
        self.group_ids: dict[str, str] = {}
        self.group_files: dict[str, set[str]] = {}
        self._index_groups()

    def _index_groups(self) -> None:
        groups = {}
        refs = {}
        for match in re.finditer(
            r"^\t\t(?P<id>[A-F0-9]{24,25}) /\* .*? \*/ = \{isa = PBXFileReference; "
            r".*?path = (?P<path>[^;]+); sourceTree = \"<group>\"; \};$",
            self.text,
            re.MULTILINE,
        ):
            refs[match.group("id")] = match.group("path")
        for match in GROUP_RE.finditer(self.text):
            group = match.groupdict()
            groups[group["id"]] = {
                "path": group["path"],
                "children": [c.strip() for c in group["children"].split(",") if c.strip()],
            }
        parent_of = {}
        for group_id, group in groups.items():
            for child in group["children"]:
                child_id = child.split(" ")[0]
                parent_of[child_id] = group_id
        for group_id, group in groups.items():
            parts = []
            current = group_id
            while current is not None:
                path = groups[current]["path"]
                if path:
                    parts.append(path)
                current = parent_of.get(current)
            if parts:
                key = "/".join(reversed(parts))
                self.group_paths[key] = group_id
                self.group_ids[group_id] = key
                self.group_files[key] = {
                    refs[child.split(" ")[0]]
                    for child in group["children"]
                    if child.split(" ")[0] in refs
                }

    def ensure_group(self, directory: Path) -> str:
        relative = directory.relative_to(ROOT)
        parts = relative.parts
        parent = MAIN_GROUP
        for index in range(1, len(parts) + 1):
            key = "/".join(parts[:index])
            if key in self.group_paths:
                parent = self.group_paths[key]
                continue
            group_id = stable_id(f"group:{key}")
            if group_id not in self.text:
                name = parts[index - 1]
                line = (
                    f"\t\t{group_id} /* {name} */ = {{isa = PBXGroup; children = (); "
                    f"path = {name}; sourceTree = \"<group>\"; }};"
                )
                self.text = insert_before(self.text, "/* End PBXGroup section */", line)
            self.text = append_to_list(
                self.text, parent, "children", f"{group_id} /* {parts[index - 1]} */, "
            )
            self.group_paths[key] = group_id
            parent = group_id
        return parent

    def add(self, path: Path) -> None:
        relative = path.relative_to(ROOT)
        name = path.name
        key = "/".join(relative.parent.parts)
        group_id = self.ensure_group(path.parent)
        if name in self.group_files.get(key, set()):
            return
        ref_id = stable_id(f"file:{relative}")
        build_id = stable_id(f"build:{relative}")

        self.text = insert_before(
            self.text,
            "/* End PBXFileReference section */",
            f"\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; "
            f"lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = \"<group>\"; }};",
        )
        self.text = insert_before(
            self.text,
            "/* End PBXBuildFile section */",
            f"\t\t{build_id} /* {name} in Sources */ = {{isa = PBXBuildFile; "
            f"fileRef = {ref_id} /* {name} */; }};",
        )
        self.text = append_to_list(self.text, group_id, "children", f"{ref_id} /* {name} */, ")
        self.group_files.setdefault(key, set()).add(name)
        phase = APP_TARGET_SOURCES if relative.parts[0] == "App" else TEST_TARGET_SOURCES
        self.text = append_to_list(
            self.text, phase, "files", f"{build_id} /* {name} in Sources */, "
        )


def main() -> int:
    check = "--check" in sys.argv[1:]
    original = PROJECT.read_text()
    integrator = Integrator(original)
    for path in collect_files():
        integrator.add(path)
    if check:
        if integrator.text != original:
            print("project.pbxproj is out of date; run scripts/add-sources.py", file=sys.stderr)
            return 1
        print("project.pbxproj is up to date")
        return 0
    if integrator.text != original:
        PROJECT.write_text(integrator.text)
        print(f"updated {PROJECT.relative_to(ROOT)}")
    else:
        print("nothing to do")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
