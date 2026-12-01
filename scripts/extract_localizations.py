#!/usr/bin/env python3
"""Generate source-based keys from L10n.tr calls; never modifies translations."""
import argparse,json,plistlib,re
from pathlib import Path
from localization_source import localized_calls,message_key

ROOT=Path(__file__).resolve().parent.parent
BEGIN='/* BEGIN EXTRACTED MESSAGES */'
END='/* END EXTRACTED MESSAGES */'

def generated(root):
    messages={}; plurals={}; locations={}
    for path in sorted((root/'Sources').rglob('*.swift')):
        if path.name in {'L10n.swift','LocalizedMessage.swift'}: continue
        s=path.read_text()
        for lit in localized_calls(s):
            key,counts=message_key(lit)
            locations.setdefault(key,set()).add(str(path.relative_to(root)))
            if counts:
                format=key
                rules={}
                for index in counts:
                    variable=f'count{index}'
                    format=format.replace(f'%{index}$lld',f'%{index}$#@{variable}@')
                    rules[variable]={'NSStringFormatSpecTypeKey':'NSStringPluralRuleType','NSStringFormatValueTypeKey':'lld','one':'%lld','other':'%lld'}
                if len(counts) == 1 and sum(kind == 'expression' for kind, _ in lit.parts) == 1:
                    variable = f'count{counts[0]}'
                    sentence = key.replace(f'%{counts[0]}$lld', '%lld')
                    rules[variable]['one'] = sentence
                    rules[variable]['other'] = sentence
                    format = f'%#@{variable}@'
                plurals[key]={'NSStringLocalizedFormatKey':format,**rules}
            else: messages[key]=key
    # Catalog packages carry their own locales/<lang>.json; they contribute no catalog keys.
    overlap=messages.keys()&plurals.keys()
    for key in overlap: del messages[key]
    lines=[BEGIN]
    for key,value in sorted(messages.items()):
        lines.append('/* '+', '.join(sorted(locations[key]))+' */')
        lines.append(json.dumps(key,ensure_ascii=False)+' = '+json.dumps(value,ensure_ascii=False)+';')
    lines.append(END)
    return '\n'.join(lines)+'\n',plurals,locations

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--check',action='store_true');args=p.parse_args()
    block,plurals,locations=generated(ROOT)
    resource=ROOT/'Sources/MacMaxxingCore/Resources/tr.lproj'
    path=resource/'Localizable.strings'; current=path.read_text()
    base=current.split(BEGIN)[0].rstrip()+'\n\n'
    expected=base+block
    plural_path=resource/'Localizable.stringsdict'; data=plistlib.loads(plural_path.read_bytes())
    # Hand-authored semantic keys are preserved; extracted source keys are rebuilt.
    data={k:v for k,v in data.items() if k=='template.areas'}
    data.update(plurals)
    plural_bytes=plistlib.dumps(data,sort_keys=True)
    if args.check:
        if current!=expected or plural_path.read_bytes()!=plural_bytes:
            raise SystemExit('Localization source catalog is stale. Run python3 scripts/extract_localizations.py')
    else:
        path.write_text(expected);plural_path.write_bytes(plural_bytes)
    print(f'{len(locations)} extracted messages; {len(plurals)} plural messages')
if __name__=='__main__': main()
