#!/usr/bin/env python3
"""scripts/check-doc-links.py - checks the Markdown links between README.md, SECURITY.md,
CONTRIBUTING.md and docs/*.md: every relative file exists and every #anchor is a heading there.
With --fix, an anchor that lives in another page is rewritten to point there."""
import glob, os, re, sys

FILES = ['README.md', 'SECURITY.md', 'CONTRIBUTING.md', 'CHANGELOG.md'] + sorted(glob.glob('docs/*.md'))

def slug(h):
    h = re.sub(r'<[^>]+>', '', h).strip().lower()
    h = re.sub(r'[^\w\- ]', '', h)
    return h.replace(' ', '-')

def anchors(path):
    out = set()
    infence = False
    for line in open(path, encoding='utf-8'):
        if line.startswith('```'):
            infence = not infence
        if not infence and re.match(r'#{1,6} ', line):
            out.add(slug(line.lstrip('#').strip()))
    return out

A = {f: anchors(f) for f in FILES if os.path.exists(f)}
LINK = re.compile(r'\]\(([^)\s]+)\)')
fix = '--fix' in sys.argv
bad = 0
for f in A:
    text = open(f, encoding='utf-8').read()
    def repl(m):
        global bad
        url = m.group(1)
        if re.match(r'[a-z]+:', url):
            return m.group(0)
        path, _, frag = url.partition('#')
        target = os.path.normpath(os.path.join(os.path.dirname(f), path)) if path else f
        if path and not os.path.exists(target):
            print(f'{f}: missing file {url}'); bad += 1; return m.group(0)
        if frag and target in A and frag not in A[target]:
            homes = [g for g in A if frag in A[g]]
            if fix and len(homes) == 1:
                rel = os.path.relpath(homes[0], os.path.dirname(f) or '.')
                return f']({rel}#{frag})'
            print(f'{f}: missing anchor {url}' + (f' (found in {", ".join(homes)})' if homes else '')); bad += 1
        return m.group(0)
    new = LINK.sub(repl, text)
    if fix and new != text:
        open(f, 'w', encoding='utf-8').write(new)
sys.exit(1 if bad else 0)
