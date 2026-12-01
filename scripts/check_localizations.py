#!/usr/bin/env python3
"""Check source catalogs and translation contracts. Missing translations warn unless --strict."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

FORMAT = re.compile(r'%(?:(\d+)\$)?(?:#@([A-Za-z_][\w]*)@|[-+ #0]*(?:\d+)?(?:\.\d+)?(hh|ll|[hlLqztj])?([@diuoxXfFeEgGaAcCsSp])|(%))')
# Also support importlib-based test loading from outside the scripts directory.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from extract_localizations import generated
from localization_source import localized_calls, message_key

CATEGORIES = {'zero', 'one', 'two', 'few', 'many', 'other'}
META = {'NSStringFormatSpecTypeKey', 'NSStringFormatValueTypeKey'}


def no_duplicate_xml_keys(path):
    for node in ET.fromstring(path.read_bytes()).iter('dict'):
        keys = [child.text for child in node if child.tag == 'key']
        if len(keys) != len(set(keys)):
            raise ValueError('duplicate plist key')


def read_catalog(path):
    raw = path.read_text(encoding='utf-8-sig')
    if raw.lstrip().startswith('<?xml') or raw.lstrip().startswith('<plist'):
        no_duplicate_xml_keys(path)
    elif path.suffix == '.strings':
        # Tokenizing comments separately prevents quoted examples in comments from
        # masquerading as entries. Decode each key with plutil to catch escaped aliases.
        entries = re.findall(r'(/\*.*?\*/|//[^\n]*|"(?:\\.|[^"\\])*")', raw, re.S)
        keys = []
        quoted = [x for x in entries if x.startswith('"')]
        for key in quoted[::2]:
            try:
                # Extracted catalogs use JSON-compatible quoted strings. Decode
                # those directly; preserve plutil for legacy Apple \U escapes.
                keys.append(json.loads(key))
            except json.JSONDecodeError:
                result = subprocess.run(['plutil', '-convert', 'json', '-o', '-', '--', '-'],
                                        input=f'{key} = "";', text=True, capture_output=True)
                if result.returncode:
                    raise ValueError(result.stderr or result.stdout)
                keys.append(next(iter(json.loads(result.stdout))))
        if len(keys) != len(set(keys)):
            raise ValueError('duplicate .strings key')
    result = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(path)],
                            text=True, capture_output=True)
    if result.returncode:
        raise ValueError((result.stderr or result.stdout).strip())
    data = json.loads(result.stdout)
    if not isinstance(data, dict):
        raise ValueError('catalog must be a dictionary')
    return data


def signature(text, variables=None):
    """Map printf argument indexes to exact ABI types, allowing positional reorder."""
    if not isinstance(text, str):
        raise ValueError('localized value must be text')
    result, next_index, offset = {}, 1, 0
    modes = set()
    while '%' in text[offset:]:
        start = text.index('%', offset)
        match = FORMAT.match(text, start)
        if not match:
            raise ValueError(f'unsupported or malformed format near {text[start:start + 20]!r}')
        position, variable, length, kind, literal = match.groups()
        offset = match.end()
        if literal:
            continue
        modes.add(bool(position))
        if len(modes) > 1:
            raise ValueError('mixed positional and sequential format arguments')
        index = int(position) if position else next_index
        if index < 1:
            raise ValueError('argument positions start at 1')
        next_index += 1
        if variable:
            if variables is None or variable not in variables:
                raise ValueError(f'unknown plural variable {variable}')
            value_type = variables[variable]
        else:
            value_type = (length or '') + ('d' if kind == 'i' else kind)
        if index in result and result[index] != value_type:
            raise ValueError(f'argument {index} has incompatible types')
        result[index] = value_type
    return result


def contracts(data, plural=False, formatted_keys=frozenset()):
    result = {}
    for key, value in data.items():
        try:
            if not plural:
                if not isinstance(value, str):
                    raise ValueError('localized value must be text')
                result[key] = signature(value) if key in formatted_keys else {}
                continue
            if not isinstance(value, dict) or 'NSStringLocalizedFormatKey' not in value:
                raise ValueError('missing NSStringLocalizedFormatKey')
            variables = {}
            for name, rules in value.items():
                if name == 'NSStringLocalizedFormatKey':
                    continue
                if not isinstance(rules, dict) or rules.get('NSStringFormatSpecTypeKey') != 'NSStringPluralRuleType':
                    raise ValueError(f'{name}: expected NSStringPluralRuleType')
                value_type = rules.get('NSStringFormatValueTypeKey')
                if not isinstance(value_type, str) or not re.fullmatch(r'(?:hh|ll|[hlqztj])?[diuoxX]', value_type):
                    raise ValueError(f'{name}: invalid integer plural value type')
                variables[name] = value_type.replace('i', 'd')
                categories = set(rules) - META
                if 'other' not in categories or categories - CATEGORIES:
                    raise ValueError(f'{name}: plural needs other and only valid categories')
                for category in categories:
                    branch = signature(rules[category])
                    if any(t != variables[name] for t in branch.values()) or set(branch) - {1}:
                        raise ValueError(f'{name}.{category}: incompatible plural argument')
            template = value['NSStringLocalizedFormatKey']
            if not isinstance(template, str):
                raise ValueError('NSStringLocalizedFormatKey must be text')
            if set(re.findall(r'#@(\w+)@', template)) != set(variables):
                raise ValueError('plural variable definitions and references differ')
            result[key] = signature(template, variables)
        except ValueError as error:
            raise ValueError(f'{key}: {error}') from error
    return result


def check(root, strict=False):
    errors, warnings = [], []
    groups = [root / 'Sources/MacMaxxingCore/Resources', root / 'Resources/Localizations']
    swift = (root / 'Sources/MacMaxxingCore/L10n.swift').read_text()
    formatted_keys = set(re.findall(r'localized\("([^"]+)"\)', swift))
    _, extracted_plurals, extracted_locations = generated(root)
    for path in (root / 'Sources').rglob('*.swift'):
        for literal in localized_calls(path.read_text()):
            if any(kind == 'expression' for kind, _ in literal.parts):
                formatted_keys.add(message_key(literal)[0])
    group_locales = [{path.stem for path in directory.glob('*.lproj')} - {'Base'} for directory in groups]
    for locale in sorted(group_locales[0] ^ group_locales[1]):
        missing_group = groups[1] if locale in group_locales[0] else groups[0]
        (errors if strict else warnings).append(
            f'{missing_group.relative_to(root)}/{locale}.lproj: missing language counterpart')
    source_data = {}
    for directory in groups:
        catalogs = {}
        for path in sorted(directory.glob('*.lproj/*')):
            if path.suffix not in {'.strings', '.stringsdict'}:
                continue
            try:
                data = read_catalog(path)
                catalogs[(path.parent.stem, path.name)] = contracts(
                    data, path.suffix == '.stringsdict',
                    formatted_keys if path.name == 'Localizable.strings' else frozenset())
                if path.parent.stem == 'tr':
                    source_data[path.name] = data
            except (ValueError, ET.ParseError, OSError) as error:
                errors.append(f'{path.relative_to(root)}: {error}')
        source_names = {name for locale, name in catalogs if locale == 'tr'}
        locales = {path.stem for path in directory.glob('*.lproj')}
        for locale in sorted(locales - {'tr', 'Base'}):
            for name in source_names | {name for lang, name in catalogs if lang == locale}:
                source = catalogs.get(('tr', name), {})
                translated = catalogs.get((locale, name), {})
                missing, extra = source.keys() - translated.keys(), translated.keys() - source.keys()
                label = f'{directory.relative_to(root)}/{locale}.lproj/{name}'
                if missing:
                    (errors if strict else warnings).append(f'{label}: missing {len(missing)} keys: {", ".join(sorted(missing))}')
                if extra:
                    errors.append(f'{label}: unknown keys: {", ".join(sorted(extra))}')
                for key in source.keys() & translated.keys():
                    if source[key] != translated[key]:
                        errors.append(f'{label}: {key}: format arguments differ from source')
    enum = re.search(r'enum Key[^\{]*\{(.*?)\n    \}', swift, re.S)
    if not enum:
        errors.append('L10n.Key enum not found')
    else:
        keys = {raw or name for name, raw in re.findall(r'case\s+(\w+)(?:\s*=\s*"([^"]+)")?', enum.group(1))}
        keys.update(formatted_keys)
        keys.update(extracted_locations)
        catalog_keys = set(source_data.get('Localizable.strings', {})) | set(source_data.get('Localizable.stringsdict', {}))
        if keys != catalog_keys:
            errors.append(f'L10n/source mismatch: absent={sorted(keys - catalog_keys)}, unused={sorted(catalog_keys - keys)}')
        missing_plurals = set(extracted_plurals) - set(source_data.get('Localizable.stringsdict', {}))
        if missing_plurals:
            errors.append(f'Count messages must use the plural table: {sorted(missing_plurals)}')
        duplicate = set(source_data.get('Localizable.strings', {})) & set(source_data.get('Localizable.stringsdict', {}))
        if duplicate:
            errors.append(f'Source keys duplicated between tables: {sorted(duplicate)}')
    info = read_catalog(root / 'Resources/Info.plist')
    expected = {key: value for key, value in info.items() if key.endswith('UsageDescription')}
    if source_data.get('InfoPlist.strings') != expected:
        errors.append('Turkish InfoPlist.strings must exactly match Info.plist usage descriptions')
    return errors, warnings


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--strict', action='store_true', help='fail on missing translations')
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parent.parent)
    args = parser.parse_args()
    try:
        errors, warnings = check(args.root, args.strict)
    except (OSError, ValueError, ET.ParseError) as error:
        errors, warnings = [str(error)], []
    for item in warnings:
        print(f'WARNING: {item}')
    for item in errors:
        print(f'ERROR: {item}', file=sys.stderr)
    print(f'Localization check: {len(errors)} errors, {len(warnings)} warnings.')
    return bool(errors)


if __name__ == '__main__':
    sys.exit(main())
