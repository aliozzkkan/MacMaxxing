"""Check that compiler cleanup deletes only disposable project macro sources."""
import importlib.util
import os
import subprocess
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "cleanup_swift_generated_sources",
    Path(__file__).resolve().parents[1] / "cleanup_swift_generated_sources.py")
cleanup_module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cleanup_module)


class SwiftGeneratedSourcesCleanupTests(unittest.TestCase):
    def test_only_owned_macro_files_are_removed(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root) / "swift-generated-sources"
            folder.mkdir()
            owned = folder / "@__swiftmacro_13MacMaxxingApp4View_StatefMp_.swift"
            owned.write_text("generated source")
            unrelated = folder / "@__swiftmacro_8OtherApp4View_StatefMp_.swift"
            unrelated.write_text("other project")
            source = folder / "MacMaxxing.swift"
            source.write_text("real source")
            link = folder / "@__swiftmacro_13MacMaxxingApp4Link_StatefMp_.swift"
            link.symlink_to(source)
            directory = folder / "@__swiftmacro_13MacMaxxingApp4Folder_StatefMp_.swift"
            directory.mkdir()
            self.assertEqual(cleanup_module.cleanup(root), 1)
            self.assertFalse(owned.exists())
            self.assertEqual(unrelated.read_text(), "other project")
            self.assertEqual(source.read_text(), "real source")
            self.assertTrue(link.is_symlink())
            self.assertTrue(directory.is_dir())
            self.assertEqual(cleanup_module.cleanup(root), 0)

    def test_active_compilation_preserves_sources(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root) / "swift-generated-sources"
            folder.mkdir()
            owned = folder / "@__swiftmacro_13MacMaxxingApp4View_StatefMp_.swift"
            owned.write_text("still in use")
            with self.assertRaises(RuntimeError):
                cleanup_module.cleanup(root, active_compilation=True)
            self.assertTrue(owned.exists())

    def test_symlinked_folder_is_never_followed(self):
        with tempfile.TemporaryDirectory() as root:
            real = Path(root) / "real"
            real.mkdir()
            (Path(root) / "swift-generated-sources").symlink_to(real, target_is_directory=True)
            with self.assertRaises(RuntimeError):
                cleanup_module.cleanup(root)

    def test_real_swift_macro_output_is_cleaned_after_compilation(self):
        with tempfile.TemporaryDirectory() as root:
            source = Path(root) / "Probe.swift"
            source.write_text("import SwiftUI\nstruct Probe: View {\n"
                              "    @State private var value = false\n"
                              "    var body: some View { Text(value ? \"yes\" : \"no\") }\n}\n")
            env = dict(os.environ, TMPDIR=root)
            subprocess.run(["xcrun", "swiftc", "-c", "-g", "-module-name",
                            "MacMaxxingCleanupProbe", str(source), "-o", str(Path(root) / "Probe.o")], env=env, check=True,
                           capture_output=True, text=True, timeout=60)
            folder = Path(root) / "swift-generated-sources"
            generated = list(folder.glob("@__swiftmacro_*MacMaxxing*.swift"))
            if not generated:
                self.skipTest("This Swift toolchain does not emit temporary macro source files")
            subprocess.run(["python3", str(Path(__file__).resolve().parents[1]
                                          / "cleanup_swift_generated_sources.py")],
                           env=env, check=True, capture_output=True, text=True, timeout=15)
            self.assertEqual(list(folder.glob("@__swiftmacro_*MacMaxxing*.swift")), [])
            self.assertTrue(source.exists())

    def test_absent_generated_folder_is_harmless(self):
        with tempfile.TemporaryDirectory() as root:
            self.assertEqual(cleanup_module.cleanup(root), 0)


if __name__ == "__main__":
    unittest.main()
