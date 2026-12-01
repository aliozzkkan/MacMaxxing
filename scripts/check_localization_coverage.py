#!/usr/bin/env python3
"""Reject new linguistic literals at direct UI entry points; machine values are excluded.

Two explicit opt-outs exist for text that is not shown as translatable UI copy:
- a line containing `l10n:neutral` (brand names, URLs, paths),
- a file containing `l10n:machine-file` (protocol messages read by other programs).
"""
from pathlib import Path
import re
from localization_source import literals,decode
ROOT=Path(__file__).resolve().parent.parent
UI=re.compile(r'(?:\b(?:Text|Button|Label|Toggle|Picker|TextField|SecureField|Section|GroupBox|Menu)|\.(?:help|accessibilityLabel|accessibilityHint|navigationTitle))\(\s*$|\b(?:title|subtitle|message|summary|placeholder|emptyText|primaryText|secondaryText):\s*$')
# Conventional symbols/units/brands are not linguistic phrases.
NEUTRAL={'MacMaxxing','CPU','GPU','RAM','PID','TCP','UDP','W','ms','MB','GB','MB/s','Mbps','FPS','Hz','dB','pt','px','Sony','Bluetooth','USB','Wi-Fi','GitHub','Claude','Codex','Cursor','Windsurf','Gemini','Copilot','OCR','AI','URL','Safari','Apple Music','Spotify'}

def violations(root=ROOT):
    result=[]
    for p in sorted((root/'Sources').rglob('*.swift')):
        if p.name in {'L10n.swift','LocalizedMessage.swift'}: continue
        s=p.read_text()
        if 'l10n:machine-file' in s: continue
        lines=s.split('\n')
        for lit in literals(s):
            if 'l10n:neutral' in lines[s[:lit.start].count(chr(10))]: continue
            prefix=s[max(0,lit.start-100):lit.start]
            if not UI.search(prefix): continue
            literal=''.join(decode(v,lit.raw) for k,v in lit.parts if k=='text').strip()
            if literal in NEUTRAL or not re.search(r'[^\W\d_]',literal): continue
            result.append(f'{p.relative_to(root)}:{s[:lit.start].count(chr(10))+1}: {lit.raw}')
    return result
if __name__=='__main__':
    items=violations()
    for item in items: print(item)
    print(f'UI localization coverage: {len(items)} unlocalized literals.')
    raise SystemExit(bool(items))
