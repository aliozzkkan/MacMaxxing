import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile

spec = importlib.util.spec_from_file_location("public_export", Path(__file__).resolve().parents[1] / "export_public_source.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class PublicExportTests(unittest.TestCase):
    def fixture(self, root):
        subprocess.run(["git", "init", "--quiet", str(root)], check=True)
        for name in ["Package.swift", "LICENSE", "README.md", "Sources/main.swift", ".qa/private.png",
                     "docs/qa/private.md", "scripts/release_env.local", "Resources/key.p12",
                     "scripts/release_local.sh", "docs/launch/notes.md"]:
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("fixture")
        subprocess.run(["git", "add", "."], cwd=root, check=True)

    def testTrackedPrivateFilesAndHistoryAreExcludedAndCurrentEditsIncluded(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "private"; root.mkdir(); self.fixture(root)
            (root / "Sources/main.swift").write_text("current uncommitted source")
            destination = Path(folder) / "public"
            manifest = module.export(root, destination)
            self.assertEqual((destination / "Sources/main.swift").read_text(), "current uncommitted source")
            self.assertFalse((destination / ".git").exists())
            self.assertFalse((destination / ".qa").exists())
            self.assertFalse((destination / "docs/qa").exists())
            self.assertFalse((destination / "Resources/key.p12").exists())
            self.assertFalse((destination / "scripts/release_env.local").exists())
            self.assertFalse((destination / "scripts/release_local.sh").exists(), "names the hosting account")
            self.assertFalse((destination / "docs/launch").exists())
            self.assertFalse(manifest["history_included"])
            self.assertNotIn("secrets.", (destination / ".github/workflows/ci.yml").read_text())
            with self.assertRaises(ValueError): module.export(root, destination)

    def testInternalProcessDocsAreNeverExported(self):
        for name in ["docs/superpowers/plans/plan.md", "docs/superpowers/specs/spec.md", "docs/launch/2026-10-06/kit.md",
                     "docs/qa/RELEASE_KABUL_2026-10-07.md", "docs/qa/PERFORMANS_DENETIMI_2026-09-21.md",
                     "docs/AUDIT_2026-09-11.md", "docs/gorsel-puanlama-2026-10-26.md"]:
            with self.subTest(name=name):
                self.assertFalse(module.publishable(name))

    def testContributorDocsAndGitHubMetadataAreExported(self):
        for name in ["CONTRIBUTING.md", "ARCHITECTURE.md", "CODE_OF_CONDUCT.md", "docs/TESTING.md",
                     "docs/ENGINEERING_STANDARDS.en.md", ".github/CODEOWNERS", ".github/dependabot.yml",
                     ".github/PULL_REQUEST_TEMPLATE.md", ".github/ISSUE_TEMPLATE/bug_report.md", ".swift-format"]:
            with self.subTest(name=name):
                self.assertTrue(module.publishable(name))
        self.assertFalse(module.publishable(".github/workflows/ci.yml"), "the public CI is generated")

    def testGeneratedPublicCIHasSplitJobs(self):
        import yaml
        jobs = yaml.safe_load(module.PUBLIC_CI)["jobs"]
        self.assertEqual(list(jobs), ["lint", "build", "test", "package"])

    def testProviderSecretsAreDetected(self):
        for sample in ["GOCSPX-" + "A" * 28, "AIza" + "B" * 35, "xoxb-" + "1" * 12, "sk_live_" + "C" * 24, "sk-ant-" + "D" * 24]:
            with self.subTest(prefix=sample[:6]):
                self.assertTrue(module.credential_types(sample.encode()))
        self.assertEqual(module.credential_types(b"fixture-not-a-real-secret"), [])

    def testCredentialAbortsBeforeCreatingPublicTree(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "private"; root.mkdir(); self.fixture(root)
            (root / "Sources/main.swift").write_text("ghp_" + "A" * 36)
            destination = Path(folder) / "public"
            with self.assertRaises(ValueError): module.export(root, destination)
            self.assertFalse(destination.exists())

    def testSymlinkNeverPullsExternalDataIntoExport(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "private"; root.mkdir(); self.fixture(root)
            (root / "Sources/main.swift").unlink()
            (root / "Sources/main.swift").symlink_to(Path(folder) / "outside")
            (Path(folder) / "outside").write_text("private external source")
            with self.assertRaises(ValueError): module.export(root, Path(folder) / "public")

    def testMissingLinkedGuideAbortsAndIncludedGuideRepairsExport(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "private"; root.mkdir(); self.fixture(root)
            (root / "README.md").write_text("[Vault guide](docs/SECURE_SHELF.md)")
            destination = Path(folder) / "public"
            with self.assertRaisesRegex(ValueError, "Missing exported README target"):
                module.export(root, destination)
            self.assertFalse(destination.exists())
            guide = root / "docs/SECURE_SHELF.md"; guide.write_text("Public guide")
            module.export(root, destination)
            self.assertEqual((destination / "docs/SECURE_SHELF.md").read_text(), "Public guide")

    def testBrokenSymlinkIsRejectedInsteadOfSilentlyOmitted(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "private"; root.mkdir(); self.fixture(root)
            path = root / "Sources/main.swift"; path.unlink()
            path.symlink_to(Path(folder) / "missing")
            with self.assertRaises(ValueError): module.export(root, Path(folder) / "public")

    def testLaunchArchiveCannotSmugglePrivateFilesOrTokens(self):
        for name, content in [(".qa/private.md", "private"),
                              ("Sources/credential.swift", "ghp_" + "A" * 36),
                              ("../outside.md", "private")]:
            with self.subTest(entry=name), tempfile.TemporaryDirectory() as folder:
                root = Path(folder) / "private"; root.mkdir(); self.fixture(root)
                # Archives are validated wherever they are exported (the old launch pack is not).
                path = root / "docs/releases/package.zip"; path.parent.mkdir(parents=True)
                with zipfile.ZipFile(path, "w") as archive: archive.writestr(name, content)
                destination = Path(folder) / "public"
                with self.assertRaises(ValueError): module.export(root, destination)
                self.assertFalse(destination.exists())
