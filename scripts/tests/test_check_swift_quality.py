import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import check_swift_quality as quality


def make_tree(files):
    root = Path(tempfile.mkdtemp())
    (root / "scripts").mkdir()
    for name, text in files.items():
        path = root / "Sources" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    return root


class SwiftQualityRatchetTests(unittest.TestCase):
    def testCountsAboveBaselineFail(self):
        root = make_tree({"A.swift": "final class A: @unchecked Sendable {}\n"})
        errors, _, _ = quality.check(root, {"counts": {"unchecked_sendable": 0}})
        self.assertEqual(len(errors), 1)

    def testCountsAtBaselinePass(self):
        root = make_tree({"A.swift": "let s = DispatchSemaphore(value: 0)\n"})
        errors, _, _ = quality.check(root, {"counts": {"dispatch_semaphore": 1}})
        self.assertEqual(errors, [])

    def testOversizedFileMayOnlyShrink(self):
        root = make_tree({"Big.swift": "x\n" * 900})
        baseline = {"line_limit": 800, "oversized_files": {"Sources/Big.swift": 900}}
        self.assertEqual(quality.check(root, baseline)[0], [])
        baseline["oversized_files"]["Sources/Big.swift"] = 850
        self.assertEqual(len(quality.check(root, baseline)[0]), 1)

    def testNewOversizedFileFails(self):
        root = make_tree({"New.swift": "x\n" * 801})
        self.assertEqual(len(quality.check(root, {"line_limit": 800})[0]), 1)

    def testUpdateRefusesToRaiseBaseline(self):
        root = make_tree({"A.swift": "nonisolated(unsafe) var x = 0\n"})
        (root / "scripts/quality_baseline.json").write_text(json.dumps({"counts": {"nonisolated_unsafe": 0}}))
        self.assertEqual(quality.main(["--root", str(root), "--update"]), 1)
        self.assertEqual(quality.main(["--root", str(root), "--update", "--allow-increase"]), 0)


if __name__ == "__main__":
    unittest.main()
