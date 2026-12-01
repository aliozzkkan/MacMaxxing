#!/usr/bin/env python3
"""Build official widget packages (.mxwidget) from Catalog/packages/.

Each package lives in Catalog/packages/<id>/:
  manifest.json         the v2 manifest (`languages` is filled in here)
  views/<name>.json     one Component Kit recipe per size, plus detail.json / settings.json
  script.js             the package script (optional)
  locales/<lang>.json   locale key -> text, one file for each of the 16 app languages
  release-notes.json    release notes by language (used by the catalog site builder)

Catalog/registry/packages.json lists every package: {"<id>": {"owner", "official", "bundled"}}.
Bundled packages go to Resources/BundledWidgets/, the others to Resources/MigrationWidgets/.
A package is self-contained: it never reads the app's Localizable.strings. A locale file that
is missing or empty for any of the 16 languages is an error.

--check writes nothing and fails when any output differs from what would be written.
--materialize-locales is the one-off migration from the old strings.json layout: it writes
locales/<lang>.json from strings.json + Localizable.strings, adds release-notes.json and
deletes strings.json.
"""
import argparse
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
LANGUAGES = ['tr', 'en', 'ar', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'pl', 'pt-BR', 'ru', 'uk', 'zh-Hans', 'zh-Hant']
PACKAGES = 'Catalog/packages'
REGISTRY = 'Catalog/registry/packages.json'
OUTPUTS = {True: 'Resources/BundledWidgets', False: 'Resources/MigrationWidgets'}


class BuildError(Exception):
    pass


def read_json(path):
    try:
        return json.loads(path.read_text(encoding='utf-8'))
    except (OSError, json.JSONDecodeError) as error:
        raise BuildError(f'{path}: {error}') from error


def read_catalog(path):
    result = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(path)], text=True, capture_output=True)
    if result.returncode:
        raise BuildError(f'{path}: {(result.stderr or result.stdout).strip()}')
    return json.loads(result.stdout)


def load_catalogs(root):
    resources = root / 'Sources/MacMaxxingCore/Resources'
    return {language: read_catalog(resources / f'{language}.lproj/Localizable.strings') for language in LANGUAGES}


def build_envelope(directory):
    manifest = read_json(directory / 'manifest.json')
    if manifest.get('id') != directory.name:
        raise BuildError(f'{directory}: manifest id {manifest.get("id")!r} differs from the folder name')
    manifest['languages'] = list(LANGUAGES)

    views = {}
    for path in sorted((directory / 'views').glob('*.json')):
        views[path.stem] = read_json(path)
    if not views:
        raise BuildError(f'{directory}: no views')

    locales = {}
    problems = []
    for language in LANGUAGES:
        path = directory / 'locales' / f'{language}.json'
        if not path.is_file():
            problems.append(f'{language}: locales/{language}.json is missing')
            continue
        locale = read_json(path)
        if not isinstance(locale, dict) or not locale:
            problems.append(f'{language}: locales/{language}.json must be a non-empty object')
            continue
        for key, value in locale.items():
            if not isinstance(value, str) or not value.strip():
                problems.append(f'{language}: {key!r} has no text')
        locales[language] = locale
    if problems:
        raise BuildError(f'{directory.name}: incomplete locales:\n  ' + '\n  '.join(problems))
    keys = set(locales['tr'])
    for language, locale in locales.items():
        if set(locale) != keys:
            raise BuildError(f'{directory.name}: {language} locale keys differ from tr')

    envelope = {'manifest': manifest, 'views': views, 'locales': locales}
    script = directory / 'script.js'
    if script.exists():
        envelope['script'] = script.read_text(encoding='utf-8')
    return envelope


def encode(envelope):
    return (json.dumps(envelope, ensure_ascii=False, sort_keys=True, separators=(',', ':')) + '\n').encode('utf-8')


