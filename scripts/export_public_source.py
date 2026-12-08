#!/usr/bin/env python3
"""Export the current working sources without private Git history or local QA."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
from urllib.parse import unquote
import zipfile

ROOT = Path(__file__).resolve().parents[1]
ROOT_FILES = {"AGENTS.md", "Package.swift", "Package.resolved", ".gitignore", "README.md",
              "LICENSE", "THIRD_PARTY_NOTICES.md", "PRIVACY.md", "SECURITY.md", "CONTRIBUTING.md", "ROADMAP.md",
              "ARCHITECTURE.md", "CODE_OF_CONDUCT.md", ".swift-format", ".shellcheckrc"}
SOURCE_DIRS = {"Sources", "Tests", "Resources", "Vendor", "Mobile", "scripts", "Catalog"}
DOC_FILES = {"WIDGET_SDK.md", "PRODUCT_RULES.md", "ENGINEERING_STANDARDS.md",
             "OPENUSAGE_INTEGRATION.md", "LICENSE_GUIDE.md", "QA_CHECKLIST.md",
             "RELEASE_NOTES_TEMPLATE.md", "PUBLIC_RELEASE_CHECKLIST.md", "RELEASE_ACCEPTANCE.md"}
DOC_FILES |= {"SECURE_SHELF.md", "PRODUCTIVITY_TOOLS.md", "LOCALIZATION.md", "WIDGET_DESIGN_STANDARD.md",
              "WIDGET_SOURCES.md", "OZELLIK_TANITIM_NOTLARI.md", "NETWORK_GUARD.md",
              "ENGINEERING_STANDARDS.en.md", "TESTING.md"}
DOC_DIRS = {"licenses", "readme", "releases"}
# Internal process material: never exported, even if an allow-list entry above would match.
PRIVATE_DOC_DIRS = {"superpowers", "launch", "qa", "website"}
DATED_AUDIT_REPORT = re.compile(r"_20\d\d-\d\d(?:-\d\d)?\.md$")
GITHUB_FILES = {"PULL_REQUEST_TEMPLATE.md", "CODEOWNERS", "dependabot.yml"}

SELECT_XCODE = """      # Developed with Xcode 27; prefer it, otherwise use the newest Xcode 26 on the runner.
      - name: Select Xcode
        run: |
          xcode="$(ls -d /Applications/Xcode_27*.app 2>/dev/null | sort -V | tail -1)"
          [ -n "$xcode" ] || xcode="$(ls -d /Applications/Xcode_26*.app 2>/dev/null | sort -V | tail -1)"
          if [ -z "$xcode" ]; then echo "No Xcode 26 or 27 on this runner" >&2; ls -d /Applications/Xcode*.app >&2; exit 1; fi
          echo "DEVELOPER_DIR=$xcode/Contents/Developer" >> "$GITHUB_ENV"
          "$xcode/Contents/Developer/usr/bin/xcodebuild" -version
      - name: Cache SwiftPM and build products
        uses: actions/cache@v6
        with:
          path: |
            .build
            ~/Library/Caches/org.swift.swiftpm
          key: swiftpm-${{ runner.os }}-${{ hashFiles('Package.resolved') }}-${{ github.sha }}
          restore-keys: |
            swiftpm-${{ runner.os }}-${{ hashFiles('Package.resolved') }}-
"""

CHECKOUT = """      - uses: actions/checkout@v7
        with:
          persist-credentials: false
"""

# The public repo gets only source CI. Signing credentials and trusted
# distribution remain in the private release repository.
PUBLIC_CI = (
    """name: Source CI
on: [push, pull_request, workflow_dispatch]
permissions:
  contents: read
