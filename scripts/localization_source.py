"""Small Swift lexical reader used for localization extraction and coverage.
Handles comments, nested interpolation, raw and multiline string delimiters.
It is not a Swift parser; decisions about user-visible vs machine text are audited.
"""
from dataclasses import dataclass
import re

@dataclass
class Literal:
    start: int
    end: int
    parts: list
    raw: str


def skip_comment(s, i):
    if s.startswith('//', i):
        p=s.find('\n', i); return len(s) if p<0 else p
    if s.startswith('/*', i):
        depth=1; j=i+2
        while j<len(s) and depth:
            if s.startswith('/*',j): depth+=1; j+=2
            elif s.startswith('*/',j): depth-=1; j+=2
            else: j+=1
        return j
    return i


def read_literal(s, i):
    m=re.match(r'(#+)?("""|")',s[i:])
    if not m: return None
    hashes=m[1] or ''; quote=m[2]; j=i+m.end(); start=j
    endmark=quote+hashes; escape='\\'+hashes; parts=[]
    while j<len(s):
        if s.startswith(endmark,j):
            parts.append(('text',s[start:j])); end=j+len(endmark)
            return Literal(i,end,parts,s[i:end])
        if s.startswith(escape+'(',j):
            parts.append(('text',s[start:j])); k=j+len(escape)+1; expr=k; depth=1
            while k<len(s) and depth:
                c=skip_comment(s,k)
                if c!=k: k=c; continue
                lit=read_literal(s,k)
                if lit: k=lit.end; continue
                if s[k]=='(': depth+=1
                elif s[k]==')': depth-=1
                k+=1
            parts.append(('expression',s[expr:k-1])); j=k; start=k
        elif s.startswith(escape,j): j+=len(escape)+1
        else: j+=1
    raise ValueError(f'Unclosed Swift string at {i}')


def literals(s):
    i=0
    while i<len(s):
        c=skip_comment(s,i)
        if c!=i: i=c; continue
        lit=read_literal(s,i)
        if lit:
            yield lit
            i=lit.end
        else: i+=1


def decode(text, raw):
    hashes=re.match(r'#+',raw)
    def replace(m):
        value=m[1]
        if value.startswith('u{'): return chr(int(value[2:-1],16))
        return {'n':'\n','r':'\r','t':'\t','0':'\0','"':'"',"'":"'",'\\':'\\'}.get(value,value)
    return re.sub(re.escape('\\' + (hashes[0] if hashes else '')) + r'(u\{[0-9a-fA-F]+\}|.)',replace,text,flags=re.S)


def message_key(lit):
    dynamic=any(t=='expression' for t,_ in lit.parts)
    pieces=[]; counts=[]; index=0
    for kind,value in lit.parts:
        if kind=='text':
            value=decode(value,lit.raw)
            pieces.append(value.replace('%','%%') if dynamic else value)
        else:
            index+=1
            count=bool(re.match(r'\s*count\s*:',value))
            pieces.append(f'%{index}$'+('lld' if count else '@'))
            if count: counts.append(index)
    key=''.join(pieces)
    if lit.raw.lstrip('#').startswith('"""'):
        # Swift removes first/final newline and closing delimiter indentation.
        import textwrap
        key=textwrap.dedent(key).strip('\n')
    return key,counts


def localized_calls(s):
    for lit in literals(s):
        if re.search(r'L10n\.tr\(\s*$',s[max(0,lit.start-50):lit.start]):
            yield lit
        # Also discover calls inside interpolation expressions.
        for kind,value in lit.parts:
            if kind=='expression':
                yield from localized_calls(value)
