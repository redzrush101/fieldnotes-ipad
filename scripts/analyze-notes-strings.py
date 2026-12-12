#!/usr/bin/env python3
"""Filter strings output into labeled, reviewable raw metadata candidates."""
import re
import sys

PATTERNS = (
    ("xpc", re.compile(r"xpc|NSXPC|remote.?object|mach.?service|connection.?service", re.I)),
    ("objc-swift-metadata", re.compile(r"(__objc|_OBJC_|\.objc_|swift|\.swift|metadata|protocol|class_ro)", re.I)),
    ("handwriting-notes", re.compile(r"handwrit|pencilkit|pencil.?kit|ink.?stroke|scribble|notesapp|com\.apple\.notes", re.I)),
    ("entitlement-or-privacy", re.compile(r"entitlement|application-identifier|keychain-access-groups|privacy|usage-description", re.I)),
)


def main():
    seen = set()
    for raw in sys.stdin:
        value = raw.rstrip("\r\n")
        if not value or value in seen:
            continue
        seen.add(value)
        tags = [label for label, pattern in PATTERNS if pattern.search(value)]
        if tags:
            print(f"[{','.join(tags)}] {value}")


if __name__ == "__main__":
    main()
