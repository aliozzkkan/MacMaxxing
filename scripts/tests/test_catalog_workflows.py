from pathlib import Path
import unittest

try:
    import yaml
except ImportError:  # PyYAML is not guaranteed on every runner
    yaml = None

WORKFLOWS = Path(__file__).resolve().parents[2] / 'Catalog/.github/workflows'


def load(name):
    text = (WORKFLOWS / name).read_text(encoding='utf-8')
    data = yaml.safe_load(text)
    # YAML 1.1 reads the bare key `on` as True.
    triggers = data.get('on', data.get(True))
    return text, data, triggers


@unittest.skipIf(yaml is None, 'PyYAML is not installed')
@unittest.skipUnless(WORKFLOWS.is_dir(), 'the widget catalog is published from its own repository')
class CatalogWorkflowTests(unittest.TestCase):
    def test_all_three_workflows_load(self):
        for name in ('check.yml', 'automerge.yml', 'publish.yml'):
            with self.subTest(name=name):
                _, data, triggers = load(name)
                self.assertTrue(data['jobs'])
                self.assertTrue(triggers)

    def test_check_runs_on_pull_request_read_only_without_secrets(self):
        text, data, triggers = load('check.yml')
        self.assertEqual(set(triggers), {'pull_request'})
        self.assertEqual(data['permissions'], {'contents': 'read'})
        self.assertNotIn('secrets', text)
        self.assertEqual(data['jobs']['validate']['runs-on'], 'macos-26')
        self.assertIn('mxwidget validate', text)
        self.assertIn('--registry registry/packages.json', text)

    def test_automerge_never_checks_out_pull_request_code(self):
        text, data, triggers = load('automerge.yml')
        self.assertEqual(set(triggers), {'workflow_run'})
        self.assertNotIn('actions/checkout', text)
        self.assertEqual(data['permissions'], {'contents': 'write', 'pull-requests': 'write'})
        self.assertIn('gh pr merge', text)
        self.assertIn('--squash', text)

    def test_publish_triggers_only_on_push_to_main(self):
        text, data, triggers = load('publish.yml')
        self.assertEqual(triggers, {'push': {'branches': ['main']}})
        self.assertEqual(data['permissions'], {'contents': 'write'})
        self.assertIn('CATALOG_SIGNING_KEY', text)
        self.assertIn('mxwidget site', text)
        self.assertIn('mxwidget validate', text)
        self.assertLess(text.index('mxwidget validate'), text.index('mxwidget site'))
        self.assertLess(text.index('mxwidget validate'), text.index('CATALOG_SIGNING_KEY: $'))
        self.assertIn('mxwidget revocations', text)

    def test_signing_key_is_only_exposed_to_publish(self):
        for name in ('check.yml', 'automerge.yml'):
            with self.subTest(name=name):
                self.assertNotIn('CATALOG_SIGNING_KEY', load(name)[0])


if __name__ == '__main__':
    unittest.main()