concurrency:
  group: ci-${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
jobs:
  lint:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
""" + CHECKOUT + """      # ShellCheck does not understand zsh, so the zsh catalog helpers are skipped.
      - run: |
          mapfile -t scripts < <(grep -L '^#!/bin/zsh' scripts/*.sh)
          shellcheck --severity=warning "${scripts[@]}"
      - run: python3 scripts/check_swift_quality.py
  build:
    runs-on: macos-26
    timeout-minutes: 60
    steps:
""" + CHECKOUT + SELECT_XCODE + """      - run: swift build --build-tests
      - run: |
          for target in MacMaxxingCore MacMaxxingWidgetFoundation MacMaxxingWidgetRuntime; do
            swift build -Xswiftc -warnings-as-errors --target "$target"
          done
  test:
    needs: build
    runs-on: macos-26
    timeout-minutes: 60
    steps:
""" + CHECKOUT + SELECT_XCODE + """      # These helpers call macOS tools (plutil, xcrun), so they run here rather than on Linux.
      - name: Python helper tests and localization catalogs
        run: |
          python3 -m pip install --user --break-system-packages pyyaml
          python3 -m unittest discover -s scripts/tests
          python3 scripts/extract_localizations.py --check
          python3 scripts/check_localization_coverage.py
          python3 scripts/check_localizations.py --strict
      - run: swift test
  package:
    needs: test
    runs-on: macos-26
    timeout-minutes: 60
    steps:
""" + CHECKOUT + SELECT_XCODE + """      - run: ./scripts/release_check.sh
        env:
          MACMAXXING_SKIP_SWIFT_TESTS: "1"
"""
)

def publishable(name):
    p = Path(name)
    if any(part in {".git", ".qa", ".local", ".build", "dist", "__pycache__", "xcuserdata"}
           for part in p.parts):
        return False
    if p.name == ".DS_Store" or p.name.startswith("._"):
        return False
    if p.name.startswith(".env") or p.suffix.lower() in {".p12", ".p8", ".pfx", ".keychain-db",
                                                          ".mobileprovision", ".provisionprofile", ".pyc"}:
        return False
    if len(p.parts) == 1:
        return name in ROOT_FILES
    if p.parts[0] in SOURCE_DIRS:
        # release_local.sh names the hosting account and server; it stays private.
        return p.name not in {"release_env.local", "release_local.sh"}
    if p.parts[0] == "docs":
        if len(p.parts) > 1 and p.parts[1] in PRIVATE_DOC_DIRS:
            return False
        if DATED_AUDIT_REPORT.search(p.name) and p.name not in DOC_FILES:
            return False
        return (len(p.parts) == 2 and p.name in DOC_FILES) or p.parts[1] in DOC_DIRS
    if p.parts[0] == ".github":
        return (len(p.parts) > 1 and p.parts[1] == "ISSUE_TEMPLATE") or (len(p.parts) == 2 and p.name in GITHUB_FILES)
    return False

def validate_readme_links(root, names):
    """The exported entry pages must not direct readers to omitted guides."""
    available = set(names)
    for name in sorted(available):
        if name != "README.md" and not (name.startswith("docs/readme/") and name.endswith(".md")):
            continue
        for link in re.findall(r"\]\(([^)]+)\)", (root / name).read_text()):
            if ":" in link or link.startswith("#"):
                continue
            path = unquote(link.split("#", 1)[0].strip("<>"))
            target = (root / name).parent.joinpath(path).resolve()
            if not target.is_relative_to(root) or target.relative_to(root).as_posix() not in available:
                raise ValueError("Missing exported README target: " + name + " -> " + path)

def credential_types(data):
    if b"\x00" in data:
        return []
    text = data.decode("utf-8", errors="replace")
    # Avoid echoing matched credentials, including into CI logs.
    patterns = {
        "private-key": r"-----BEGIN " + r"(?:RSA |EC |OPENSSH )?PRIVATE KEY-----",
        "github-token": r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}\b",
        "github-pat": r"\bgithub_pat_[A-Za-z0-9_]{50,}\b",
        "aws-key": r"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b",
        "api-key": r"\bsk-(?:proj-)?[A-Za-z0-9_-]{40,}\b",
        "google-oauth-secret": r"\bGOCSPX-[A-Za-z0-9_-]{20,}",
        "google-api-key": r"\bAIza[0-9A-Za-z_-]{35}\b",
        "slack-token": r"\bxox[abposr]-[A-Za-z0-9-]{10,}",
        "stripe-key": r"\b(?:sk|rk)_live_[A-Za-z0-9]{20,}\b",
        "anthropic-key": r"\bsk-ant-[A-Za-z0-9_-]{20,}",
    }
    return [kind for kind, pattern in patterns.items() if re.search(pattern, text)]

def validate_archive(data, name):
    """Do not let a launch ZIP bypass the same file/credential exclusions."""
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        entries = archive.infolist()
        if len(entries) > 2_000 or sum(entry.file_size for entry in entries) > 128 * 1_024 * 1_024:
            raise ValueError("Archive exceeds review budget: " + name)
        for entry in entries:
            if entry.is_dir():
                continue
            path = Path(entry.filename)
            if path.is_absolute() or ".." in path.parts or path.suffix.lower() == ".zip":
                raise ValueError("Unsupported archive entry: " + name + " -> " + entry.filename)
            if entry.filename != "PAKETI_AC.txt" and not publishable(entry.filename):
                raise ValueError("Private archive entry: " + name + " -> " + entry.filename)
            if credential_types(archive.read(entry)):
                raise ValueError("Credential-shaped archive content requires review: " + name + " -> " + entry.filename)

def export(root, destination):
    root, destination = root.resolve(), destination.resolve()
    if destination.exists():
        raise ValueError("Destination already exists; choose a new directory.")
    names = subprocess.check_output(["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"],
                                    cwd=root).decode().split("\0")
    planned = []
    for name in sorted(set(filter(None, names))):
        source = root / name
        if not publishable(name):
            continue
        if source.is_symlink() or not source.resolve().is_relative_to(root):
            raise ValueError("Unsupported source type: " + name)
        if not source.exists():
            continue
        if not source.is_file():
            raise ValueError("Unsupported source type: " + name)
        data = source.read_bytes()
        if source.suffix.lower() == ".zip":
            validate_archive(data, name)
        matches = credential_types(data)
        if matches:
            raise ValueError("Credential-shaped content requires review: " + name + " (" + ", ".join(matches) + ")")
        planned.append((name, source, hashlib.sha256(data).hexdigest()))
    if not {"Package.swift", "LICENSE", "README.md"}.issubset({name for name, _, _ in planned}):
        raise ValueError("Required source files are missing.")
    validate_readme_links(root, [name for name, _, _ in planned])
    destination.mkdir(parents=True)
    for name, source, _ in planned:
        target = destination / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
    # The public repo gets only source CI. Signing credentials and trusted
    # distribution remain in the private release repository.
    workflows = destination / ".github/workflows"
    workflows.mkdir(parents=True, exist_ok=True)
    (workflows / "ci.yml").write_text(PUBLIC_CI)
    manifest = {"format": 1, "history_included": False,
                "files": {p.relative_to(destination).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
                          for p in sorted(destination.rglob("*")) if p.is_file()}}
    # Keep the manifest outside the exported source, so every exported file is hashed.
    destination.with_name(destination.name + "-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return manifest

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    manifest = export(ROOT, args.destination)
    print(f"Exported {len(manifest['files'])} files without Git history. Review images separately.")

if __name__ == "__main__":
    main()
