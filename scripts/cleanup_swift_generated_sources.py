#!/usr/bin/env python3
"""Remove only MacMaxxing macro expansions from the compiler's temporary folder."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


OWNED_MACRO = re.compile(r"^@__swiftmacro_\d+MacMaxxing[A-Za-z0-9_$]*\.swift$")
COMPILERS = {"swift-frontend", "swiftc", "swift-build", "swift-test"}


def compilation_is_active():
    result = subprocess.run(["/bin/ps", "-axo", "comm="], check=True,
                            capture_output=True, text=True)
    return any(Path(line.strip()).name in COMPILERS for line in result.stdout.splitlines())


def cleanup(temporary_root, active_compilation=False):
    if active_compilation:
        raise RuntimeError("Swift derleme/test işlemi sürüyor; geçici kaynaklar henüz temizlenmedi.")
    folder = Path(temporary_root) / "swift-generated-sources"
    if folder.is_symlink():
        raise RuntimeError("Geçici kaynak klasörü sembolik bağlantı; temizleme durduruldu.")
    if not folder.exists():
        return 0
    removed = 0
    for entry in folder.iterdir():
        # Never remove other projects' sources, directories or symbolic links.
        if OWNED_MACRO.fullmatch(entry.name) and not entry.is_symlink() and entry.is_file():
            entry.unlink()
            removed += 1
    return removed


def main():
    try:
        removed = cleanup(os.environ.get("TMPDIR") or tempfile.gettempdir(), compilation_is_active())
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"Swift geçici kaynak temizliği tamamlanamadı: {error}", file=sys.stderr)
        return 1
    if removed:
        print(f"MacMaxxing geçici Swift dosyaları temizlendi: {removed}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
