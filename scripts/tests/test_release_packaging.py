"""Run the real packaging script against isolated fixtures and signing failures."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "build_app.sh"


class ReleasePackagingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="MacMaxxing-packaging-test-")
        self.root = Path(self.temp.name)
        self.tools = self.root / "mock-tools"
        self.tools.mkdir()
        (self.root / "scripts").mkdir()
        shutil.copy2(SCRIPT, self.root / "scripts/build_app.sh")
        shutil.copy2(SCRIPT.parent / "cleanup_swift_generated_sources.py",
                     self.root / "scripts/cleanup_swift_generated_sources.py")
        for name in ["LICENSE", "THIRD_PARTY_NOTICES.md", "Resources/Info.plist",
                     "Resources/MacMaxxing.icns", "Resources/AIProviderIcons/SOURCES.md",
                     "docs/licenses/license.txt", "docs/OPENUSAGE_INTEGRATION.md",
                     "bin/MacMaxxing", "bin/Sparkle.framework/Sparkle",
                     "Resources/BundledWidgets/.gitkeep", "Resources/MigrationWidgets/.gitkeep"]:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("new package fixture")
        self.old = self.root / "dist/MacMaxxing.app"
        self.old.mkdir(parents=True)
        (self.old / "old-marker").write_text("last valid app")
        self._script(self.tools / "swift", 'if [[ "$*" == *--show-bin-path* ]]; then echo "$MOCK_ROOT/bin"; fi')
        self._script(self.tools / "ditto", '/bin/cp -R "${@: -2:1}" "${@: -1}"')
        self._script(self.tools / "codesign", '''
if [[ "$*" == *--verify* ]]; then
  app="${@: -1}"
  if [[ "$MOCK_FAIL" == prepared && "$app" == *".MacMaxxing-release-"* ]]; then exit 1; fi
  if [[ "$MOCK_FAIL" == final && "$app" == "$MOCK_ROOT/dist/MacMaxxing.app" ]]; then exit 1; fi
fi''')
        self._script(self.tools / "mv", '''
if [[ "$MOCK_FAIL" == move && "$1" == *".MacMaxxing-release-"*/MacMaxxing.app ]]; then exit 1; fi
exec /bin/mv "$@"''')
        self._script(self.tools / "xattr", ":")
        self._script(self.tools / "dot_clean", ":")
        self._script(self.root / "scripts/select_signing_identity.sh", 'echo "Developer ID Application: Test Fixture"')
        self._script(self.root / "scripts/sign_secure_shelf.sh", '[[ "$MOCK_FAIL" != profile ]]')
        self._script(self.root / "scripts/copy_localization_resources.sh", ":")
        self._script(self.root / "scripts/build_mediaremote_adapter.sh", '''
mkdir -p "$1/Resources/MediaRemoteAdapter"
echo fixture > "$1/Resources/MediaRemoteAdapter/MediaRemoteAdapterTestClient"''')
        self._script(self.root / "scripts/deduplicate_app_copies.sh", ":")
        self._script(self.root / "scripts/embed_network_guard.sh", ":")

    def tearDown(self):
        self.temp.cleanup()

    def _script(self, path, body):
        path.write_text("#!/bin/bash\nset -euo pipefail\n" + body + "\n")
        path.chmod(0o755)

    def _run(self, failure):
        env = dict(os.environ, PATH=str(self.tools) + ":/usr/bin:/bin:/usr/sbin:/sbin",
                   MOCK_ROOT=str(self.root), MOCK_FAIL=failure, TMPDIR=str(self.root))
        return subprocess.run(["bash", str(self.root / "scripts/build_app.sh")],
                              env=env, capture_output=True, text=True, timeout=20)

    def _assert_old_preserved(self):
        self.assertEqual((self.old / "old-marker").read_text(), "last valid app")
        self.assertEqual(list((self.root / "dist").glob(".MacMaxxing-release-*")), [])

    def test_missing_profile_keeps_previous_app(self):
        result = self._run("profile")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_old_preserved()

    def test_invalid_destination_copy_keeps_previous_app(self):
        result = self._run("prepared")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_old_preserved()

    def test_failed_move_restores_previous_app(self):
        result = self._run("move")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_old_preserved()

    def test_failed_final_verification_restores_previous_app(self):
        result = self._run("final")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_old_preserved()

    def test_success_installs_verified_new_app_and_cleans_staging(self):
        result = self._run("none")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse((self.old / "old-marker").exists())
        self.assertEqual((self.old / "Contents/MacOS/MacMaxxing").read_text(), "new package fixture")
        self.assertEqual(list((self.root / "dist").glob(".MacMaxxing-release-*")), [])


if __name__ == "__main__":
    unittest.main()


SCRIPTS = Path(__file__).resolve().parents[1]


class NotarizeAndRuntimeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="MacMaxxing-notary-test-")
        self.root = Path(self.temp.name)
        self.tools = self.root / "tools"
        self.tools.mkdir()
        self.log = self.root / "calls.log"

    def tearDown(self):
        self.temp.cleanup()

    def _tool(self, name, body):
        path = self.tools / name
        path.write_text("#!/bin/bash\n" + body + "\n")
        path.chmod(0o755)

    def _notarize(self, extra_env):
        self._tool("xcrun", '''echo "$*" >> "$LOG"
if [[ "$1 $2" == "notarytool submit" ]]; then echo '{"status":"Accepted","id":"x"}'; fi''')
        dmg = self.root / "a.dmg"
        dmg.write_text("dmg")
        env = {"PATH": f"{self.tools}:/usr/bin:/bin", "LOG": str(self.log)}
        env.update(extra_env)
        return subprocess.run(["bash", str(SCRIPTS / "notarize_release.sh"), str(dmg)],
                              env=env, capture_output=True, text=True, timeout=20)

    def test_keychain_profile_preferred_and_password_not_in_argv(self):
        result = self._notarize({"NOTARY_KEYCHAIN_PROFILE": "prof", "APPLE_ID": "a@b.c",
                                 "APPLE_TEAM_ID": "T", "APPLE_APP_SPECIFIC_PASSWORD": "s3cret"})
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.log.read_text()
        self.assertIn("--keychain-profile prof", calls)
        self.assertNotIn("s3cret", calls)
        self.assertNotIn("--password", calls)

    def test_password_fallback_warns(self):
        result = self._notarize({"APPLE_ID": "a@b.c", "APPLE_TEAM_ID": "T",
                                 "APPLE_APP_SPECIFIC_PASSWORD": "s3cret"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Warning", result.stderr)
        self.assertNotIn("s3cret", result.stdout + result.stderr)

    def test_missing_credentials_fail(self):
        result = self._notarize({})
        self.assertNotEqual(result.returncode, 0)

    def _runtime(self, authority, flags, require=""):
        self._tool("codesign", f'''echo "Authority={authority}" >&2
echo "CodeDirectory v=20500 flags={flags}" >&2''')
        app = self.root / "MacMaxxing.app"
        (app / "Contents/MacOS").mkdir(parents=True, exist_ok=True)
        (app / "Contents/MacOS/MacMaxxing").write_text("x")
        env = {"PATH": f"{self.tools}:/usr/bin:/bin", "REQUIRE_HARDENED_RUNTIME": require}
        return subprocess.run(["bash", str(SCRIPTS / "check_hardened_runtime.sh"), str(app)],
                              env=env, capture_output=True, text=True, timeout=20)

    def test_developer_id_without_runtime_fails(self):
        r = self._runtime("Developer ID Application: T (X)", "0x0(none)")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("Hardened runtime missing", r.stderr)

    def test_developer_id_with_runtime_passes(self):
        r = self._runtime("Developer ID Application: T (X)", "0x10000(runtime)")
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_adhoc_skipped_unless_required(self):
        self.assertEqual(self._runtime("-", "0x2(adhoc)").returncode, 0)
        self.assertNotEqual(self._runtime("-", "0x2(adhoc)", "1").returncode, 0)
