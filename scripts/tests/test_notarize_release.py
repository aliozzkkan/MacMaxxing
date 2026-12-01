import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class NotarizationTests(unittest.TestCase):
    def run_fixture(self, failures, status='Accepted', validation_failures=()):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            dmg = directory / 'test.dmg'
            dmg.write_bytes(b'fixture')
            xcrun = directory / 'xcrun'
            xcrun.write_text('''#!/usr/bin/env bash
if [[ "$1 $2" == "notarytool submit" ]]; then
  printf '{"id":"fixture","status":"%s"}\n' "$TEST_VERDICT"
elif [[ "$1 $2" == "stapler staple" ]]; then
  count=$(cat "$TEST_COUNT" 2>/dev/null || echo 0)
  count=$((count + 1)); echo "$count" > "$TEST_COUNT"
  read -r -a codes <<< "$TEST_CODES"
  exit "${codes[$((count - 1))]:-0}"
elif [[ "$1 $2" == "stapler validate" ]]; then
  count=$(cat "$TEST_VALIDATE_COUNT" 2>/dev/null || echo 0)
  count=$((count + 1)); echo "$count" > "$TEST_VALIDATE_COUNT"
  read -r -a codes <<< "$TEST_VALIDATE_CODES"
  code="${codes[$((count - 1))]:-0}"
  if [[ "$code" -eq 0 ]]; then touch "$TEST_VALIDATED"; fi
  exit "$code"
fi
''')
            xcrun.chmod(0o755)
            sleep = directory / 'sleep'
            sleep.write_text('#!/usr/bin/env bash\nexit 0\n')
            sleep.chmod(0o755)
            env = dict(os.environ, PATH=str(directory)+os.pathsep+os.environ['PATH'],
                       APPLE_ID='fixture', APPLE_TEAM_ID='fixture',
                       APPLE_APP_SPECIFIC_PASSWORD='fixture', TEST_VERDICT=status,
                       TEST_CODES=' '.join(map(str, failures)),
                       TEST_VALIDATE_CODES=' '.join(map(str, validation_failures)),
                       TEST_VALIDATE_COUNT=str(directory/'validate-count'),
                       TEST_COUNT=str(directory/'count'), TEST_VALIDATED=str(directory/'validated'))
            result = subprocess.run(['bash', str(ROOT/'scripts/notarize_release.sh'), str(dmg)],
                                    env=env, capture_output=True, text=True)
            count = directory/'count'
            return result.returncode, int(count.read_text()) if count.exists() else 0, (directory/'validated').exists()

    def test_transient_ticket_failures_retry_then_validate(self):
        self.assertEqual(self.run_fixture([68, 68, 0]), (0, 3, True))

    def test_persistent_connection_failure_is_not_accepted(self):
        self.assertEqual(self.run_fixture([68, 68, 68]), (68, 3, False))

    def test_other_stapler_errors_do_not_retry(self):
        self.assertEqual(self.run_fixture([65]), (65, 1, False))

    def test_transient_validation_failure_retries(self):
        self.assertEqual(self.run_fixture([0], validation_failures=[68, 68, 0]), (0, 1, True))

    def test_rejected_notarization_never_staples(self):
        self.assertEqual(self.run_fixture([], status='Invalid'), (1, 0, False))
