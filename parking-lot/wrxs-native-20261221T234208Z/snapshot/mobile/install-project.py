#!/usr/bin/env python3
"""Install the tested iOS project at the user's template location, preserving a full backup."""
from pathlib import Path
import argparse
import datetime
import hashlib
import shutil

parser = argparse.ArgumentParser()
parser.add_argument("destination", type=Path)
args = parser.parse_args()
source = Path(__file__).resolve().parent / "ios"
target = args.destination.resolve()

# Refuse to replace a template that changed since it was reviewed.
expected = {
    "WRXS.xcodeproj/project.xcproj": "80fcad07dc9e883b4a84a4029c32ab86374f8a2808cba55b55f3f6148dcbc9da",
    "WRXS/MyApp.swift": "87635f5c975c5fd8fae9f775c68241b4e87a755b28cdb2abf31c54c7c0de928d",
    "WRXS/ContentView.swift": "5f222ae025343b2b9d8c46a88cca9e33cd872c03c6d116ba9db4147baf3e138e",
}
for name, digest in expected.items():
    file = target / name
    if not file.is_file() or hashlib.sha256(file.read_bytes()).hexdigest() != digest:
        raise SystemExit(f"Template changed; inspect {file} before installing. Nothing replaced.")

stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
backup = target.with_name(target.name + "-template-backup-" + stamp)
staged = target.with_name(target.name + "-incoming-" + stamp)
shutil.copytree(source, staged, ignore=shutil.ignore_patterns(".build", ".swiftpm", "xcuserdata", "DerivedData", "build", ".DS_Store"))
if not (staged / "WRXS.xcodeproj/project.pbxproj").is_file():
    raise SystemExit("Generated project missing; original left untouched.")
target.rename(backup)
try:
    staged.rename(target)
except BaseException:
    backup.rename(target)
    raise
print(f"Installed: {target / 'WRXS.xcodeproj'}")
print(f"Original template backup: {backup}")
