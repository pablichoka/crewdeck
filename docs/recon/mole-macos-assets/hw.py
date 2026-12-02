import json, sys
for p in sys.argv[1:]:
    raw = open(p, 'rb').read().decode('utf8', 'replace').replace('\r', '')
    d = json.loads(raw[raw.index('{'):])
    print(p.split('/')[-1], d['collected_at'])
    print('   hardware =', d['hardware'])
    print('   sensors =', d['sensors'], '| gpu =', [(g['name'], g.get('note')) for g in d['gpu']])
    print('   network =', d['network'], '| bluetooth =', d['bluetooth'])
    print('   has peripherals/top_apps/restart_reason:', [k in d for k in ('peripherals', 'top_apps', 'restart_reason')])
