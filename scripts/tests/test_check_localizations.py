import importlib.util
from pathlib import Path
import tempfile
import unittest
import shutil
import plistlib

SPEC = importlib.util.spec_from_file_location(
    'check_localizations', Path(__file__).resolve().parents[1] / 'check_localizations.py'
)
checks = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(checks)


class LocalizationValidationTests(unittest.TestCase):
    def test_positional_reordering_preserves_contract(self):
        self.assertEqual(checks.signature('%1$@ %2$lld'), checks.signature('%2$lld %1$@'))
        self.assertNotEqual(checks.signature('%1$lld'), checks.signature('%1$@'))
        self.assertEqual(checks.signature('100%%'), {})

    def test_unsafe_formats_are_rejected(self):
        for value in ('%0$@', '%1$@ %lld', '%1$@ %1$lld', '%n', '%'):
            with self.subTest(value=value), self.assertRaises(ValueError):
                checks.signature(value)

    def test_static_percent_text_is_verbatim(self):
        self.assertEqual(checks.contracts({'percent': '%100 veya 50%'}), {'percent': {}})
        with self.assertRaises(ValueError):
            checks.contracts({'percent': '50%'}, formatted_keys={'percent'})

    def test_duplicate_strings_keys_are_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'Localizable.strings'
            path.write_text('/* "comment" */ "key" = "first"; "key" = "second";')
            with self.assertRaisesRegex(ValueError, 'duplicate'):
                checks.read_catalog(path)

    def test_plural_validation(self):
        rules = {'NSStringFormatSpecTypeKey': 'NSStringPluralRuleType',
                 'NSStringFormatValueTypeKey': 'lld', 'other': '%lld alan'}
        data = {'areas': {'NSStringLocalizedFormatKey': '%1$@ %2$#@count@', 'count': rules}}
        self.assertEqual(checks.contracts(data, plural=True), {'areas': {1: '@', 2: 'lld'}})
        rules['few'] = '%@ alan'
        with self.assertRaisesRegex(ValueError, 'incompatible'):
            checks.contracts(data, plural=True)
        del rules['few']
        rules['other'] = '%2$lld alan'
        with self.assertRaisesRegex(ValueError, 'incompatible'):
            checks.contracts(data, plural=True)
        del rules['other']
        with self.assertRaisesRegex(ValueError, 'other'):
            checks.contracts(data, plural=True)

    def test_duplicate_xml_keys_are_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'Localizable.stringsdict'
            path.write_text('<plist><dict><key>same</key><string>a</string>'
                            '<key>same</key><string>b</string></dict></plist>')
            with self.assertRaisesRegex(ValueError, 'duplicate'):
                checks.read_catalog(path)

    def test_missing_language_counterpart_warns_or_fails(self):
        root = Path(__file__).resolve().parents[2]
        with tempfile.TemporaryDirectory() as directory:
            fixture = Path(directory)
            core = fixture / 'Sources/MacMaxxingCore'
            shutil.copytree(root / 'Sources', fixture / 'Sources')
            shutil.copytree(root / 'Resources/Localizations', fixture / 'Resources/Localizations')
            shutil.copy(root / 'Resources/Info.plist', fixture / 'Resources/Info.plist')
            # Build fixture catalogs from its frozen source snapshot, so concurrent
            # development in the real workspace cannot make this test flaky.
            block, plurals, _ = checks.generated(fixture)
            source = core / 'Resources/tr.lproj'
            strings = source / 'Localizable.strings'
            strings.write_text(strings.read_text().split('/* BEGIN EXTRACTED MESSAGES */')[0].rstrip() + '\n\n' + block)
            plural_path = source / 'Localizable.stringsdict'
            rules = plistlib.loads(plural_path.read_bytes())
            rules = {key: value for key, value in rules.items() if key == 'template.areas'}
            rules.update(plurals)
            plural_path.write_bytes(plistlib.dumps(rules))
            # Use a synthetic locale absent from the copied app catalogs, even
            # when all supported languages already have real translations.
            shutil.copytree(source, core / 'Resources/zz.lproj')
            errors, warnings = checks.check(fixture)
            self.assertEqual(errors, [])
            self.assertTrue(any('missing language counterpart' in item for item in warnings))
            errors, warnings = checks.check(fixture, strict=True)
            self.assertTrue(any('missing language counterpart' in item for item in errors))
            self.assertEqual(warnings, [])


class SourceExtractionTests(unittest.TestCase):
    def keys(self, source):
        return [checks.message_key(literal) for literal in checks.localized_calls(source)]

    def test_nested_interpolation_keeps_values_out_of_keys(self):
        source = r'''L10n.tr("Durum: \(ready ? L10n.tr("Hazır") : title)")'''
        self.assertEqual(self.keys(source), [('Durum: %1$@', []), ('Hazır', [])])

    def test_dynamic_percent_and_counts_have_typed_contracts(self):
        source = r'''L10n.tr("%\(percent) · \(count: rows.count) dosya")'''
        key, counts = self.keys(source)[0]
        self.assertEqual(key, '%%%1$@ · %2$lld dosya')
        self.assertEqual(counts, [2])
        self.assertEqual(checks.signature(key), {1: '@', 2: 'lld'})

    def test_comments_and_noncall_literals_are_not_messages(self):
        source = r'''// L10n.tr("yorum")
            /* outer /* L10n.tr("yorum") */ comment */
            let text = "L10n.tr(\"metin\")"
            L10n.tr("Gerçek")'''
        self.assertEqual(self.keys(source), [('Gerçek', [])])

    def test_raw_escaped_and_multiline_literals_match_runtime(self):
        source = r'''L10n.tr("Satır\n\"alıntı\"")
            L10n.tr(#"Ham \n ve \#(value)"#)
            L10n.tr("""
                İlk satır
                İkinci satır
                """)'''
        self.assertEqual(self.keys(source), [
            ('Satır\n"alıntı"', []),
            (r'Ham \n ve %1$@', []),
            ('İlk satır\nİkinci satır', [])
        ])


if __name__ == '__main__':
    unittest.main()