def planned_outputs(root):
    registry = read_json(root / REGISTRY)
    outputs = {}
    for package_id, entry in sorted(registry.items()):
        directory = root / PACKAGES / package_id
        if not directory.is_dir():
            raise BuildError(f'{package_id}: listed in the registry but has no source folder')
        bundled = entry.get('bundled')
        if not isinstance(bundled, bool):
            raise BuildError(f'{package_id}: registry needs "bundled": true or false')
        outputs[root / OUTPUTS[bundled] / f'{package_id}.mxwidget'] = encode(build_envelope(directory))
    listed = set(registry)
    for directory in sorted((root / PACKAGES).iterdir()):
        if directory.is_dir() and directory.name not in listed:
            raise BuildError(f'{directory.name}: source folder is not listed in the registry')
    return outputs


def materialize_locales(root):
    """One-off migration of the strings.json layout (see the module docstring)."""
    catalogs = load_catalogs(root)
    count = 0
    for directory in sorted((root / PACKAGES).iterdir()):
        strings_path = directory / 'strings.json'
        if not directory.is_dir() or not strings_path.exists():
            continue
        strings = read_json(strings_path)
        missing = []
        locales = {}
        for language in LANGUAGES:
            locales[language] = {}
            for key, source in strings.items():
                value = catalogs[language].get(source)
                if not isinstance(value, str) or not value.strip():
                    missing.append(f'{language}: {source!r}')
                    continue
                locales[language][key] = value
        if missing:
            raise BuildError(f'{directory.name}: missing translations:\n  ' + '\n  '.join(missing))
        (directory / 'locales').mkdir(exist_ok=True)
        for language, locale in locales.items():
            text = json.dumps(locale, ensure_ascii=False, indent=2, sort_keys=True) + '\n'
            (directory / 'locales' / f'{language}.json').write_text(text, encoding='utf-8')
        notes = directory / 'release-notes.json'
        if not notes.exists():
            text = json.dumps({'tr': 'İlk katalog sürümü.', 'en': 'First catalog release.'}, ensure_ascii=False, indent=2) + '\n'
            notes.write_text(text, encoding='utf-8')
        strings_path.unlink()
        count += 1
    return count


def stale_outputs(root, outputs):
    """Earlier outputs of indexed packages in the other folder (a package whose `bundled` flag
    changed). Files of ids the index does not list are never touched: they were placed by hand."""
    generated_ids = {path.stem for path in outputs}
    stale = []
    for folder in OUTPUTS.values():
        for path in sorted((root / folder).glob('*.mxwidget')):
            if path not in outputs and path.stem in generated_ids:
                stale.append(path)
    return stale


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--check', action='store_true', help='fail when a generated package is out of date')
    parser.add_argument('--materialize-locales', action='store_true',
                        help='one-off: convert strings.json packages to locales/<lang>.json')
    parser.add_argument('--root', type=Path, default=ROOT)
    args = parser.parse_args(argv)
    if args.materialize_locales:
        try:
            print(f'{materialize_locales(args.root)} packages converted.')
        except BuildError as error:
            print(f'ERROR: {error}', file=sys.stderr)
            return 1
        return 0
    try:
        outputs = planned_outputs(args.root)
    except BuildError as error:
        print(f'ERROR: {error}', file=sys.stderr)
        return 1
    stale = stale_outputs(args.root, outputs)
    if args.check:
        differing = [path for path, data in outputs.items() if not path.exists() or path.read_bytes() != data]
        for path in differing + stale:
            print(f'ERROR: {path.relative_to(args.root)} is out of date', file=sys.stderr)
        if differing or stale:
            print('Run python3 scripts/build_widget_packages.py', file=sys.stderr)
            return 1
        print(f'{len(outputs)} widget packages are up to date.')
        return 0
    for path, data in outputs.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.exists() or path.read_bytes() != data:
            path.write_bytes(data)
    for path in stale:
        path.unlink()
    print(f'{len(outputs)} widget packages written.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
