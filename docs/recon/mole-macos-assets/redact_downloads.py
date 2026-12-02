"""Anonimiza los nombres de fichero/carpeta de ~/Downloads en las muestras de `analyze --json ~/Downloads`.
Conserva estructura, tamaños, orden, banderas y fechas. Deja intactos .DS_Store, .localized y .htaccess.
Uso: python3 redact_downloads.py <muestra.notty.stdout> <muestra.tty.stdout> ..."""
import json, os, re, sys

paths = sys.argv[1:]
raw0 = open(paths[0], 'rb').read().decode('utf8', 'replace').replace('\r', '')
d = json.loads(raw0[raw0.index('{'):])
KEEP = {'.DS_Store', '.localized', '.htaccess'}
names = []
for e in d.get('entries', []) + d.get('large_files', []):
    if e['name'] not in KEEP and e['name'] not in [n for n, _ in names]:
        names.append((e['name'], bool(e.get('is_dir'))))
mapping, nd, nf = {}, 0, 0
for name, is_dir in names:
    if is_dir:
        nd += 1; mapping[name] = f"carpeta-{nd:02d}"
    else:
        nf += 1
        ext = os.path.splitext(name)[1].lower()
        mapping[name] = f"fichero-{nf:02d}{ext}"
for p in paths:
    b = open(p, 'rb').read().decode('utf8', 'replace')
    for name in sorted(mapping, key=len, reverse=True):
        b = b.replace(name, mapping[name])
    open(p, 'w', encoding='utf8', newline='').write(b)
    print("redactado", p)
print(len(mapping), "nombres sustituidos")
