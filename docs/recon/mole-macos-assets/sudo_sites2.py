import re, os, sys, collections
root = os.path.expanduser('~/Developer/Mole')
tok = re.compile(r'(?<![\w/.-])(?:/usr/bin/)?sudo(?![\w.:-])')
rows = []
for base in ('bin', 'lib', '.'):
    paths = []
    if base == '.':
        paths = [os.path.join(root, 'mole'), os.path.join(root, 'mo')]
    else:
        for dp, dn, fn in os.walk(os.path.join(root, base)):
            paths += [os.path.join(dp, f) for f in fn if f.endswith('.sh')]
    for p in sorted(paths):
        rel = os.path.relpath(p, root)
        for i, line in enumerate(open(p, errors='replace'), 1):
            s = line.rstrip('\n')
            if s.lstrip().startswith('#'): continue
            t = re.sub(r"'[^']*'", "''", s)
            t = re.sub(r'"(?:[^"\\]|\\.)*"', '""', t)   # quita literales
            t = re.sub(r'\s#.*$', '', t)
            if tok.search(t):
                rows.append((rel, i, s.strip()[:140]))
by = collections.Counter(r[0] for r in rows)
for r in rows:
    print(f"{r[0]}:{r[1]}\t{r[2]}")
print("TOTAL", len(rows), "en", len(by), "ficheros", file=sys.stderr)
for k, v in sorted(by.items()): print(f"  {k}: {v}", file=sys.stderr)
