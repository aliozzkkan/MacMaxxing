"""Real AppKit lifecycle checks with unique disposable app identities.

Run explicitly on a logged-in macOS desktop; never targets the user's app.
"""
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import unittest
import uuid


@unittest.skipUnless(os.environ.get("MACMAXXING_RUN_RELAUNCH_UI_TESTS") == "1",
                     "requires an explicit logged-in macOS desktop test")
class RelaunchAppTests(unittest.TestCase):
    def test_exact_copy_and_cancelled_quit_preserve_running_application(self):
        identifier = "com.macmaxxing.lifecycle-test." + uuid.uuid4().hex
        with tempfile.TemporaryDirectory(prefix="lifecycle-test-") as temporary:
            root = Path(temporary)
            helper = root / "relaunch"
            subprocess.run(["xcrun", "swiftc", str(Path(__file__).resolve().parents[1]
                            / "relaunch_debug_app.swift"), "-o", str(helper)], check=True)
            marker = root / "cancel-quit"
            source = root / "Fixture.swift"
            source.write_text('''import AppKit
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let path = Bundle.main.object(forInfoDictionaryKey: "CancelMarker") as! String
        return FileManager.default.fileExists(atPath: path) ? .terminateCancel : .terminateNow
    }
}
let application = NSApplication.shared
let delegate = Delegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
''')
            executable = root / "Fixture"
            subprocess.run(["xcrun", "swiftc", str(source), "-o", str(executable)], check=True)
            apps = []
            for name, version in [("First", "1.0"), ("Second", "2.0")]:
                app = root / (name + ".app")
                contents = app / "Contents"
                (contents / "MacOS").mkdir(parents=True)
                shutil.copy2(executable, contents / "MacOS/Fixture")
                (contents / "Info.plist").write_bytes(plistlib.dumps({
                    "CFBundleIdentifier": identifier, "CFBundleExecutable": "Fixture",
                    "CFBundlePackageType": "APPL", "CFBundleName": name,
                    "CFBundleShortVersionString": version, "CFBundleVersion": version,
                    "CancelMarker": str(marker), "LSUIElement": True,
                }))
                subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True,
                               capture_output=True)
                apps.append(app)

            def invoke(mode, target, seconds=10):
                return subprocess.run([str(helper), mode, str(target), str(seconds)],
                                      capture_output=True, text=True, timeout=seconds + 5)

            try:
                first = invoke("start", apps[0])
                self.assertEqual(first.returncode, 0, first.stderr)
                self.assertIn(str(apps[0]), first.stdout)
                self.assertIn("1.0 (1.0)", first.stdout)
                pid = re.search(r"PID (\d+)", first.stdout).group(1)
                second = invoke("start", apps[1])
                self.assertNotEqual(second.returncode, 0)
                self.assertIn("Başka bir uygulama kopyası", second.stderr)
                marker.touch()
                cancelled = invoke("quit", identifier, seconds=1)
                self.assertNotEqual(cancelled.returncode, 0)
                self.assertEqual(subprocess.run(["kill", "-0", pid]).returncode, 0)
                marker.unlink()
                self.assertEqual(invoke("quit", identifier).returncode, 0)
                second = invoke("start", apps[1])
                self.assertEqual(second.returncode, 0, second.stderr)
                self.assertIn(str(apps[1]), second.stdout)
                self.assertIn("2.0 (2.0)", second.stdout)
            finally:
                marker.unlink(missing_ok=True)
                cleanup = invoke("quit", identifier)
                self.assertEqual(cleanup.returncode, 0, cleanup.stderr)


if __name__ == "__main__":
    unittest.main()
