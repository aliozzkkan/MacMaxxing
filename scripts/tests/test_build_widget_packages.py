import importlib.util
import io
import json
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
import tempfile
import unittest

SPEC = importlib.util.spec_from_file_location(
    'build_widget_packages', Path(__file__).resolve().parents[1] / 'build_widget_packages.py'
)
builder = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(builder)


class BuildWidgetPackagesTests(unittest.TestCase):
    def make_root(self, directory, bundled=True, skip_locale=None):
        root = Path(directory)
        package = root / 'Catalog/packages/app.macmaxxing.demo'
        (package / 'views').mkdir(parents=True)
        (package / 'locales').mkdir()
        (root / 'Catalog/registry').mkdir(parents=True)
        self.write_registry(root, bundled)
        (package / 'manifest.json').write_text(json.dumps({'id': 'app.macmaxxing.demo', 'version': '2.0.0'}))
        (package / 'views/2x3.json').write_text(json.dumps({'text': {'value': '{{t.greeting}}'}}))
        for language in builder.LANGUAGES:
            if language != skip_locale:
                (package / f'locales/{language}.json').write_text(json.dumps({'greeting': f'Merhaba {language}'}))
        (package / 'script.js').write_text('widget.setState({});\n')
        return root

    def write_registry(self, root, bundled):
        entry = {'owner': 'aliozzkkan', 'official': True, 'bundled': bundled}
        (root / 'Catalog/registry/packages.json').write_text(json.dumps({'app.macmaxxing.demo': entry}))

    def run_main(self, *arguments):
        output = io.StringIO()
        with redirect_stdout(output), redirect_stderr(output):
            status = builder.main(list(arguments))
        return status, output.getvalue()

    def test_builds_sixteen_locales_into_the_right_folder(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self.make_root(directory, bundled=False)
            self.assertEqual(self.run_main('--root', str(root))[0], 0)
            data = json.loads((root / 'Resources/MigrationWidgets/app.macmaxxing.demo.mxwidget').read_text())
            self.assertEqual(data['manifest']['languages'], builder.LANGUAGES)
            self.assertEqual(set(data['locales']), set(builder.LANGUAGES))
            self.assertEqual(data['locales']['de'], {'greeting': 'Merhaba de'})
            self.assertEqual(data['script'], 'widget.setState({});\n')
            self.assertFalse((root / 'Resources/BundledWidgets').exists())

    def test_build_reads_locales_json_without_localizable_strings(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self.make_root(directory)
            self.assertFalse((root / 'Sources').exists(), 'no Localizable.strings exists in the fixture')
            self.assertEqual(self.run_main('--root', str(root))[0], 0)
            data = json.loads((root / 'Resources/BundledWidgets/app.macmaxxing.demo.mxwidget').read_text())
            self.assertEqual(data['locales']['ja'], {'greeting': 'Merhaba ja'})

    def test_check_fails_when_locale_missing_for_any_of_16_languages(self):
        for language in builder.LANGUAGES:
            with self.subTest(language=language), tempfile.TemporaryDirectory() as directory:
                root = self.make_root(directory, skip_locale=language)
                status, output = self.run_main('--root', str(root), '--check')
                self.assertEqual(status, 1)
                self.assertIn(f'{language}: locales/{language}.json is missing', output)

    def test_bundled_flag_comes_from_registry(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self.make_root(directory, bundled=True)
            self.assertEqual(self.run_main('--root', str(root))[0], 0)
            self.assertTrue((root / 'Resources/BundledWidgets/app.macmaxxing.demo.mxwidget').exists())
            self.write_registry(root, False)
            self.assertEqual(self.run_main('--root', str(root))[0], 0)
            self.assertTrue((root / 'Resources/MigrationWidgets/app.macmaxxing.demo.mxwidget').exists())
            self.assertFalse((root / 'Resources/BundledWidgets/app.macmaxxing.demo.mxwidget').exists())

    def test_locale_keys_must_match_across_languages(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self.make_root(directory)
            (root / 'Catalog/packages/app.macmaxxing.demo/locales/de.json').write_text(json.dumps({'other': 'x'}))
            status, output = self.run_main('--root', str(root))
            self.assertEqual(status, 1)
            self.assertIn('de locale keys differ from tr', output)

    def test_check_detects_stale_output(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self.make_root(directory)
            self.assertEqual(self.run_main('--root', str(root), '--check')[0], 1)
            self.assertEqual(self.run_main('--root', str(root))[0], 0)
            self.assertEqual(self.run_main('--root', str(root), '--check')[0], 0)
            (root / 'Catalog/packages/app.macmaxxing.demo/script.js').write_text('changed();\n')
            self.assertEqual(self.run_main('--root', str(root), '--check')[0], 1)

    def test_write_mode_keeps_hand_placed_packages_and_moves_flagged_ones(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self.make_root(directory)
            hand_placed = root / 'Resources/BundledWidgets/com.example.manual.mxwidget'
            hand_placed.parent.mkdir(parents=True)
            hand_placed.write_text('{}')
            self.assertEqual(self.run_main('--root', str(root))[0], 0)
            self.assertTrue(hand_placed.exists(), 'files the index does not list are never deleted')
            self.assertEqual(self.run_main('--root', str(root), '--check')[0], 0)
            # The package moves to the migration folder: its old bundled output goes away.
            self.write_registry(root, False)
            self.assertEqual(self.run_main('--root', str(root), '--check')[0], 1)
            self.assertEqual(self.run_main('--root', str(root))[0], 0)
            self.assertFalse((root / 'Resources/BundledWidgets/app.macmaxxing.demo.mxwidget').exists())
            self.assertTrue((root / 'Resources/MigrationWidgets/app.macmaxxing.demo.mxwidget').exists())
            self.assertTrue(hand_placed.exists())


if __name__ == '__main__':
    unittest.main()
