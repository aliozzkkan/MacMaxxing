import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DOC = (ROOT / 'docs' / 'WIDGET_SDK.md').read_text(encoding='utf-8')
CLI = (ROOT / 'Sources' / 'MacMaxxingWidgetCLI' / 'main.swift').read_text(encoding='utf-8')
RUNTIME = (ROOT / 'Sources' / 'MacMaxxingWidgetRuntime' / 'WidgetScriptRuntime.swift').read_text(encoding='utf-8')
WATCHDOG = (ROOT / 'Sources' / 'MacMaxxingWidgetRuntime' / 'WidgetMemoryWatchdog.swift').read_text(encoding='utf-8')


class SDKDocTests(unittest.TestCase):
    def test_sdk_doc_mentions_every_command_of_mxwidget(self):
        commands = re.findall(r'^\s+mxwidget (\w+) ', CLI, re.MULTILINE)
        self.assertGreaterEqual(len(commands), 6)
        for command in commands:
            self.assertIn(f'mxwidget {command}', DOC, command)

    def test_sdk_doc_limits_match_runtime_constants(self):
        call_ms = int(re.search(r'callMilliseconds: Int = (\d+)', RUNTIME).group(1))
        start_ms = int(re.search(r'startMilliseconds: Int = ([\d_]+)', RUNTIME).group(1).replace('_', ''))
        state = int(re.search(r'maximumStateBytes: Int = ([\d_]+)', RUNTIME).group(1).replace('_', ''))
        storage = int(re.search(r'maximumStorageBytes: Int = ([\d_]+)', RUNTIME).group(1).replace('_', ''))
        growth = int(re.search(r'growthLimitBytes: UInt64 = (\d+) \* 1_048_576', WATCHDOG).group(1))
        self.assertIn(f'{call_ms} ms', DOC)
        self.assertEqual(start_ms, 1000)
        self.assertIn('| Betik yüklenmesi (başlatma) | 1 s |', DOC)
        self.assertIn(f'{state // 1024} KiB', DOC)
        self.assertIn(f'{storage // 1048576} MiB', DOC)
        self.assertIn(f'{growth} MiB', DOC)


if __name__ == '__main__':
    unittest.main()
